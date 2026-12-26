import AppKit
import Foundation
import Observation
import RafuWidgetShared
import os

/// What the Settings section shows about the Live Activity.
nonisolated enum RafuLiveActivityStatus: Equatable, Hashable, Sendable {
    /// The master switch is off.
    case off
    /// This Mac or this build cannot show a Live Activity (before macOS
    /// 27.3, or the feature is not compiled in).
    case unsupported
    /// Not a staged Rafu or Rafu Lightning bundle (`swift run`, tests).
    case notStaged
    /// The user turned all four states off.
    case allStatesOff
    /// No state has content and the activity does not stay as a quiet face
    /// (`keepsAliveWhenIdle` off).
    case idle
    /// The activity can start only while Rafu is the front app; it starts
    /// the next time Rafu becomes the front app.
    case waitingForRafu
    case active
    /// macOS or the user ended the activity in this session. It does not
    /// start again until "Start Again".
    case ended
    /// Rafu ended the activity to quit, and the quit was then cancelled
    /// (for example, a save failed). It starts again with "Start Again" or
    /// a change in Settings.
    case endedAtQuit
    /// macOS did not accept the activity. `retryFailed`: the one retry on
    /// the next `didBecomeActive` also failed, so no retry follows.
    case notAccepted(RafuActivityStartFailure, retryFailed: Bool = false)

    /// The status line in Settings. Empty hides the line.
    var text: String {
        switch self {
        case .off: ""
        case .unsupported: ""
        case .notStaged: "Shows only in the Rafu app bundle."
        case .allStatesOff: "All states are off."
        case .idle: "Shows when an agent or a meeting needs it."
        case .waitingForRafu: "Starts when Rafu is the front app."
        case .active: "Active"
        case .ended: "Ended by macOS"
        case .endedAtQuit: "Ended when Rafu tried to quit"
        case .notAccepted(let failure, let retryFailed):
            "Not accepted: " + RafuActivityPolicy.failureText(failure, retryFailed: retryFailed)
        }
    }

    /// "Start Again" is available.
    var canStartAgain: Bool {
        switch self {
        case .ended, .endedAtQuit, .notAccepted, .waitingForRafu: true
        case .off, .unsupported, .notStaged, .allStatesOff, .idle, .active: false
        }
    }

    /// The status bar shows "Start again". Narrower than `canStartAgain`:
    /// not while Rafu starts the activity by itself the next time it
    /// becomes the front app.
    var showsStartAgainInWindow: Bool {
        switch self {
        case .ended, .endedAtQuit: true
        case .notAccepted(.visibility, retryFailed: false): false
        case .notAccepted: true
        case .waitingForRafu: false
        case .off, .unsupported, .notStaged, .allStatesOff, .idle, .active: false
        }
    }
}

/// The single writer of Rafu's one Live Activity.
///
/// It owns `current`, the state it wants on screen, and never reads the
/// state back from ActivityKit. The feeds, the island buttons and the
/// settings call it; one drain task sends, and the newest state wins.
///
/// - Start: the master switch is on, at least one state is on, and Rafu is
///   the front app (macOS refuses a start from the background). A start
///   that macOS refused for that reason is tried once more on the next
///   `didBecomeActive`, not in a loop.
/// - The activity stays as a quiet face while no state has content
///   (`RafuActivityPolicy.keepsAliveWhenIdle`). It ends when the switch goes
///   off, all four states go off, or Rafu quits (at most 1 s, before the
///   workspaces are saved).
/// - Launch ends every activity of Rafu's type first: a killed process
///   leaves one on screen.
/// - macOS or the user ended it: no new start in this session until "Start
///   Again" in Settings.
/// - Sending: equal content sends nothing; usage-only changes at most once
///   in 30 s; the same state again after 15 minutes; at most one alert in
///   10 s.
///
/// Logs: scene kinds and error names only, never state text.
@MainActor
@Observable
final class RafuLiveActivityController: RafuActivityIntentHandling {
    static let shared = RafuLiveActivityController()

