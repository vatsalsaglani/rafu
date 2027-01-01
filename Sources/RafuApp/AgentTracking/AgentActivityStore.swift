import Foundation
import Observation
import RafuCore

/// What the session file of an agent tells about its work in the background.
nonisolated struct AgentChatWork: Equatable, Sendable {
    var work = AgentBackgroundWork()
    /// The ids of the subagents that surely ended.
    var endedSubagents: Set<String> = []
}

/// The app's one view of agent activity from hooks (X11). Notch, titlebar,
/// and Ensemble terminal nodes read it; each keeps its own output-based
/// fallback when no session matches.
///
/// Data flow: the hook helper writes one small file per event into the
/// private spool. This store watches the spool directory (a
/// `DispatchSource` on its file descriptor) only while a provider is
/// connected, drains it off the main actor (oldest first, at most
/// `AgentHookSpool.drainLimit` files per drain, each file deleted after
/// reading), and folds the events into `AgentSessionLedger`. Nothing here
/// logs a payload, a message, or a path.
@MainActor
@Observable
final class AgentActivityStore {
    static let shared = AgentActivityStore()

    static let connectedProvidersKey = "agentTrackingConnectedProviders"
    /// The person's setting "Answer Claude Code permission requests from Up
    /// next". Off by default.
    static let claudeAnswersEnabledKey = "agentTrackingClaudeAnswersEnabled"
    /// Whether Claude Code's answer hook entry is installed, as last seen.
    static let claudeAnswersConnectedKey = "agentTrackingClaudeAnswersConnected"
    /// The person's setting "Answer Antigravity permission requests from Up
    /// next". Off by default.
    static let antigravityAnswersEnabledKey = "agentTrackingAntigravityAnswersEnabled"
    /// Whether Antigravity's answer hook (`PreToolUse`) is installed, as last
    /// seen.
    static let antigravityAnswersConnectedKey = "agentTrackingAntigravityAnswersConnected"
    /// The person's setting "Answer Grok Build permission requests from Up
    /// next". Off by default.
    static let grokAnswersEnabledKey = "agentTrackingGrokAnswersEnabled"
    /// Whether Grok Build's answer hook (`PreToolUse`) is installed, as last
    /// seen.
    static let grokAnswersConnectedKey = "agentTrackingGrokAnswersConnected"
    /// The clock ticks this often while sessions exist, to age states.
    static let clockInterval: Duration = .seconds(30)
    /// Bounds one drain call; the next spool change or tick continues.
    static let maximumPassesPerDrain = 8
    /// The acknowledged-reply set never grows past this many entries.
    static let maximumAcknowledgedReplies = 256

    /// Sessions that need the person first, then the most recent.
    private(set) var sessions: [TrackedAgentSession] = []
    /// Updated on each drain and clock tick, so time-based states (fresh
    /// reply, stale work) recompute.
    private(set) var now = Date()
    private(set) var connectedProviders: Set<AgentHookProvider>
    /// The Settings switch. Off by default; on its own it installs nothing.
    private(set) var claudeAnswersEnabled: Bool
    /// The answer entry is in Claude Code's settings (a separate Connect).
    private(set) var claudeAnswersConnected: Bool
    /// The Antigravity switch. Off by default; it installs nothing, and it is
    /// enough for an answer (`AntigravityAnswerPolicy`).
    private(set) var antigravityAnswersEnabled: Bool
    /// Antigravity's answer hook is in its hooks file (a separate Connect).
    /// Then each answer needs an event of it too.
    private(set) var antigravityAnswersConnected: Bool
    /// The Grok Build switch. Off by default; on its own it installs nothing.
    private(set) var grokAnswersEnabled: Bool
    /// Grok Build's answer hook is in Rafu's Grok hook file (a separate
    /// Connect).
    private(set) var grokAnswersConnected: Bool
    /// Bumped only when `markReplyRead` actually acknowledges a reply, so an
    /// Ensemble card's `.onChange` has something to key off without ticking
    /// on every no-op call (every tab-selection sync calls `markReplyRead`).
    private(set) var acknowledgedRevision = 0
    /// Bumped when a session ends a turn with a new reply, or starts waiting
    /// for approval or an answer. Rafu Voice observes only this counter, so a
    /// tool event in a busy session does not wake it.
    private(set) var replyRevision = 0

