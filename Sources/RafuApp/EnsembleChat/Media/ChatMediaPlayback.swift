import AVFoundation
import Foundation
import Observation

/// One sound or video, by the window that shows it, the conversation, the row of
/// the reply and the path. Two rows of the same file, or the same row in two
/// windows, never share a position.
struct ChatMediaKey: Hashable, Sendable {
    let window: UUID
    let sessionID: String
    let row: ChatRow.ID
    let path: String
}

/// A sound or a video that plays. The app gives `AVPlayerMediaEngine`; tests give
/// a double, as `VoiceSampleSound` does for the voice samples of Settings.
@MainActor
protocol ChatMediaEngine: AnyObject {
    /// Runs once when the file ends by itself, not after `pause` or `stop`.
    var onEnd: (() -> Void)? { get set }
    /// Runs while it plays, with the new position in seconds.
    var onTick: ((Double) -> Void)? { get set }
    func start(from seconds: Double) -> Bool
    func pause()
    func stop()
    func seek(to seconds: Double)
}

/// Owns the one sound or video that plays in the app. A sound row of the chat, a
/// video beside the chat and the voice samples of Settings all stop each other,
/// and all stop while Rafu Voice is on or a meeting records.
@MainActor
@Observable
final class ChatMediaPlayback {
    static let shared = ChatMediaPlayback()

    struct Playing: Equatable {
        let key: ChatMediaKey
        fileprivate(set) var isPlaying: Bool
        fileprivate(set) var position: Double
        let length: Double
    }

    private(set) var current: Playing?

    @ObservationIgnored private let readBlock: @MainActor () -> VoiceSampleBlock?
    @ObservationIgnored
    private let makeEngine: @MainActor (ChatMediaSource.Held) -> any ChatMediaEngine
    @ObservationIgnored private let stopSamplePlayer: @MainActor () -> Void
    @ObservationIgnored private var engine: (any ChatMediaEngine)?
    /// The last position of a file that is not playing now, newest at the end.
    @ObservationIgnored private var kept: [ChatMediaKey: Double] = [:]
    @ObservationIgnored private var keptOrder: [ChatMediaKey] = []
    @ObservationIgnored private let keptLimit = 50
    @ObservationIgnored private var isWatchingBlock = false

    init(
        block: @escaping @MainActor () -> VoiceSampleBlock? = { VoiceSampleBlock.now },
        makeEngine: @escaping @MainActor (ChatMediaSource.Held) -> any ChatMediaEngine = {
            AVPlayerMediaEngine(asset: $0.asset)
        },
        stopSamplePlayer: @escaping @MainActor () -> Void = { VoiceSamplePlayer.shared.stop() }
    ) {
        self.readBlock = block
        self.makeEngine = makeEngine
        self.stopSamplePlayer = stopSamplePlayer
    }

    /// While this is not nil, nothing may start.
    var block: VoiceSampleBlock? { readBlock() }

    func isPlaying(_ key: ChatMediaKey) -> Bool {
        current?.key == key && current?.isPlaying == true
    }

    /// The kept position of `key`, so a row shows where it was, or 0.
    func position(of key: ChatMediaKey) -> Double {
        current?.key == key ? current?.position ?? 0 : kept[key] ?? 0
    }

    /// Starts from the kept position; pauses when `key` already plays; resumes
    /// when it is paused. Does nothing while `block` holds.
    func toggle(_ key: ChatMediaKey, held: ChatMediaSource.Held, length: Double) {
        guard current?.key != key else {
            current?.isPlaying == true ? pause() : resume()
            return
        }
        guard block == nil else { return }
        stop()
        stopSamplePlayer()
        let engine = makeEngine(held)
        let start = kept[key] ?? 0
        engine.onTick = { [weak self] seconds in self?.tick(key, seconds) }
        engine.onEnd = { [weak self] in self?.ended(key) }
        guard engine.start(from: start) else { return }
        self.engine = engine
        current = Playing(key: key, isPlaying: true, position: start, length: length)
        remember(key, position: start)
        watchBlock()
    }

