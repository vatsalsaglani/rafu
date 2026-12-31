import AVFoundation
import AppKit
import Observation
import RafuCore

/// The recordings of `Resources/Voices/`, one `<voice>.m4a` for each voice. In
/// the app bundle, or in the checkout for `swift run` and `swift test`, as
/// `WhatsNewAssets`.
nonisolated struct VoiceSampleAssets: Sendable {
    let folder: URL

    static let bundled = VoiceSampleAssets(
        folder: {
            let name = "Voices"
            if let url = Bundle.main.url(forResource: name, withExtension: nil) { return url }
            return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/\(name)", directoryHint: .isDirectory)
        }())

    func url(_ voice: VoiceVoice) -> URL { folder.appending(path: "\(voice.rawValue).m4a") }

    /// The voices that have a recording.
    func voices() -> Set<VoiceVoice> {
        let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        return Set(VoiceVoice.allCases.filter { names?.contains("\($0.rawValue).m4a") == true })
    }
}

/// Why no recording can play now.
nonisolated enum VoiceSampleBlock: Equatable, Sendable {
    case voiceSession, meeting

    /// Reads the existing features only; it never makes one. A meeting counts
    /// from the first moment of its start, before `VoiceMeetingGuard` does.
    @MainActor
    static var now: VoiceSampleBlock? {
        switch MeetingsFeatureFactory.shared.feature?.session.recorderState {
        case .starting, .recording, .paused: return .meeting
        case .idle, .stopping, .problem, nil: break
        }
        return VoiceSession.shared.blobState.isOpen ? .voiceSession : nil
    }
}

/// One recording. The app uses `AVAudioPlayer`; tests give a double.
@MainActor
protocol VoiceSampleSound: AnyObject {
    /// Runs once when the recording ends by itself, not after `stop`.
    var onEnd: (() -> Void)? { get set }
    func start() -> Bool
    func stop()
}

/// Plays how a voice sounds, for Settings ▸ Voice: the recording of a voice of
/// GPT-Live, or one sentence with a voice of this Mac. No network, no key, no
/// voice session, no input device and no microphone permission. One sound at a
/// time.
@MainActor
@Observable
final class VoiceSamplePlayer {
    static let shared = VoiceSamplePlayer()

    private enum Sample: Equatable {
        case recording(VoiceVoice)
        /// `""` is the standard voice of the Mac.
        case mac(String)
    }

    private var current: Sample?

    var playing: VoiceVoice? {
        if case .recording(let voice) = current { voice } else { nil }
    }

    /// The identifier of the voice of this Mac that speaks now, or `""` for
    /// the standard one.
    var playingMacVoice: String? {
        if case .mac(let id) = current { id } else { nil }
    }

    @ObservationIgnored private let assets: VoiceSampleAssets
    /// Read one time: a view must not read the disk.
    @ObservationIgnored private let voices: Set<VoiceVoice>
    @ObservationIgnored private let readBlock: @MainActor () -> VoiceSampleBlock?
    @ObservationIgnored private let isVoiceOverOn: @MainActor () -> Bool
    @ObservationIgnored private let makeSound: @MainActor (URL) -> (any VoiceSampleSound)?
    @ObservationIgnored private let makeMacSound: @MainActor (String?) -> any VoiceSampleSound
    @ObservationIgnored private let stopMediaPlayback: @MainActor () -> Void
    @ObservationIgnored private var sound: (any VoiceSampleSound)?
    @ObservationIgnored private var isWatching = false

    init(
        assets: VoiceSampleAssets = .bundled,
        block: @escaping @MainActor () -> VoiceSampleBlock? = { VoiceSampleBlock.now },
        isVoiceOverOn: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.isVoiceOverEnabled
        },
        makeSound: @escaping @MainActor (URL) -> (any VoiceSampleSound)? = {
            VoiceSampleFile(url: $0)
        },
        makeMacSound: @escaping @MainActor (String?) -> any VoiceSampleSound = {
            VoiceMacSampleSound(voiceID: $0)
        },
        stopMediaPlayback: @escaping @MainActor () -> Void = { ChatMediaPlayback.shared.stop() }
    ) {
        self.assets = assets
        voices = assets.voices()
        readBlock = block
        self.isVoiceOverOn = isVoiceOverOn
        self.makeSound = makeSound
        self.makeMacSound = makeMacSound
        self.stopMediaPlayback = stopMediaPlayback
    }

    func hasSample(_ voice: VoiceVoice) -> Bool { voices.contains(voice) }

    /// A view that reads it updates when a voice session or a meeting starts.
    var block: VoiceSampleBlock? { readBlock() }

    /// The user selected `voice` in the menu. VoiceOver speaks at that time, so
    /// with VoiceOver only the button plays.
    func selected(_ voice: VoiceVoice) {
        if isVoiceOverOn() { stop() } else { play(voice) }
    }

    /// The button beside the menu: play, or stop while this voice plays.
    func toggle(_ voice: VoiceVoice) {
        if playing == voice { stop() } else { play(voice) }
    }

    /// As `selected(_:)`, for a voice of this Mac. `""` is the standard one.
    func selected(macVoice id: String) {
        if isVoiceOverOn() { stop() } else { play(macVoice: id) }
    }

    func toggle(macVoice id: String) {
        if playingMacVoice == id { stop() } else { play(macVoice: id) }
    }

    func stop() {
        sound?.onEnd = nil
        sound?.stop()
        sound = nil
        if current != nil { current = nil }
    }

    private func play(_ voice: VoiceVoice) {
        stop()
        guard block == nil, hasSample(voice), let sound = makeSound(assets.url(voice)) else {
            return
        }
        play(sound, as: .recording(voice))
    }

    private func play(macVoice id: String) {
        stop()
        guard block == nil else { return }
        play(makeMacSound(id.isEmpty ? nil : id), as: .mac(id))
    }

    private func play(_ sound: any VoiceSampleSound, as sample: Sample) {
        sound.onEnd = { [weak self] in self?.stop() }
        guard sound.start() else { return }
        stopMediaPlayback()
        self.sound = sound
        current = sample
        watchBlock()
    }

    /// Stops the recording when a voice session opens or a meeting starts,
    /// from any place in the app.
    private func watchBlock() {
        guard !isWatching else { return }
        isWatching = true
        withObservationTracking {
            _ = readBlock()
        } onChange: { [weak self] in
            // The new value is there only after this call.
            Task { @MainActor in self?.blockChanged() }
        }
    }

    private func blockChanged() {
        isWatching = false
        guard current != nil else { return }
        if block == nil { watchBlock() } else { stop() }
    }
}

/// `AVAudioPlayer` on one file. It opens only the output of the Mac.
final class VoiceSampleFile: NSObject, VoiceSampleSound, AVAudioPlayerDelegate {
    var onEnd: (() -> Void)?
    private let player: AVAudioPlayer

    init?(url: URL) {
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        self.player = player
        super.init()
        player.delegate = self
    }

    /// A WAV file in memory.
    init?(wave: Data) {
        guard let player = try? AVAudioPlayer(data: wave) else { return nil }
        self.player = player
        super.init()
        player.delegate = self
    }

    func start() -> Bool { player.play() }

    func stop() { player.stop() }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully: Bool) {
        Task { @MainActor in self.onEnd?() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor in self.onEnd?() }
    }
}