    /// What the open conversations of the chat know about work in the
    /// background, by terminal. Numbers and ids only.
    private(set) var chatWork: [UUID: AgentChatWork] = [:]

    /// Called once per fold with the providers that ended a turn in fresh
    /// events (`UsageRefreshTrigger.isFreshTurnEnd`), so usage can refresh
    /// right after an agent turn. A closure, not observed state: no view
    /// re-renders for it. Never carries an event, a message, or a path.
    @ObservationIgnored var onTurnEnded: (@MainActor (Set<AgentHookProvider>) -> Void)?
    /// The sessions whose turn ended in the fold that last called
    /// `onTurnEnded`: provider and session id only. Usage reads it in that
    /// call to refresh only the profile account of the node that ran it.
    @ObservationIgnored private(set) var lastEndedTurnSessions: Set<UsageTurnEndSession> = []

    let paths: AgentTrackingPaths
    @ObservationIgnored private var ledger = AgentSessionLedger()
    @ObservationIgnored private var acknowledgedReplies: Set<UUID> = []
    @ObservationIgnored private var acknowledgedReplyOrder: [UUID] = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var watcher: (any DispatchSourceFileSystemObject)?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var isDraining = false
    @ObservationIgnored private var drainsAgain = false
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isOpeningWatcher = false
    @ObservationIgnored private let appProcessID = ProcessInfo.processInfo.processIdentifier
    /// Answers Claude Code permission requests from Up next. Holds the watch
    /// lock only while `wantsAnswerWatch` is true.
    @ObservationIgnored let claudeAnswers: ClaudePermissionAnswerCoordinator
    /// Answers Antigravity permission questions from Up next by one checked
    /// key press. The switch alone is enough; it holds its own watch lock
    /// only while the answer hook is connected and events arrive.
    @ObservationIgnored let antigravityAnswers: AntigravityRequestCoordinator
    /// Answers Grok Build permission questions and single-choice questions
    /// from Up next by one checked key press. Holds its own watch lock only
    /// while `wantsAnswerWatch` is true for Grok Build.
    @ObservationIgnored let grokAnswers: GrokRequestCoordinator
    /// Whether a process id still names a running process. Antigravity has
    /// no session-end event, so its session ends when the `agy` process is
    /// gone. A test seam; the default is one `kill(pid, 0)`.
    @ObservationIgnored private let isProcessAlive: (Int32) -> Bool
    /// Whether an `agy` message waiter is registered in a terminal
    /// (`CanvasLiveBridge.hasMessageWaiter`). A test seam.
    @ObservationIgnored private let messageWaiter: @MainActor (UUID) -> Bool
    /// The conversation that a terminal shows in place of its start session.
    @ObservationIgnored private let shownSession: @MainActor (String) -> String?
    /// Since when the Codex relay of a terminal gives Rafu each request
    /// (`CanvasLiveBridge.codexRequestsSince`). A test seam.
    @ObservationIgnored private let codexRequestsSince: @MainActor (UUID) -> Date?
    @ObservationIgnored private let agentRequests: AgentRequestStore

