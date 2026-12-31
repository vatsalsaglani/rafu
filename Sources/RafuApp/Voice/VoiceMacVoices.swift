import AVFoundation
import Foundation
import Observation
import RafuCore

/// One English voice of macOS, for the engine with speech on this Mac.
nonisolated struct VoiceMacVoice: Hashable, Sendable {
    enum Quality: Int, Hashable, Sendable {
        case standard, enhanced, premium
    }

    let id: String
    let name: String
    /// For example "en-GB".
    let language: String
    var quality = Quality.standard
    /// A voice for fun ("Bells"), or a copy of the voice of a person.
    var isSpecial = false

    /// "Daniel · United Kingdom" or "Aman · India · Enhanced". American English
    /// is the standard and has no name.
    var title: String {
        var parts = [name]
        let region = Locale(identifier: language).region?.identifier
        if let region, region != "US",
            let country = Locale(identifier: "en_US").localizedString(forRegionCode: region)
        {
            parts.append(country)
        }
        // Some versions of macOS write "Ava (Premium)".
        if let word = quality.word, !name.localizedCaseInsensitiveContains(word) {
            parts.append(word)
        }
        return parts.joined(separator: " · ")
    }

    /// Voices of the old synthesizers sound like a machine.
    private var isOld: Bool {
        id.hasPrefix("com.apple.eloquence.") || id.hasPrefix("com.apple.speech.synthesis.voice.")
    }

    /// The voices for the menu: the best ones first. macOS can have the same
    /// voice in two sizes; the list shows one, and `saved` stays.
    static func menu(_ all: [VoiceMacVoice], saved: String) -> [VoiceMacVoice] {
        let sorted =
            all
            .filter { $0.language.hasPrefix("en") && !$0.isSpecial }
            .sorted {
                if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
                if $0.isOld != $1.isOld { return !$0.isOld }
                if $0.title != $1.title {
                    return $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
                if ($0.id == saved) != ($1.id == saved) { return $0.id == saved }
                // "…voice.compact…" comes before "…voice.super-compact…".
                return $0.id < $1.id
            }
        var titles: Set<String> = []
        return sorted.filter { titles.insert($0.title).inserted }
    }

    @concurrent
    static func installed() async -> [VoiceMacVoice] {
        AVSpeechSynthesisVoice.speechVoices().map { voice in
            VoiceMacVoice(
                id: voice.identifier, name: voice.name, language: voice.language,
                quality: voice.quality == .premium
                    ? .premium : voice.quality == .enhanced ? .enhanced : .standard,
                isSpecial: !voice.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]))
        }
    }

    /// The voice that speaks when none is selected.
    @concurrent
    static func standardName() async -> String? { VoiceAppleSpeaker.voice(nil)?.name }
}

nonisolated extension VoiceMacVoice.Quality {
    var word: String? {
        switch self {
        case .standard: nil
        case .enhanced: "Enhanced"
        case .premium: "Premium"
        }
    }
}

/// The voices of this Mac, and each change of them. macOS adds a voice when the
/// user downloads one in System Settings.
@MainActor
@Observable
final class VoiceMacVoices {
    static let shared = VoiceMacVoices()

    /// Every language and every kind. `nil`: not read yet.
    private(set) var all: [VoiceMacVoice]?
    private(set) var standardName: String?

    @ObservationIgnored private let read: () async -> (all: [VoiceMacVoice], standard: String?)
    @ObservationIgnored private let center: NotificationCenter

    init(
        center: NotificationCenter = .default,
        read: @escaping () async -> (all: [VoiceMacVoice], standard: String?) = {
            (await VoiceMacVoice.installed(), await VoiceMacVoice.standardName())
        }
    ) {
        self.center = center
        self.read = read
    }

    /// Reads the list now and after each change, until its task ends.
    func follow() async {
        // First, so that no change is lost during the first read.
        let changes = center.notifications(
            named: AVSpeechSynthesizer.availableVoicesDidChangeNotification
        ).map { _ in }
        await load()
        for await _ in changes { await load() }
    }

    private func load() async {
        let new = await read()
        guard !Task.isCancelled else { return }
        (all, standardName) = (new.all, new.standard)
    }
}