    private func resume() {
        guard block == nil, let engine, let current else { return }
        guard engine.start(from: current.position) else { return }
        self.current?.isPlaying = true
    }

    func pause() {
        engine?.pause()
        current?.isPlaying = false
    }

    /// Releases the engine and its descriptor. The position stays, so the row
    /// shows it again.
    func stop() {
        guard let current else { return }
        engine?.onEnd = nil
        engine?.onTick = nil
        engine?.stop()
        engine = nil
        remember(current.key, position: current.position)
        self.current = nil
    }

    func seek(_ seconds: Double) {
        guard let current else { return }
        let clamped = min(max(seconds, 0), current.length)
        engine?.seek(to: clamped)
        self.current?.position = clamped
        remember(current.key, position: clamped)
    }

    /// `key` does not play here any more: another file opened, the panel closed,
    /// or the row left the window of visible rows.
    func release(key: ChatMediaKey) {
        guard current?.key == key else { return }
        stop()
    }

    /// The window closed.
    func release(window: UUID) {
        guard current?.key.window == window else { return }
        stop()
    }

    /// The user selected another conversation.
    func release(conversation sessionID: String) {
        guard current?.key.sessionID == sessionID else { return }
        stop()
    }

    private func tick(_ key: ChatMediaKey, _ seconds: Double) {
        guard current?.key == key else { return }
        current?.position = seconds
        remember(key, position: seconds)
    }

    private func ended(_ key: ChatMediaKey) {
        guard current?.key == key else { return }
        engine?.onEnd = nil
        engine?.onTick = nil
        engine?.stop()
        engine = nil
        current = nil
        remember(key, position: 0)
    }

    private func remember(_ key: ChatMediaKey, position: Double) {
        kept[key] = position
        keptOrder.removeAll { $0 == key }
        keptOrder.append(key)
        while keptOrder.count > keptLimit { kept[keptOrder.removeFirst()] = nil }
    }

    /// A changed stamp drops the kept position: the file is not the one the
    /// position was for.
    func forgetPosition(of key: ChatMediaKey) {
        kept[key] = nil
        keptOrder.removeAll { $0 == key }
    }

    /// Stops the recording when a voice session opens or a meeting starts, from
    /// any place in the app, as `VoiceSamplePlayer.watchBlock` does.
    private func watchBlock() {
        guard !isWatchingBlock else { return }
        isWatchingBlock = true
        withObservationTracking {
            _ = readBlock()
        } onChange: { [weak self] in
            Task { @MainActor in self?.blockChanged() }
        }
    }

    private func blockChanged() {
        isWatchingBlock = false
        guard current != nil else { return }
        if block == nil { watchBlock() } else { stop() }
    }
}

/// `AVPlayer` for one sound or video: the only other file with `AVPlayer(`
/// besides the editor's `VideoPreviewView`. Releases the player, its item and its
/// observers in `stop()` and in `deinit`.
@MainActor
final class AVPlayerMediaEngine: ChatMediaEngine {
    var onEnd: (() -> Void)?
    var onTick: ((Double) -> Void)?
    private let player: AVPlayer
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?

    init(asset: AVURLAsset) {
        player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        player.actionAtItemEnd = .pause
    }

    func start(from seconds: Double) -> Bool {
        if timeObserver == nil { observe() }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        player.play()
        return true
    }

    func pause() { player.pause() }

    func stop() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.replaceCurrentItem(with: nil)
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    /// The `AVPlayer` for the video face of the panel: the same engine that the
    /// chat row started, so a video does not start a second time when its tile
    /// opens the panel.
    var avPlayer: AVPlayer { player }

    private func observe() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1.0 / 20, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            // `queue: .main` makes this run on the main thread, so it is safe to
            // reach `self`; the compiler cannot see that from the callback's type.
            MainActor.assumeIsolated {
                guard time.isValid, time.isNumeric else { return }
                self?.onTick?(time.seconds)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnd?() }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }
}