    /// `terminals` is a test seam: the live Rafu terminals an answerable
    /// event can belong to. The default reads every open workspace window.
    init(
        paths: AgentTrackingPaths = AgentTrackingPaths(identity: .current),
        defaults: UserDefaults = .standard,
        agentRequests: AgentRequestStore = .shared,
        terminals: (@MainActor () -> [AgentTerminalCandidate])? = nil,
        antigravityTerminals: AntigravityRequestCoordinator.Terminals? = nil,
        grokTerminals: GrokRequestCoordinator.Terminals? = nil,
        isProcessAlive: @escaping (Int32) -> Bool = AgentActivityStore.processExists,
        messageWaiter: @escaping @MainActor (UUID) -> Bool = {
            CanvasLiveBridge.shared.hasMessageWaiter(controllerID: $0)
        },
        shownSession: @escaping @MainActor (String) -> String? = {
            AgentShownSessions.shared.shownSessionID(startSessionID: $0)
        },
        codexRequestsSince: @escaping @MainActor (UUID) -> Date? = {
            // The bridge itself does not make its connections observable.
            _ = CanvasLiveBridge.shared.revision
            return CanvasLiveBridge.shared.codexRequestsSince(controllerID: $0)
        }
    ) {
        self.paths = paths
        self.defaults = defaults
        self.isProcessAlive = isProcessAlive
        self.messageWaiter = messageWaiter
        self.shownSession = shownSession
        self.codexRequestsSince = codexRequestsSince
        self.agentRequests = agentRequests
        let raw = defaults.stringArray(forKey: Self.connectedProvidersKey) ?? []
        connectedProviders = Set(raw.compactMap(AgentHookProvider.init(rawValue:)))
        claudeAnswersEnabled = defaults.bool(forKey: Self.claudeAnswersEnabledKey)
        claudeAnswersConnected = defaults.bool(forKey: Self.claudeAnswersConnectedKey)
        antigravityAnswersEnabled = defaults.bool(forKey: Self.antigravityAnswersEnabledKey)
        antigravityAnswersConnected = defaults.bool(forKey: Self.antigravityAnswersConnectedKey)
        grokAnswersEnabled = defaults.bool(forKey: Self.grokAnswersEnabledKey)
        grokAnswersConnected = defaults.bool(forKey: Self.grokAnswersConnectedKey)
        claudeAnswers = ClaudePermissionAnswerCoordinator(
            channel: AgentAnswerChannel(spool: paths.spool),
            requests: agentRequests,
            terminals: terminals ?? Self.liveTerminalCandidates)
        antigravityAnswers = AntigravityRequestCoordinator(
            channel: AgentAnswerChannel(directory: paths.antigravityAnswers),
            requests: agentRequests,
            terminals: antigravityTerminals ?? Self.liveAntigravityTerminals,
            isProcessAlive: isProcessAlive)
        grokAnswers = GrokRequestCoordinator(
            channel: AgentAnswerChannel(directory: paths.grokAnswers),
            requests: agentRequests,
            terminals: grokTerminals ?? Self.liveGrokTerminals,
            isProcessAlive: isProcessAlive)
        let candidates = terminals ?? Self.liveTerminalCandidates
        claudeAnswers.terminalsShowing = { [weak self] id in
            self?.terminals(showing: id, in: candidates()) ?? []
        }
    }

    /// `false` only when the process is surely gone (`ESRCH`). A process of
    /// another user (`EPERM`) still runs.
    nonisolated static func processExists(_ processID: Int32) -> Bool {
        guard processID > 1 else { return false }
        return kill(processID, 0) == 0 || errno != ESRCH
    }

    /// Every live terminal in every open workspace window.
    static func liveTerminalCandidates() -> [AgentTerminalCandidate] {
        liveControllers().map(candidate)
    }

    /// Every live terminal, as the Antigravity coordinator reads it. The
    /// process in front is checked, the screen is read and a digit is typed
    /// only through these closures.
    static func liveAntigravityTerminals() -> [AntigravityRequestCoordinator.Terminal] {
        liveControllers().map { controller in
            AntigravityRequestCoordinator.Terminal(
                candidate: candidate(controller),
                runsAntigravity: controller.hasLiveProcess
                    && controller.observedAgentProvider == .antigravity,
                isAntigravityInFront: { [weak controller] in
                    controller?.isAgentInFront(.antigravity) ?? false
                },
                status: controller.antigravityStatus,
                readScreen: { [weak controller] in
                    controller?.recentOutputLines(maxLines: 1_000, fullViewport: true)
                },
                sendDigit: { [weak controller] digit in
                    controller?.sendAnswerDigit(digit) ?? false
                })
        }
    }