/// Speaks one sentence with a voice of this Mac. The sound is made in memory
/// first, as for a reply. No network and no microphone.
final class VoiceMacSampleSound: VoiceSampleSound {
    /// As the recordings of the voices of GPT-Live.
    nonisolated static let sentence = "Hi, I'm Rafu. This is how I sound on this Mac."

    var onEnd: (() -> Void)?
    private let speech: () async -> Data
    private let open: (Data) -> (any VoiceSampleSound)?
    private var task: Task<Void, Never>?
    private var sound: (any VoiceSampleSound)?

    /// - Parameters:
    ///   - speech: 24 kHz mono PCM16.
    ///   - open: gets a WAV file.
    init(
        speech: @escaping () async -> Data,
        open: @escaping (Data) -> (any VoiceSampleSound)? = { VoiceSampleFile(wave: $0) }
    ) {
        self.speech = speech
        self.open = open
    }

    /// - Parameter voiceID: `nil` for the standard voice. A natural voice
    ///   speaks through a helper that ends after the sentence.
    convenience init(voiceID: String?) {
        if let natural = VoiceNaturalVoiceCatalog.voice(savedID: voiceID) {
            self.init(speech: { await Self.make(natural) })
        } else {
            self.init(speech: { await Self.make(voiceID) })
        }
    }

    func start() -> Bool {
        task = Task { [weak self, speech] in
            let pcm = await speech()
            guard !Task.isCancelled else { return }
            self?.play(pcm)
        }
        return true
    }

    func stop() {
        task?.cancel()
        task = nil
        sound?.onEnd = nil
        sound?.stop()
        sound = nil
    }

    private func play(_ pcm: Data) {
        guard !pcm.isEmpty, let sound = open(Self.wave(pcm)) else {
            onEnd?()
            return
        }
        sound.onEnd = { [weak self] in self?.onEnd?() }
        self.sound = sound
        if !sound.start() { onEnd?() }
    }

    private nonisolated static func make(_ voiceID: String?) async -> Data {
        let (pieces, continuation) = AsyncStream.makeStream(of: Data.self)
        async let pcm = pieces.reduce(into: Data()) { $0.append($1) }
        await VoiceAppleSpeaker(voiceID: voiceID).speak(VoiceSentence(sentence)) {
            continuation.yield($0)
        }
        continuation.finish()
        return await pcm
    }

    /// Empty when the files are not there, when the helper fails, or after a
    /// stop. A stop also ends a load.
    private nonisolated static func make(_ voice: VoiceNaturalVoice) async -> Data {
        guard let folder = VoiceNaturalVoiceInstall.live.folder else { return Data() }
        let speaker = VoiceNaturalSpeaker(
            modelFolder: folder.path(percentEncoded: false), voiceID: voice.id,
            helperURL: MeetingWorkerProcess.bundledHelperURL())
        return await speech(speaker)
    }

    nonisolated static func speech(_ speaker: VoiceNaturalSpeaker) async -> Data {
        await withTaskCancellationHandler {
            await speaker.start()
            let (pieces, continuation) = AsyncStream.makeStream(of: Data.self)
            async let pcm = pieces.reduce(into: Data()) { $0.append($1) }
            if await speaker.waitUntilReady() {
                _ = await speaker.speak(VoiceSentence(sentence)) { continuation.yield($0) }
            }
            continuation.finish()
            await speaker.close()
            return await pcm
        } onCancel: {
            Task { await speaker.close() }
        }
    }

    /// A WAV file: `AVAudioPlayer` needs a header.
    nonisolated static func wave(_ pcm: Data) -> Data {
        func bytes(_ value: some FixedWidthInteger) -> Data {
            withUnsafeBytes(of: value.littleEndian) { Data($0) }
        }
        let rate = UInt32(VoiceAudioFormat.sampleRate)
        var file = Data("RIFF".utf8) + bytes(UInt32(36 + pcm.count)) + Data("WAVEfmt ".utf8)
        // PCM, one channel, 2 bytes for each sample.
        file += bytes(UInt32(16)) + bytes(UInt16(1)) + bytes(UInt16(1))
        file += bytes(rate) + bytes(rate * 2) + bytes(UInt16(2)) + bytes(UInt16(16))
        return file + Data("data".utf8) + bytes(UInt32(pcm.count)) + pcm
    }
}