    private static let log = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "live-activity")

    /// The Settings status line and "Start Again".
    private(set) var status: RafuLiveActivityStatus = .off
    /// The island shows buttons (Team ID signature and App Intents
    /// metadata). Settings shows a note when `false`.
    let showsControls: Bool
    /// `true` when this build has the feature. Settings hides its section
    /// when `false`.
    static var isCompiledIn: Bool { RafuActivityBackends.isCompiledIn }

    /// The state the controller wants on screen; `nil` when it wants none.
    @ObservationIgnored private(set) var current: RafuActivityState?

    @ObservationIgnored let settings: RafuLiveActivitySettings
    @ObservationIgnored private let backend: any RafuActivityBackend
    @ObservationIgnored private let clock: any RafuActivityClock
    @ObservationIgnored private let isFrontmost: @MainActor () -> Bool
    @ObservationIgnored private let isStaged: Bool
    @ObservationIgnored private let keepsAliveWhenIdle: Bool
    /// The app's controller connects the island buttons and the
    /// `didBecomeActive` observer; a test controller does not.
    @ObservationIgnored private let connectsSystem: Bool
    @ObservationIgnored private let feeds: [RafuActivityScene.Kind: any RafuActivityFeeding]
    @ObservationIgnored private let requestFeed: LiveActivityRequestFeed?
    @ObservationIgnored private let meetingFeed: LiveActivityMeetingFeed?

    @ObservationIgnored private var launched = false
    @ObservationIgnored private var staleCleared = false
    @ObservationIgnored private var isQuitting = false
    @ObservationIgnored private var runningFeeds: Set<RafuActivityScene.Kind> = []
    /// A feed that starts reads its model at once; the rebuild that started
    /// it reads the result, so its first change call is not needed.
    @ObservationIgnored private var isStartingFeeds = false
    @ObservationIgnored private var activationObserver: (any NSObjectProtocol)?

    // Start rules.
    /// macOS or the user ended the activity in this session.
    @ObservationIgnored private var endedThisSession = false
    /// One start may be tried (launch, a settings change, Start Again, or
    /// the activity ended by Rafu itself).
    @ObservationIgnored private var startArmed = true
    /// Try one start on the next `didBecomeActive`.
    @ObservationIgnored private var retryOnActivate = false

    // Sending.
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var lastSent: RafuActivityState?
    @ObservationIgnored private var lastSentAt: Date?
    @ObservationIgnored private var lastAlertAt: Date?
    @ObservationIgnored private var deferredUntil: Date?
    @ObservationIgnored private var deadlineTimer: RafuActivityTimer?
    @ObservationIgnored private var pendingSend:
        (state: RafuActivityState, alert: RafuActivityAlert?)?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    /// Ends the activity that `stop` dropped.
    @ObservationIgnored private var endTask: Task<Void, Never>?
    /// Ends that `stop` started and that did not finish yet.
    @ObservationIgnored private var pendingEnds = 0

    /// What made the controller rebuild the state; it decides whether a
    /// start may be tried.
    enum Trigger: Equatable {
        case launch
        case settings
        case startAgain
        case becameActive
        case feed
        case timer
    }

    init(
        settings: RafuLiveActivitySettings = .shared,
        backend: any RafuActivityBackend = RafuActivityBackends.makeDefault(),
        clock: any RafuActivityClock = RafuActivitySystemClock(),
        feeds: [any RafuActivityFeeding]? = nil,
        showsControls: Bool = RafuActivitySigningProbe.showsControls(),
        isStaged: Bool = WidgetSnapshotPublisher.hostAppName != nil,
        isFrontmost: @escaping @MainActor () -> Bool = { NSApp?.isActive ?? false },
        keepsAliveWhenIdle: Bool = RafuActivityPolicy.keepsAliveWhenIdle,
        connectsSystem: Bool = true
    ) {
        self.connectsSystem = connectsSystem
        self.settings = settings
        self.backend = backend
        self.clock = clock
        self.showsControls = showsControls
        self.isStaged = isStaged
        self.isFrontmost = isFrontmost
        self.keepsAliveWhenIdle = keepsAliveWhenIdle
        let all =
            feeds ?? [
                LiveActivityRequestFeed(clock: clock),
                LiveActivityMeetingFeed(clock: clock),
                LiveActivityRunsFeed(clock: clock),
                LiveActivityUsageFeed(),
            ]
        self.feeds = Dictionary(all.map { ($0.kind, $0) }, uniquingKeysWith: { first, _ in first })
        requestFeed = all.lazy.compactMap { $0 as? LiveActivityRequestFeed }.first
        meetingFeed = all.lazy.compactMap { $0 as? LiveActivityMeetingFeed }.first
    }

    /// `true` when this Mac and this build can show the activity.
    var isSupported: Bool { backend.isSupported }

    /// The Settings status line (`""` hides it).
    var statusText: String { status.text }
    /// The Settings section shows "Start Again".
    var canStartAgain: Bool { status.canStartAgain }

    // MARK: - Launch and quit

    /// At launch: connects the island buttons and the settings, ends the
    /// activities that an earlier process left, then starts when the switch
    /// is on and Rafu is the front app.
    func launch() async {
        guard !launched else { return }
        launched = true
        if connectsSystem { connectSettingsStatus() }
        settings.onChange = { [weak self] in self?.reconcile(.settings) }
        backend.onSystemEnd = { [weak self] in self?.systemEnded() }
        if connectsSystem {
            RafuActivityBackends.installIntentHandler { [weak self] name in
                guard let action = RafuActivityIntentNames.action(forIntentTypeName: name)
                else { return }
                await self?.perform(action)
            }
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.appDidBecomeActive() }
            }
        }
        if backend.isSupported { await backend.endAll() }
        staleCleared = true
        reconcile(.launch)
    }

    /// `true` when quit must wait for `endForQuit`: an activity is on
    /// screen, or an end that `stop` started did not finish.
    var needsEndAtQuit: Bool { backend.hasActivity || pendingEnds > 0 }

    /// Ends the activity before Rafu quits, and waits for an end already in
    /// progress, both inside one limit of at most `limit`. No update or
    /// start follows.
    func endForQuit(limit: Duration = RafuActivityPolicy.quitLimit) async {
        isQuitting = true
        stopFeeds()
        cancelSending()
        current = nil
        let ending = backend.detach()
        let inProgress = pendingEnds > 0 ? endTask : nil
        guard ending != nil || inProgress != nil else { return }
        if ending != nil { status = .endedAtQuit }
        let gate = RafuActivityQuitGate()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gate.continuation = continuation
            let timeout = Task { @MainActor in
                try? await Task.sleep(for: limit)
                gate.open()
            }
            Task { @MainActor in
                await inProgress?.value
                await ending?()
                timeout.cancel()
                gate.open()
            }
        }
    }

    /// "Start Again" in Settings, the status bar or the menu: clears the end
    /// of this session and starts (Rafu is the front app).
    func startAgain() {
        endedThisSession = false
        isQuitting = false
        retryOnActivate = false
        reconcile(.startAgain)
    }

    /// `NSApplication.didBecomeActiveNotification`.
    func appDidBecomeActive() {
        guard retryOnActivate else { return }
        reconcile(.becameActive)
    }

    private func systemEnded() {
        Self.log.notice("the system ended the activity")
        endedThisSession = true
        cancelSending()
        lastSent = nil
        lastSentAt = nil
        current = nil
        status = .ended
        reconcile(.feed)
    }

    // MARK: - Building the state

    /// Builds the state from the feeds and the settings and brings the
    /// activity in line: start, send or end.
    /// `alert` is the alert a feed asked for, with the feed's state. It goes
    /// only when that state is the scene on screen.
    func reconcile(
        _ trigger: Trigger, alert: (kind: RafuActivityScene.Kind, alert: RafuActivityAlert)? = nil
    ) {
        guard launched, staleCleared else { return }
        // A quit that was cancelled (a save failed): a user change in
        // Settings brings the activity back; nothing else does.
        if isQuitting, trigger == .settings { isQuitting = false }
        guard !isQuitting else { return }
        let scenes = settings.scenes
        let wantsFeeds =
            settings.isEnabled && backend.isSupported && isStaged && !scenes.allOff
            && !endedThisSession
        syncFeeds(wantsFeeds ? Set(scenes.enabledOrder) : [])
        guard settings.isEnabled else { return stop(.off) }
        guard backend.isSupported else { return stop(.unsupported) }
        guard isStaged else { return stop(.notStaged) }
        if endedThisSession {
            status = .ended
            return
        }
        guard let state = buildState(scenes: scenes) else {
            return stop(scenes.allOff ? .allStatesOff : .idle)
        }
        current = state
        requestFeed?.noteOnScreen(state.scene == .request)
        if backend.hasActivity {
            status = .active
            deliver(state, alert: alert.flatMap { $0.kind == state.scene ? $0.alert : nil })
        } else {
            startIfAllowed(state, trigger: trigger)
        }
    }

    private func buildState(scenes: RafuActivitySceneSettings) -> RafuActivityState? {
        let now = clock.now
        var withContent = Set<RafuActivityScene.Kind>()
        for kind in scenes.enabledOrder where feeds[kind]?.hasContent(now: now) == true {
            withContent.insert(kind)
        }
        guard
            let scene = RafuActivitySceneResolver.resolve(
                settings: scenes, inputs: RafuActivitySceneInputs(withContent: withContent),
                keepsAliveWhenIdle: keepsAliveWhenIdle)
        else { return nil }
        var state = RafuActivityState(
            scene: scene, showsControls: showsControls, wordmark: settings.wordmark,
            writtenAt: now)
        for kind in scenes.enabledOrder {
            feeds[kind]?.contribute(to: &state, now: now)
        }
        // `request` is the card on screen only.
        if scene != .request { state.request = nil }
        page = ((page % state.pageCount) + state.pageCount) % state.pageCount
        state.page = page
        return state
    }

    private func syncFeeds(_ wanted: Set<RafuActivityScene.Kind>) {
        for kind in runningFeeds.subtracting(wanted) {
            feeds[kind]?.stop()
            runningFeeds.remove(kind)
        }
        isStartingFeeds = true
        defer { isStartingFeeds = false }
        for kind in wanted.subtracting(runningFeeds) {
            guard let feed = feeds[kind] else { continue }
            runningFeeds.insert(kind)
            feed.start { [weak self] alert in self?.feedChanged(kind, alert: alert) }
        }
    }

    private func stopFeeds() {
        for kind in runningFeeds { feeds[kind]?.stop() }
        runningFeeds.removeAll()
    }

    private func feedChanged(_ kind: RafuActivityScene.Kind, alert: RafuActivityAlert?) {
        guard runningFeeds.contains(kind), !isStartingFeeds else { return }
        reconcile(.feed, alert: alert.map { (kind, $0) })
    }

    // MARK: - Start and end

    private func startIfAllowed(_ state: RafuActivityState, trigger: Trigger) {
        switch trigger {
        case .launch, .settings, .startAgain:
            startArmed = true
        case .becameActive:
            guard retryOnActivate else { return }
            retryOnActivate = false
            startArmed = true
        case .feed, .timer:
            break
        }
        guard startArmed else { return }
        guard isFrontmost() else {
            startArmed = false
            retryOnActivate = true
            status = .waitingForRafu
            return
        }
        startArmed = false
        var sent = state
        sent.writtenAt = clock.now
        do {
            try backend.start(sent, staleDate: RafuActivityPolicy.staleDate(for: sent))
            Self.log.notice("started, scene \(sent.scene.rawValue, privacy: .public)")
            lastSent = sent
            lastSentAt = sent.writtenAt
            status = .active
            scheduleDeadline()
        } catch {
            Self.log.error("not started: \(String(describing: error), privacy: .public)")
            // macOS refused because Rafu was not in front: one more try the
            // next time Rafu is in front. Not after that try; the status then
            // points to "Start Again".
            retryOnActivate = error == .visibility && trigger != .becameActive
            status = .notAccepted(
                error, retryFailed: error == .visibility && trigger == .becameActive)
        }
    }

    /// Ends the activity (if any) and shows `status`.
    private func stop(_ newStatus: RafuLiveActivityStatus) {
        current = nil
        cancelSending()
        lastSent = nil
        lastSentAt = nil
        retryOnActivate = false
        if let ending = backend.detach() {
            Self.log.notice("ending")
            let previous = endTask
            pendingEnds += 1
            endTask = Task { @MainActor [weak self] in
                await previous?.value
                await ending()
                self?.pendingEnds -= 1
            }
        }
        // Rafu ended it itself: a later change may start it again.
        startArmed = true
        status = newStatus
    }

    // MARK: - Sending

    private func deliver(_ state: RafuActivityState, alert: RafuActivityAlert?) {
        let now = clock.now
        switch RafuActivityPolicy.sendTiming(
            new: state, lastSent: lastSent, lastSentAt: lastSentAt, now: now)
        {
        case .skip:
            scheduleDeadline()
        case .at(let date):
            deferredUntil = date
            scheduleDeadline()
        case .now:
            var sent = state
            sent.writtenAt = now
            var alert = alert
            if alert != nil {
                if RafuActivityPolicy.allowsAlert(lastAlertAt: lastAlertAt, now: now) {
                    lastAlertAt = now
                } else {
                    alert = nil
                }
            }
            enqueue(sent, alert: alert)
        }
    }

    private func enqueue(_ state: RafuActivityState, alert: RafuActivityAlert?) {
        lastSent = state
        lastSentAt = state.writtenAt
        deferredUntil = nil
        // Newest state wins; an alert that did not go yet goes with it.
        pendingSend = (state, alert ?? pendingSend?.alert)
        scheduleDeadline()
        guard drainTask == nil else { return }
        drainTask = Task { @MainActor [weak self] in await self?.drain() }
    }

    private func drain() async {
        while let next = pendingSend {
            pendingSend = nil
            await backend.update(
                next.state, staleDate: RafuActivityPolicy.staleDate(for: next.state),
                alert: next.alert)
        }
        drainTask = nil
    }

    /// Waits until every queued state went to the backend and an ending
    /// activity ended.
    func waitUntilSent() async {
        while let task = drainTask { await task.value }
        await endTask?.value
    }

    private func cancelSending() {
        pendingSend = nil
        deferredUntil = nil
        deadlineTimer?.cancel()
        deadlineTimer = nil
    }

    /// One timer for the deferred usage change and the keep-alive.
    private func scheduleDeadline() {
        deadlineTimer?.cancel()
        deadlineTimer = nil
        guard backend.hasActivity, let lastSentAt else { return }
        var next = lastSentAt.addingTimeInterval(RafuActivityPolicy.keepAliveInterval)
        if let deferredUntil { next = min(next, deferredUntil) }
        deadlineTimer = clock.schedule(after: next.timeIntervalSince(clock.now)) {
            [weak self] in
            guard let self else { return }
            self.deadlineTimer = nil
            self.deferredUntil = nil
            self.reconcile(.timer)
        }
    }

    // MARK: - Island buttons

    /// Runs one island button. Does nothing (returns `false`) when the
    /// switch is off, no activity runs, the build shows no buttons, or the
    /// button does not belong to the scene on screen. A request answer also
    /// needs its slot on screen and the request state on.
    @discardableResult
    func perform(_ action: RafuActivityIntentAction) async -> Bool {
        guard settings.isEnabled, backend.hasActivity, let current, current.showsControls,
            showsControls
        else { return false }
        switch action {
        case .answer(let answer, let slot):
            guard current.scene == .request, settings.scenes.isOn(.request),
                current.request?.slot == slot, let requestFeed
            else { return false }
            return requestFeed.answer(answer, slot: slot)
        case .pauseMeeting, .resumeMeeting, .stopMeeting:
            guard current.scene == .meeting, settings.scenes.isOn(.meeting), let meetingFeed
            else { return false }
            return meetingFeed.perform(action)
        case .showPage(let target):
            guard current.scene == .usage, target >= 0, target < current.pageCount
            else { return false }
            page = target
            reconcile(.feed)
            return true
        }
    }
}

/// Resumes the quit wait once: when the activity ended or the limit passed.
@MainActor
private final class RafuActivityQuitGate {
    var continuation: CheckedContinuation<Void, Never>?

    func open() {
        continuation?.resume()
        continuation = nil
    }
}