    /// Every live terminal, as the Grok Build coordinator reads it. The
    /// screen is read and a digit is typed only through these closures; the
    /// digit goes only to a terminal whose agent is still `grok`.
    static func liveGrokTerminals() -> [GrokRequestCoordinator.Terminal] {
        liveControllers().map { controller in
            let inputs = [controller.lastUserKeyDate, controller.lastProgramInputDate]
            return GrokRequestCoordinator.Terminal(
                candidate: candidate(controller),
                runsGrok: controller.hasLiveProcess
                    && controller.observedAgentProvider == .grokBuild,
                status: controller.antigravityStatus,
                lastInput: inputs.compactMap { $0 }.max(),
                readScreen: { [weak controller] in
                    controller?.recentOutputLines(maxLines: 1_000, fullViewport: true)
                },
                sendDigit: { [weak controller] digit in
                    controller?.sendAnswerDigit(digit, expecting: .grokBuild) ?? false
                })
        }
    }

    private static func liveControllers() -> [WorkspaceTerminalController] {
        WorkspaceWindowRegistry.shared.entries.values
            .compactMap(\.session)
            .flatMap { $0.terminal.sessions }
            .filter(\.hasLiveProcess)
    }

    // MARK: - Lifecycle

    /// Starts watching when a provider is connected. Idempotent. Installs
    /// nothing and changes no agent configuration.
    func start() {
        isStarted = true
        // Antigravity answers need no hook.
        updateAnswerWatch()
        guard !connectedProviders.isEmpty, watcher == nil, !isOpeningWatcher else { return }
        isOpeningWatcher = true
        let spool = paths.spool
        Task { [self] in
            defer { isOpeningWatcher = false }
            guard let descriptor = await AgentActivityIO.openSpool(spool) else { return }
            guard isStarted, !connectedProviders.isEmpty, watcher == nil else {
                close(descriptor)
                return
            }
            let source = AgentActivityIO.makeWatcher(descriptor: descriptor) { [weak self] in
                await self?.drain()
            }
            watcher = source
            source.resume()
            updateAnswerWatch()
            await drain()
        }
    }

    func stop() {
        isStarted = false
        watcher?.cancel()
        watcher = nil
        clock?.cancel()
        clock = nil
        updateAnswerWatch()
    }

    /// App quit: releases the answer watch lock and drops the open Claude
    /// requests. The helpers see the free lock and leave Claude's dialog.
    func stopAnswering() {
        claudeAnswers.stop()
        antigravityAnswers.stop()
        grokAnswers.stop()
    }

    /// A terminal accepted an Antigravity or Grok Build status report or
    /// dropped its status (`WorkspaceTerminalController.onAntigravityStatus`).
    func noteAntigravityStatus(controllerID: UUID) {
        antigravityAnswers.statusChanged(controllerID: controllerID)
        grokAnswers.statusChanged(controllerID: controllerID)
    }

    // MARK: - Answering Claude Code requests

    /// Whether Rafu may hold the answer watch lock: the person turned the
    /// setting on, both Claude Code entries are connected, and the spool is
    /// watched (so an answerable event is drained at once). In every other
    /// case a held lock would only make each helper wait for nothing.
    static func wantsAnswerWatch(
        watching: Bool, enabled: Bool, answerEntryConnected: Bool, claudeConnected: Bool
    ) -> Bool {
        watching && enabled && answerEntryConnected && claudeConnected
    }

