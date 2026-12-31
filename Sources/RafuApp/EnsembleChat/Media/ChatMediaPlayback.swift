import AVFoundation
import Foundation
import Observation

/// One sound or video, by the window that shows it, the conversation, the place
/// and the path. Two rows of the same file, or the same row in two windows, never
/// share a position.
struct ChatMediaKey: Hashable, Sendable {
    /// A sound plays in its row of a reply. A video always plays in the side panel,
    /// and a sound can play there too.
    enum Place: Hashable, Sendable {
        case row(ChatRow.ID)
        case panel
    }

    let window: UUID
    let sessionID: String
    let place: Place
    let path: String
}

extension ChatSharedSource {
    /// The key of `path` for this row, in this chat. `ChatPanelSelection.windowID`
    /// tells this chat apart from the same file playing in another window.
    func mediaKey(_ path: String) -> ChatMediaKey {
        ChatMediaKey(window: panel.windowID, sessionID: sessionID, place: .row(row), path: path)
    }
}

/// A sound or a video that plays. The app gives `AVPlayerMediaEngine`; tests give
/// a double, as `VoiceSampleSound` does for the voice samples of Settings. An
/// engine that opens a file keeps the whole `ChatMediaSource.Held`, not only its
/// asset: AVFoundation can read `/dev/fd/<n>` again later, and by then the number
/// can name another file, so the descriptor must stay open for as long as the
/// player can still touch it.
@MainActor
protocol ChatMediaEngine: AnyObject {
    /// Runs once when the file ends by itself, not after `pause` or `stop`.
    var onEnd: (() -> Void)? { get set }
    /// Runs once when macOS cannot play the file, during loading or while it plays.
    var onFail: (() -> Void)? { get set }
    /// Runs while it plays, with the new position in seconds.
    var onTick: ((Double) -> Void)? { get set }
    /// Runs when the controls of macOS on a video pause it or play it on.
    var onPlaying: ((Bool) -> Void)? { get set }
    func start(from seconds: Double) -> Bool
    func pause()
    func stop()
    func seek(to seconds: Double)
}

extension ChatMediaEngine {
    /// An engine with no controls of its own.
    var onPlaying: ((Bool) -> Void)? {
        get { nil }
        set {}
    }
}

/// Owns the one sound or video that plays in the app. A sound row of the chat, a
/// video beside the chat and the voice samples of Settings all stop each other,
/// and all stop while Rafu Voice is on or a meeting records.
@MainActor
@Observable
final class ChatMediaPlayback {
    static let shared = ChatMediaPlayback()

    /// Changes rarely: on a start, a pause, a resume, a stop, an end or a
    /// failure. A row that only asks "is this the one playing" reads this.
    struct Playing: Equatable {
        let key: ChatMediaKey
        fileprivate(set) var isPlaying: Bool
        let length: Double
    }

    /// Changes about 20 times a second while something plays. Kept apart from
    /// `current` on purpose: only the wave, the mini player and the panel read
    /// this, so a row that only asks "is this the one playing" does not redraw
    /// on every tick.
    struct Position: Equatable {
        let key: ChatMediaKey
        var seconds: Double
    }

    private(set) var current: Playing?
    private(set) var position: Position?
    /// The file that just failed to play. Cleared by the next `toggle`.
    private(set) var failed: ChatMediaKey?
    private var awayRow: ChatMediaAway?

    /// The row of what plays, when it is out of view. Nil when the user sees it.
    var away: ChatMediaAway? { awayRow?.key == current?.key ? awayRow : nil }

    /// The row says that nobody sees it now.
    func rowLeft(_ away: ChatMediaAway) { awayRow = away }

    func rowCame(_ key: ChatMediaKey) { if awayRow?.key == key { awayRow = nil } }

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
    /// A file that opens now, before it plays.
    @ObservationIgnored private var opening: (key: ChatMediaKey, task: Task<Void, Never>)?