    /// The Settings switch.
    func setClaudeAnswersEnabled(_ enabled: Bool) {
        claudeAnswersEnabled = enabled
        defaults.set(enabled, forKey: Self.claudeAnswersEnabledKey)
        updateAnswerWatch()
    }

    /// Records a Connect or Disconnect of the answer entry.
    func setClaudeAnswersConnected(_ connected: Bool) {
        claudeAnswersConnected = connected
        defaults.set(connected, forKey: Self.claudeAnswersConnectedKey)
        updateAnswerWatch()
    }

    /// The Antigravity switch: the trust transition. After it, Rafu may
    /// press a key that approves a command.
    func setAntigravityAnswersEnabled(_ enabled: Bool) {
        antigravityAnswersEnabled = enabled
        defaults.set(enabled, forKey: Self.antigravityAnswersEnabledKey)
        updateAnswerWatch()
    }

    /// Records a Connect or Disconnect of Antigravity's answer hook.
    func setAntigravityAnswersConnected(_ connected: Bool) {
        antigravityAnswersConnected = connected
        defaults.set(connected, forKey: Self.antigravityAnswersConnectedKey)
        updateAnswerWatch()
    }

    /// The Grok Build switch.
    func setGrokAnswersEnabled(_ enabled: Bool) {
        grokAnswersEnabled = enabled
        defaults.set(enabled, forKey: Self.grokAnswersEnabledKey)
        updateAnswerWatch()
    }

    /// Records a Connect or Disconnect of Grok Build's answer hook.
    func setGrokAnswersConnected(_ connected: Bool) {
        grokAnswersConnected = connected
        defaults.set(connected, forKey: Self.grokAnswersConnectedKey)
        updateAnswerWatch()
    }

    private func updateAnswerWatch() {
        let watching = isStarted && watcher != nil
        claudeAnswers.setWatching(
            Self.wantsAnswerWatch(
                watching: watching,
                enabled: claudeAnswersEnabled,
                answerEntryConnected: claudeAnswersConnected,
                claudeConnected: connectedProviders.contains(.claude)))
        antigravityAnswers.setAnswers(
            enabled: isStarted && antigravityAnswersEnabled,
            hookConnected: antigravityAnswersConnected,
            hookWatching: watching && connectedProviders.contains(.agy))
        grokAnswers.setWatching(
            Self.wantsAnswerWatch(
                watching: watching,
                enabled: grokAnswersEnabled,
                answerEntryConnected: grokAnswersConnected,
                claudeConnected: connectedProviders.contains(.grok)))
    }

    /// Records a Connect or Disconnect from Settings, then starts or stops
    /// watching.
    func setConnected(_ provider: AgentHookProvider, _ connected: Bool) {
        if connected {
            connectedProviders.insert(provider)
        } else {
            connectedProviders.remove(provider)
        }
        defaults.set(
            connectedProviders.map(\.rawValue).sorted(), forKey: Self.connectedProvidersKey)
        if connectedProviders.isEmpty {
            watcher?.cancel()
            watcher = nil
        } else if isStarted {
            start()
        }
        updateAnswerWatch()
    }

    // MARK: - Draining

    /// Reads one bounded batch off the main actor and folds it. Re-entrant
    /// calls coalesce into one more pass.
    func drain() async {
        if isDraining {
            drainsAgain = true
            return
        }
        isDraining = true
        defer { isDraining = false }
        var passes = 0
        repeat {
            drainsAgain = false
            passes += 1
            let events = await AgentActivityIO.readBatch(paths.spool)
            apply(events, at: Date())
            // A full batch means more files may be waiting.
            if events.count >= AgentHookSpool.drainLimit { drainsAgain = true }
        } while drainsAgain && passes < Self.maximumPassesPerDrain
    }

    /// Folds events into the ledger and publishes. Internal for tests.
    func apply(_ events: [AgentHookEvent], at date: Date) {
        var changed = false
        let before = Self.attentionMarks(ledger)
        var endedTurns: Set<AgentHookProvider> = []
        var endedSessions: Set<UsageTurnEndSession> = []
        for event in events where ledger.apply(event) {
            changed = true
            // Only events the ledger accepted, and only fresh ones: a spool
            // replayed at launch must not start a usage read burst.
            if UsageRefreshTrigger.isFreshTurnEnd(event, now: date) {
                endedTurns.insert(event.provider)
                endedSessions.insert(
                    UsageTurnEndSession(provider: event.provider, sessionID: event.sessionID))
            }
        }
        if endGoneAgentSessions(at: date) { changed = true }
        if changed, Self.attentionMarks(ledger) != before { replyRevision += 1 }
        // Without its start session a terminal has no link to what it shows.
        let kept = ledger.sessionsByKey.values
            .filter { shownSessionID(inPlaceOf: $0) != nil }.map(\.sessionID)
        if ledger.expire(now: date, keeping: Set(kept)) { changed = true }
        now = date
        if changed { sessions = ledger.sessions }
        // After the fold, so a resolving event and a new request are seen in
        // spool order. Also runs on each clock tick, to expire requests.
        claudeAnswers.handle(events)
        antigravityAnswers.handle(events)
        grokAnswers.handle(events)
        updateClock()
        if !endedTurns.isEmpty {
            lastEndedTurnSessions = endedSessions
            onTurnEnded?(endedTurns)
        }
    }

    /// Ends each live session that recorded an agent process (Antigravity)
    /// whose process is gone. One system call per such session; runs on each
    /// fold and clock tick. Returns whether anything ended.
    private func endGoneAgentSessions(at date: Date) -> Bool {
        var ended = false
        for (key, row) in ledger.sessionsByKey
        where row.state != .ended && row.provider == .agy {
            guard let processID = row.agentProcessID, !isProcessAlive(processID) else { continue }
            if ledger.end(sessionKey: key, at: date) { ended = true }
        }
        return ended
    }

    /// What Voice announces per session: the reply, or the waiting state.
    /// Equal marks before and after a fold mean nothing new to say.
    private static func attentionMarks(_ ledger: AgentSessionLedger) -> [UUID: AttentionMark] {
        var marks: [UUID: AttentionMark] = [:]
        for row in ledger.sessionsByKey.values {
            let mark = AttentionMark(
                replyEventID: row.replyEventID,
                state: row.needsAttention ? row.state : nil)
            if mark.replyEventID != nil || mark.state != nil { marks[row.rowID] = mark }
        }
        return marks
    }

    private struct AttentionMark: Equatable {
        let replyEventID: UUID?
        let state: AgentSessionState?
    }