    init(
        block: @escaping @MainActor () -> VoiceSampleBlock? = { VoiceSampleBlock.now },
        makeEngine: @escaping @MainActor (ChatMediaSource.Held) -> any ChatMediaEngine = {
            AVPlayerMediaEngine(held: $0)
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
        if let position, position.key == key { return position.seconds }
        return kept[key] ?? 0
    }

    /// The position of `key`, without the 20 Hz tick: `kept` is
    /// `@ObservationIgnored`, so a row that only asks this for a file that is
    /// not the one playing is never renotified while another row plays.
    /// `isSelected` rows must read `position(of:)` instead, or the position
    /// they show would freeze.
    func keptPosition(of key: ChatMediaKey) -> Double { kept[key] ?? 0 }

    /// The player of the video at `key`, for the view that draws it. Nil when it is not
    /// the one that plays or is paused.
    func videoPlayer(for key: ChatMediaKey) -> AVPlayer? {
        guard current?.key == key else { return nil }
        return (engine as? AVPlayerMediaEngine)?.avPlayer
    }

    /// Runs `start` for `key`. A newer press, or a release of `key`, ends one that did
    /// not come to the play yet, so that no file starts after its view is gone.
    func open(_ key: ChatMediaKey, _ start: @escaping @MainActor () async -> Void) {
        opening?.task.cancel()
        opening = (key, Task { await start() })
    }

    private func cancelOpening(_ isGone: (ChatMediaKey) -> Bool) {
        guard let opening, isGone(opening.key) else { return }
        opening.task.cancel()
        self.opening = nil
    }

    /// Reads what the file is now. When it is not the file of the last look, the kept
    /// positions of its path go.
    ///
    /// - Parameter key: Stops when the file changed: what plays is the old file.
    /// - Parameter waits: See `ChatMediaInfoCache.info`.
    func look(
        _ request: ChatSharedFileRequest, stopping key: ChatMediaKey? = nil, waits: Bool = false
    )
        async -> Result<ChatMediaInfo, ChatMediaRowProblem>?
    {
        let path = request.file.path
        let old = ChatMediaInfoCache.shared.stamp(path)
        let result = await ChatMediaInfoCache.shared.info(request, waits: waits)
        let new = ChatMediaInfoCache.shared.stamp(path)
        if let old, old != new {
            if let key { release(key: key) }
            for key in keptOrder where key.path == path && key != current?.key {
                forgetPosition(of: key)
            }
        }
        if old != new, failed?.path == path { failed = nil }
        return result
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
        failed = nil
        let engine = makeEngine(held)
        let start = kept[key] ?? 0
        engine.onTick = { [weak self] seconds in self?.tick(key, seconds) }
        engine.onEnd = { [weak self] in self?.ended(key) }
        engine.onFail = { [weak self] in self?.didFail(key) }
        engine.onPlaying = { [weak self] isPlaying in
            guard let self, current?.key == key, current?.isPlaying != isPlaying else { return }
            current?.isPlaying = isPlaying
        }
        guard engine.start(from: start) else { return }
        self.engine = engine
        current = Playing(key: key, isPlaying: true, length: length)
        position = Position(key: key, seconds: start)
        remember(key, position: start)
        watchBlock()
    }

    /// Resumes the paused file. Does nothing while `block` holds. A row calls
    /// this once it already is the one playing, so it never has to reopen the
    /// file only to pause or resume it.
    func resume() {
        guard block == nil, let engine else { return }
        guard engine.start(from: position?.seconds ?? 0) else { return }
        current?.isPlaying = true
    }

    func pause() {
        engine?.pause()
        current?.isPlaying = false
    }

    /// Releases the engine and its descriptor. The position stays, so the row
    /// shows it again.
    func stop() {
        guard let current else { return }
        let seconds =
            position?.key == current.key ? position?.seconds ?? 0 : (kept[current.key] ?? 0)
        detach()
        remember(current.key, position: seconds)
        self.current = nil
        position = nil
    }

    func seek(_ seconds: Double) {
        guard let current else { return }
        let clamped = min(max(seconds, 0), current.length)
        engine?.seek(to: clamped)
        position = Position(key: current.key, seconds: clamped)
        remember(current.key, position: clamped)
    }

    /// `key` does not play here any more: another file opened, the panel closed,
    /// or the row left the window of visible rows.
    func release(key: ChatMediaKey) {
        cancelOpening { $0 == key }
        guard current?.key == key else { return }
        stop()
    }

    /// The side panel shows something else, or closed.
    func releasePanel(window: UUID) {
        cancelOpening { $0.window == window && $0.place == .panel }
        guard let key = current?.key, key.window == window, key.place == .panel else { return }
        stop()
    }

    /// The window closed.
    func release(window: UUID) {
        cancelOpening { $0.window == window }
        guard current?.key.window == window else { return }
        stop()
    }

    /// The user selected another conversation.
    func release(conversation sessionID: String) {
        cancelOpening { $0.sessionID == sessionID }
        guard current?.key.sessionID == sessionID else { return }
        stop()
    }

    private func tick(_ key: ChatMediaKey, _ seconds: Double) {
        guard current?.key == key else { return }
        position = Position(key: key, seconds: seconds)
        remember(key, position: seconds)
    }

    private func ended(_ key: ChatMediaKey) {
        guard current?.key == key else { return }
        detach()
        current = nil
        position = nil
        remember(key, position: 0)
    }

    private func didFail(_ key: ChatMediaKey) {
        guard current?.key == key else { return }
        detach()
        current = nil
        position = nil
        failed = key
    }

    /// Stops and releases the engine. The engine's own `stop()` drops its hold
    /// on `ChatMediaSource.Held`, which may then close the descriptor.
    private func detach() {
        engine?.onEnd = nil
        engine?.onTick = nil
        engine?.onFail = nil
        engine?.onPlaying = nil
        engine?.stop()
        engine = nil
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
    var onFail: (() -> Void)?
    var onTick: ((Double) -> Void)?
    var onPlaying: ((Bool) -> Void)?
    /// Kept until `stop()` releases the player item: the descriptor behind
    /// `held.asset` must stay open and point at the same file for as long as
    /// AVFoundation can still touch it.
    private var held: ChatMediaSource.Held?
    private let player: AVPlayer
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var playingObservation: NSKeyValueObservation?
    private var timeObserver: Any?

    init(held: ChatMediaSource.Held) {
        self.held = held
        player = AVPlayer(playerItem: AVPlayerItem(asset: held.asset))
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
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
        statusObservation = nil
        playingObservation = nil
        player.replaceCurrentItem(with: nil)
        // Only now can nothing in AVFoundation read `/dev/fd/<n>` again, so only
        // now may the descriptor close.
        held = nil
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    /// The `AVPlayer` for the video face of the panel: the same engine that the
    /// chat row started, so a video does not start a second time when its tile
    /// opens the panel.
    var avPlayer: AVPlayer { player }

    private func observe() {
        let item = player.currentItem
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
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEnd?() }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onFail?() }
        }
        // KVO does not promise which thread calls this closure, unlike the two
        // observers above (both named `queue: .main`), so this one hops instead
        // of asserting isolation.
        statusObservation = item?.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.onFail?() }
        }
        playingObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            // The state at that time, not the one of the event: two can come together.
            Task { @MainActor in
                guard let self, self.held != nil else { return }
                self.onPlaying?(self.player.timeControlStatus != .paused)
            }
        }
    }

    isolated deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
    }
}