    /// The clock runs only while sessions exist: each tick drains (which
    /// also expires old sessions) and refreshes `now`.
    private func updateClock() {
        if sessions.isEmpty {
            clock?.cancel()
            clock = nil
            return
        }
        guard clock == nil else { return }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.clockInterval, tolerance: Self.clockInterval / 6)
                guard !Task.isCancelled, let self else { return }
                await self.drain()
            }
        }
    }

    // MARK: - Reading

    /// The live session that runs in `controller`, if any.
    ///
    /// An Antigravity or Grok Build session reads with the terminal's newest
    /// OSC 7501 status laid over it (`AntigravityStatusOverlay`), while the
    /// program that sent it is the terminal's agent, so every surface (notch,
    /// Up next, node header,
    /// `agent_configure`) shows one state. A Codex session reads with the
    /// request table of its relay laid over it (`CodexRequestOverlay`).
    func trackedSession(for controller: WorkspaceTerminalController) -> TrackedAgentSession? {
        guard let session = hookSession(for: controller) else { return nil }
        if session.provider == .codex {
            return withCodexRequests(session, controllerID: controller.id)
        }
        guard let snapshot = controller.antigravityStatus,
            session.provider == AntigravityStatusOverlay.provider(of: snapshot.status.app),
            controller.observedAgentProvider
                == WorkspaceTerminalController.agent(reporting: snapshot.status.app)
        else { return session }
        return AntigravityStatusOverlay.apply(
            snapshot.status, to: session, waiterHeld: messageWaiter(controller.id))
    }

    /// `session` with what the Codex relay of the terminal knows. Internal for
    /// tests.
    func withCodexRequests(_ session: TrackedAgentSession, controllerID: UUID)
        -> TrackedAgentSession
    {
        let since = codexRequestsSince(controllerID).map {
            max($0, agentRequests.lastFull[controllerID] ?? .distantPast)
        }
        return CodexRequestOverlay.apply(
            to: session, trustedSince: since, request: agentRequests.current(for: controllerID))
    }

    /// The live session that `controller` shows as its hooks report it, with no
    /// OSC 7501 status laid over it. For a Claude Code conversation that runs in
    /// the background, that is not the session of the terminal's own process.
    func hookSession(for controller: WorkspaceTerminalController) -> TrackedAgentSession? {
        ownSession(for: controller).map(sessionShown(inPlaceOf:))
    }

    /// The live session that runs in `controller` itself.
    func ownSession(for controller: WorkspaceTerminalController) -> TrackedAgentSession? {
        guard !sessions.isEmpty, controller.hasLiveProcess else { return nil }
        return AgentTerminalMatcher.session(for: Self.candidate(controller), in: sessions)
    }

    /// The Claude Code conversation that `controller` shows in place of its own
    /// session. Nil when it shows its own.
    func shownSessionID(for controller: WorkspaceTerminalController) -> String? {
        ownSession(for: controller).flatMap(shownSessionID(inPlaceOf:))
    }

    private func shownSessionID(inPlaceOf own: TrackedAgentSession) -> String? {
        own.provider == .claude ? shownSession(own.sessionID) : nil
    }

    /// The terminals that show the conversation `id` in place of their own.
    private func terminals(showing id: String, in candidates: [AgentTerminalCandidate]) -> [UUID] {
        candidates.filter { candidate in
            AgentTerminalMatcher.session(for: candidate, in: sessions)
                .flatMap(shownSessionID(inPlaceOf:)) == id
        }.map(\.id)
    }

    /// The row of the shown conversation, else `own`: without a row the hooks
    /// told nothing about it.
    func sessionShown(inPlaceOf own: TrackedAgentSession) -> TrackedAgentSession {
        guard let id = shownSessionID(inPlaceOf: own) else { return own }
        return sessions.first {
            $0.provider == .claude && $0.sessionID == id && $0.state != .ended
        } ?? own
    }

    /// Live sessions that run outside every terminal in `controllers` and
    /// outside Rafu itself (another terminal app, an editor).
    func externalSessions(excluding controllers: [WorkspaceTerminalController])
        -> [TrackedAgentSession]
    {
        externalSessions(terminals: controllers.filter(\.hasLiveProcess).map(Self.candidate))
    }

    func externalSessions(terminals: [AgentTerminalCandidate]) -> [TrackedAgentSession] {
        guard !sessions.isEmpty else { return [] }
        // A terminal shows these, so they are not outside Rafu.
        let shown = Set(
            terminals.compactMap { AgentTerminalMatcher.session(for: $0, in: sessions) }
                .compactMap(shownSessionID(inPlaceOf:)))
        return AgentTerminalMatcher.externalSessions(
            sessions, terminals: terminals, appProcessID: appProcessID
        ).filter { $0.provider != .claude || !shown.contains($0.sessionID) }
    }

    // MARK: - Work in the background

    /// - Parameter work: Nil when no conversation reads the terminal.
    func setChatWork(_ work: AgentChatWork?, controllerID: UUID) {
        guard chatWork[controllerID] != work else { return }
        chatWork[controllerID] = work
    }

    /// What still runs for the agent in `controller`, from its session file when
    /// a chat reads it, and from its hooks.
    func backgroundWork(for controller: WorkspaceTerminalController) -> AgentBackgroundWork {
        let chat = chatWork[controller.id]
        return AgentBackgroundWork.joined(
            file: chat?.work, ended: chat?.endedSubagents ?? [],
            hooks: trackedSession(for: controller)?.subagents ?? [])
    }

    // MARK: - Reply acknowledgement

    /// Marks `controller`'s current reply read: a `doneUnread` card becomes
    /// `done`. Called on every focus funnel, including every tab-selection
    /// sync, so it is a cheap no-op without a matched session, without a
    /// reply on it, or when that reply is already acknowledged — none of
    /// those paths touch `acknowledgedRevision`.
    func markReplyRead(for controller: WorkspaceTerminalController) {
        guard let replyEventID = trackedSession(for: controller)?.replyEventID else { return }
        markReplyRead(replyEventID: replyEventID)
    }

    /// Whether `controller`'s current reply (if it has one) was read. `true`
    /// without a matched session or without a reply: there is nothing to
    /// hide a `doneUnread` behind.
    func isReplyAcknowledged(for controller: WorkspaceTerminalController) -> Bool {
        guard let replyEventID = trackedSession(for: controller)?.replyEventID else { return true }
        return isReplyAcknowledged(replyEventID: replyEventID)
    }

    /// The pure FIFO/revision core, callable without a controller so it
    /// stays testable on its own.
    func markReplyRead(replyEventID: UUID) {
        guard !acknowledgedReplies.contains(replyEventID) else { return }
        acknowledgedReplies.insert(replyEventID)
        acknowledgedReplyOrder.append(replyEventID)
        if acknowledgedReplyOrder.count > Self.maximumAcknowledgedReplies {
            let overflow = acknowledgedReplyOrder.count - Self.maximumAcknowledgedReplies
            for old in acknowledgedReplyOrder.prefix(overflow) { acknowledgedReplies.remove(old) }
            acknowledgedReplyOrder.removeFirst(overflow)
        }
        acknowledgedRevision += 1
    }

    func isReplyAcknowledged(replyEventID: UUID) -> Bool {
        // The set is not observed. Without this read a card shows "unread"
        // until something else runs its body.
        _ = acknowledgedRevision
        return acknowledgedReplies.contains(replyEventID)
    }

    static func candidate(_ controller: WorkspaceTerminalController) -> AgentTerminalCandidate {
        AgentTerminalCandidate(
            id: controller.id,
            processID: controller.shellProcessID,
            cwd: controller.currentDirectoryPath ?? controller.startingDirectory,
            // Not `resolvedAgentProvider`: that one asks this store first.
            provider: controller.observedAgentProvider.flatMap(AgentHookProvider.init(cli:)))
    }
}

/// The store's blocking work, always off the main actor.
nonisolated enum AgentActivityIO {
    @concurrent
    static func readBatch(_ spool: URL) async -> [AgentHookEvent] {
        (try? AgentHookSpool.drain(directory: spool)) ?? []
    }

    /// Creates the spool (0700) if needed and opens it for event-only
    /// watching. `nil` when either step fails.
    @concurrent
    static func openSpool(_ spool: URL) async -> Int32? {
        do {
            try FileManager.default.createDirectory(
                at: spool, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        let descriptor = open(spool.path, O_EVTONLY)
        return descriptor >= 0 ? descriptor : nil
    }

    /// A directory watcher whose handler only schedules `onChange` on the
    /// main actor. Built here, outside any actor, so the handler closure is
    /// never inferred main-actor-isolated.
    static func makeWatcher(
        descriptor: Int32, onChange: @escaping @MainActor @Sendable () async -> Void
    ) -> any DispatchSourceFileSystemObject {
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler {
            Task { @MainActor in await onChange() }
        }
        source.setCancelHandler { close(descriptor) }
        return source
    }
}
