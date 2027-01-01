import Foundation
import Observation
import RafuCore

/// What the Antigravity coordinator remembers: the newest answer-mode hook
/// events of each `agy` session, and the request it opened for each terminal.
/// A value type with no I/O, so tests drive it directly.
nonisolated struct AntigravityRequestBook: Equatable, Sendable {
    /// What a terminal's open entry is.
    enum Phase: Equatable, Sendable {
        /// A read-only "Open terminal" row: some signal is missing.
        /// `attempts` counts the looks at the screen for this question.
        case notice(attempts: Int)
        /// Allow and Deny rows that may become one key press.
        /// `eventID` is `nil` for an answer with two signals (no hook).
        case answerable(AntigravityPermissionMatch, eventID: UUID?)
        /// A digit was typed. No row; the watchdog looks once more.
        case sent
        /// "Could not answer. Open the terminal." until the question ends.
        case failed
    }

    /// One terminal's entry for one status report (`sequence`).
    struct Entry: Equatable, Sendable {
        /// The request key in `AgentRequestStore`; `nil` for `.sent`.
        var key: UUID?
        let sequence: Int
        var phase: Phase
    }

    /// At most this many sessions are remembered.
    static let sessionLimit = 64
    /// Events that end what an earlier `PreToolUse` asked: a new turn, a
    /// turn end, or a new session.
    static let boundaryEvents: Set<String> = [
        "UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionStart", "SessionEnd",
    ]

    /// At most this many commands of one session are remembered.
    static let eventLimit = 8

    /// One session: its answer-mode command events since its last boundary
    /// event, oldest first. Parallel calls send their events before the first
    /// question, so more than one is open.
    struct Session: Equatable, Sendable {
        var events: [AgentHookEvent] = []
        var boundary = Date.distantPast
        var lastTime: Date { max(boundary, events.last?.time ?? .distantPast) }
    }

    private(set) var sessions: [String: Session] = [:]
    private(set) var entries: [UUID: Entry] = [:]

    /// Records one drained event. Only the command events and the boundary
    /// events of Antigravity count.
    mutating func record(_ event: AgentHookEvent) {
        guard event.provider == .agy else { return }
        var session = sessions[event.sessionID] ?? Session()
        if event.hookEventName == AgentHookAntigravityInput.answerEventName,
            event.requestSummary != nil,
            event.toolName.flatMap({ AntigravityPermissionMatch.toolLabels[$0] }) != nil
        {
            guard event.time > session.boundary,
                !session.events.contains(where: { $0.id == event.id })
            else { return }
            let place =
                session.events.firstIndex { $0.time > event.time } ?? session.events.endIndex
            session.events.insert(event, at: place)
            session.events = session.events.suffix(Self.eventLimit)
        } else if Self.boundaryEvents.contains(event.hookEventName) {
            session.boundary = max(session.boundary, event.time)
            session.events.removeAll { $0.time <= event.time }
        } else {
            return
        }
        sessions[event.sessionID] = session
        if sessions.count > Self.sessionLimit,
            let oldest = sessions.min(by: { $0.value.lastTime < $1.value.lastTime })?.key
        {
            sessions.removeValue(forKey: oldest)
        }
    }

    /// A question that ended: the status message it had, and when.
    private struct EndedQuestion: Equatable, Sendable {
        let message: String?
        let date: Date

        /// The hook runs before `agy` asks, so an older `PreToolUse` that
        /// this message can name belongs to this question. Another command of
        /// the same parallel calls does not: its question comes next. The
        /// brief message can name each command, so it ends them all.
        func used(_ event: AgentHookEvent) -> Bool {
            guard event.time <= date else { return false }
            guard let message, let tool = event.toolName,
                let command = event.requestSummary?.command
            else { return true }
            return AntigravityPermissionMatch.statusMessages(toolName: tool, command: command)
                .contains(message)
        }
    }

    private var endedQuestions: [UUID: [EndedQuestion]] = [:]
    /// The status message of the question that each terminal shows now.
    private var openQuestions: [UUID: String?] = [:]

    /// A terminal's status: a question, or the end of the one before.
    mutating func noteStatus(
        _ status: AntigravityTerminalStatus, of controllerID: UUID, at date: Date
    ) {
        if status.isPermission {
            openQuestions.updateValue(status.message, forKey: controllerID)
        } else if let message = openQuestions.removeValue(forKey: controllerID) {
            endedQuestions[controllerID, default: []].append(.init(message: message, date: date))
            endedQuestions[controllerID] = endedQuestions[controllerID]?.suffix(Self.eventLimit)
        }
    }

    mutating func forget(controllerID: UUID) {
        endedQuestions.removeValue(forKey: controllerID)
        openQuestions.removeValue(forKey: controllerID)
    }

    /// The command events of the sessions whose helper ran below the
    /// terminal's process (its shell or agent), with no question of their own
    /// that ended, newest first. The process chain only: never the folder rule.
    func events(for terminal: AgentTerminalCandidate) -> [AgentHookEvent] {
        guard let processID = terminal.processID, processID > 1 else { return [] }
        let ended = endedQuestions[terminal.id] ?? []
        return sessions.values.flatMap(\.events)
            .filter { event in
                event.ancestorProcessIDs.contains(processID) && !ended.contains { $0.used(event) }
            }
            .sorted { $0.time == $1.time ? $0.id.uuidString > $1.id.uuidString : $0.time > $1.time }
    }

    func entry(for controllerID: UUID) -> Entry? { entries[controllerID] }

    mutating func set(_ entry: Entry?, for controllerID: UUID) {
        entries[controllerID] = entry
    }

    mutating func removeAll() -> [UUID: Entry] {
        defer { entries = [:] }
        return entries
    }
}

/// Answers Antigravity (`agy`) permission questions from the Up next row by
/// one checked key press. `agy` has no other way to take an answer: a hook
/// can only hold or deny, and there is no permission-request event. This is
/// the one exception, for Antigravity only, to "the answer goes on the
/// agent's own channel" (the decision record about answering agent requests
/// from Up next, amendment for Antigravity).
///
/// These signals must agree before a row offers Allow and Deny, and again,
/// in one main-actor turn with no suspension, before a digit is typed:
///
/// 1. the terminal's status (OSC 7501) is `blocked:kind=permission` with an
///    exact message, while `agy` is the terminal's agent;
/// 2. a fresh read of the full viewport shows the known command dialog for
///    that command (`AntigravityPermissionDialog`);
/// 3. only when the answer hook is connected: an answer-mode `PreToolUse`
///    event of the session that the process chain puts in that terminal is
///    the command the message names ("Approve Bash: <command>"), and its own
///    question did not end yet. Parallel calls have more than one.
///
/// With no answer hook, `AntigravityAnswerPolicy` says if two signals are
/// enough. Then the process in front of the terminal must be `agy` at that
/// moment. `agy` cuts a long command in the status: then the card shows the
/// command rows of the screen, and the same rows must be there at the click.
/// Rafu never falls back to two signals when the hook is connected and names
/// no such command.
///
/// Any other case is a read-only notice ("Open terminal"). Allow types the
/// allow-once digit, Deny the deny-once digit; a session or lasting grant
/// is never offered (`PersistPolicy.current`). After the key the request
/// closes; when the question is still the same 2 s later, the row says
/// "Could not answer. Open the terminal." There is no second key. Request
/// and screen text never reach a log.
@MainActor
final class AntigravityRequestCoordinator {
    /// One live terminal, reduced to what the coordinator needs.
    struct Terminal {
        let candidate: AgentTerminalCandidate
        /// A live process, and `agy` is the terminal's agent.
        let runsAntigravity: Bool
        /// A fresh check that the process in front of the terminal is `agy`.
        /// It takes the place of the process id in the hook event.
        let isAntigravityInFront: @MainActor () -> Bool
        let status: AntigravityStatusSnapshot?
        /// The full viewport, or `nil` when no view is mounted.
        let readScreen: @MainActor () -> [String]?
        /// Types one digit; `false` when the terminal refused.
        let sendDigit: @MainActor (Int) -> Bool
    }

    typealias Terminals = @MainActor () -> [Terminal]
    /// Runs `work` after `delay` on the main actor. A test seam.
    typealias Schedule = @MainActor (Duration, @escaping @MainActor () -> Void) -> Void

    /// Seconds after a key press before the "Could not answer" check.
    static let watchdogDelay: Duration = .seconds(2)
    /// The first look at the screen waits for the dialog to be drawn: the
    /// status arrives in the same output as the dialog, before its rows.
    static let firstLookDelay: Duration = .milliseconds(60)
    static let retryDelay: Duration = .milliseconds(250)
    /// Looks at the screen for one question before the row stays a notice.
    static let maximumLooks = 8

    static let reasonLabel = "Antigravity says (not checked by Rafu):"
    static let noticeReason = "Permission request"
    static let noticeFallbackText = "Antigravity asks for permission."
    static let failedText = "Could not answer. Open the terminal."

    private let channel: AgentAnswerChannel
    private let requests: AgentRequestStore
    private let terminals: Terminals
    private let schedule: Schedule
    /// Whether the `agy` process of the event still runs. A test seam; the
    /// default is one `kill(pid, 0)`.
    private let isProcessAlive: (Int32) -> Bool
    private let allowsTwoSignals: Bool
    /// The switch is on, and Rafu has the signals that it needs.
    private(set) var isEnabled = false
    private var isHookConnected = false
    private var lock: AgentAnswerWatchLock?
    private(set) var book = AntigravityRequestBook()
    private var isObserving = false

    /// `channel` is the Antigravity watch-lock folder
    /// (`AgentTrackingPaths.antigravityAnswers`): no answer file is written.
    init(
        channel: AgentAnswerChannel,
        requests: AgentRequestStore,
        terminals: @escaping Terminals,
        isProcessAlive: @escaping (Int32) -> Bool = AgentActivityStore.processExists,
        allowsTwoSignals: Bool = AntigravityAnswerPolicy.allowsTwoSignals,
        schedule: Schedule? = nil
    ) {
        self.channel = channel
        self.requests = requests
        self.terminals = terminals
        self.isProcessAlive = isProcessAlive
        self.allowsTwoSignals = allowsTwoSignals
        self.schedule =
            schedule ?? { delay, work in
                Task { @MainActor in
                    try? await Task.sleep(for: delay)
                    work()
                }
            }
    }

    /// Starts or stops the answers. `hookWatching` says that hook events
    /// arrive now; it counts only with a connected answer hook. The watch
    /// lock is held only then: with no hook, no helper reads it, and with no
    /// reader of the events each helper would write for nothing. A change
    /// ends the open requests: they stand on the signals of before.
    func setAnswers(enabled: Bool, hookConnected: Bool, hookWatching: Bool) {
        let wanted = enabled && (hookConnected ? hookWatching : allowsTwoSignals)
        guard wanted != isEnabled || (wanted && hookConnected != isHookConnected) else { return }
        lock?.release()
        lock = nil
        closeAll()
        isHookConnected = hookConnected
        isEnabled = wanted
        guard wanted else { return }
        if hookConnected {
            lock = AgentAnswerWatchLock(channel: channel)
            // No lock, no hook events, so nothing could match.
            isEnabled = lock != nil
        }
        evaluateAll()
    }

    /// App quit.
    func stop() { setAnswers(enabled: false, hookConnected: false, hookWatching: false) }

    /// Folds drained events, then looks at every terminal again. Runs after
    /// each drain and each 30 s tick of the activity store.
    func handle(_ events: [AgentHookEvent]) {
        for event in events { book.record(event) }
        evaluateAll()
    }

    /// A terminal accepted a status report, or dropped its status.
    func statusChanged(controllerID: UUID) {
        let terminal = terminals().first { $0.candidate.id == controllerID }
        if let snapshot = terminal?.status {
            book.noteStatus(snapshot.status, of: controllerID, at: snapshot.receivedAt)
        } else {
            // The process ended or restarted: the next `agy` starts afresh.
            book.forget(controllerID: controllerID)
        }
        guard isEnabled else { return }
        // A question that ended closes at once; a new one waits for its rows.
        if let entry = book.entry(for: controllerID),
            terminal?.status?.sequence != entry.sequence
        {
            close(controllerID)
        }
        guard terminal?.status?.status.isPermission == true else { return }
        schedule(Self.firstLookDelay) { [weak self] in
            self?.evaluate(controllerID: controllerID)
        }
    }

    /// Writes chosen answers and drops requests that are gone. Runs after
    /// each change of the request store.
    func reconcile() {
        let live = Dictionary(
            terminals().map { ($0.candidate.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (controllerID, entry) in book.entries {
            guard let key = entry.key else { continue }
            guard requests.requests(for: controllerID).contains(where: { $0.key == key }) else {
                // Cleared by its terminal's exit or route change.
                book.set(nil, for: controllerID)
                continue
            }
            guard let terminal = live[controllerID] else {
                close(controllerID)
                continue
            }
            if let decision = requests.decision(for: controllerID, key: key) {
                answer(decision, entry: entry, terminal: terminal)
            }
        }
        observeRequestsIfNeeded()
    }

    // MARK: Opening and closing

    private func evaluateAll() {
        guard isEnabled else { return }
        let all = terminals()
        let ids = Set(all.map(\.candidate.id))
        for controllerID in book.entries.keys where !ids.contains(controllerID) {
            close(controllerID)
        }
        for terminal in all { evaluate(terminal) }
        reconcile()
    }

    private func evaluate(controllerID: UUID) {
        guard let terminal = terminals().first(where: { $0.candidate.id == controllerID }) else {
            close(controllerID)
            return
        }
        evaluate(terminal)
        reconcile()
    }

    /// Opens, upgrades, keeps or closes the request of one terminal.
    private func evaluate(_ terminal: Terminal) {
        let controllerID = terminal.candidate.id
        guard isEnabled, terminal.runsAntigravity, let snapshot = terminal.status,
            snapshot.status.isPermission
        else {
            close(controllerID)
            return
        }
        var looks = 0
        if let entry = book.entry(for: controllerID) {
            guard entry.sequence == snapshot.sequence else {
                close(controllerID)
                evaluate(terminal)
                return
            }
            switch entry.phase {
            case .answerable, .sent, .failed: return
            case .notice(let attempts): looks = attempts
            }
        }
        if let (match, event) = match(terminal, snapshot: snapshot),
            let request = Self.request(for: match, event: event, askedAt: snapshot.receivedAt),
            !request.terminalOnly
        {
            close(controllerID)
            guard requests.requests(for: controllerID).isEmpty else { return }
            if open(request, controllerID: controllerID) {
                book.set(
                    .init(
                        key: request.key, sequence: snapshot.sequence,
                        phase: .answerable(match, eventID: event?.id)),
                    for: controllerID)
            }
            return
        }
        looks += 1
        if book.entry(for: controllerID) == nil {
            // A notice only for a terminal that shows nothing else.
            guard requests.requests(for: controllerID).isEmpty else { return }
            let notice = Self.notice(for: snapshot.status)
            guard open(notice, controllerID: controllerID) else { return }
            book.set(
                .init(
                    key: notice.key, sequence: snapshot.sequence, phase: .notice(attempts: looks)),
                for: controllerID)
        } else {
            var entry = book.entry(for: controllerID)
            entry?.phase = .notice(attempts: looks)
            book.set(entry, for: controllerID)
        }
        guard looks < Self.maximumLooks else { return }
        let sequence = snapshot.sequence
        schedule(Self.retryDelay) { [weak self] in
            guard let self, self.book.entry(for: controllerID)?.sequence == sequence else {
                return
            }
            self.evaluate(controllerID: controllerID)
        }
    }

    private func open(_ request: CanvasAgentRequest, controllerID: UUID) -> Bool {
        switch requests.open(request, controllerID: controllerID) {
        case .opened, .alreadyOpen: true
        case .conflict, .full: false
        }
    }

    private func close(_ controllerID: UUID) {
        guard let entry = book.entry(for: controllerID) else { return }
        book.set(nil, for: controllerID)
        if let key = entry.key { requests.close(controllerID: controllerID, key: key) }
    }

    private func closeAll() {
        for (controllerID, entry) in book.removeAll() {
            if let key = entry.key { requests.close(controllerID: controllerID, key: key) }
        }
    }

    // MARK: Answering

    /// The match of the signals now, with a fresh read of the screen; the
    /// event is `nil` only when the answer hook is not connected.
    private func match(_ terminal: Terminal, snapshot: AntigravityStatusSnapshot)
        -> (match: AntigravityPermissionMatch, event: AgentHookEvent?)?
    {
        guard let dialog = terminal.readScreen().flatMap(AntigravityPermissionDialog.read) else {
            return nil
        }
        guard isHookConnected else {
            guard allowsTwoSignals, terminal.isAntigravityInFront() else { return nil }
            return AntigravityPermissionMatch.match(status: snapshot.status, dialog: dialog)
                .map { ($0, nil) }
        }
        for event in book.events(for: terminal.candidate) {
            if let match = AntigravityPermissionMatch.match(
                status: snapshot.status, event: event, dialog: dialog)
            {
                return (match, event)
            }
        }
        return nil
    }

    /// Checks the signals again and types one digit, in this one
    /// main-actor turn. Any failed check types nothing and shows the
    /// "Could not answer" notice.
    private func answer(
        _ decision: CanvasAgentRequestDecision, entry: AntigravityRequestBook.Entry,
        terminal: Terminal
    ) {
        let controllerID = terminal.candidate.id
        close(controllerID)
        guard case .answerable(let match, let eventID) = entry.phase,
            let row = Self.row(for: decision, in: match),
            verify(terminal, sequence: entry.sequence, eventID: eventID, match: match, row: row),
            terminal.sendDigit(row.number)
        else {
            fail(controllerID, sequence: entry.sequence)
            return
        }
        book.set(.init(key: nil, sequence: entry.sequence, phase: .sent), for: controllerID)
        let sequence = entry.sequence
        schedule(Self.watchdogDelay) { [weak self] in
            self?.watchdogFired(controllerID: controllerID, sequence: sequence)
        }
    }

    /// The question is still the same 2 s after the key: say so once.
    private func watchdogFired(controllerID: UUID, sequence: Int) {
        guard let entry = book.entry(for: controllerID), entry.phase == .sent,
            entry.sequence == sequence
        else { return }
        let terminal = terminals().first { $0.candidate.id == controllerID }
        guard terminal?.status?.sequence == sequence else {
            book.set(nil, for: controllerID)
            return
        }
        book.set(nil, for: controllerID)
        fail(controllerID, sequence: sequence)
    }

    private func fail(_ controllerID: UUID, sequence: Int) {
        let notice = Self.notice(text: Self.failedText)
        guard requests.requests(for: controllerID).isEmpty,
            open(notice, controllerID: controllerID)
        else { return }
        book.set(.init(key: notice.key, sequence: sequence, phase: .failed), for: controllerID)
        observeRequestsIfNeeded()
    }

    /// Everything that must still hold when the person answers.
    private func verify(
        _ terminal: Terminal, sequence: Int, eventID: UUID?,
        match: AntigravityPermissionMatch, row: AntigravityPermissionDialog.Row
    ) -> Bool {
        guard isEnabled, terminal.runsAntigravity, let snapshot = terminal.status,
            snapshot.sequence == sequence,
            let (fresh, event) = self.match(terminal, snapshot: snapshot),
            (event == nil) == (eventID == nil), fresh.command == match.command,
            // A command from the screen: exactly the rows of the card.
            fresh.screenRows == match.screenRows
        else { return false }
        if let event {
            // The `agy` that asked still runs: a dead `agy` never gets a
            // digit typed at the shell prompt.
            guard let eventID,
                book.events(for: terminal.candidate).contains(where: { $0.id == eventID }),
                let agentProcessID = event.agentProcessID, isProcessAlive(agentProcessID)
            else { return false }
        }
        let freshRow =
            [fresh.allow, fresh.deny, fresh.conversation].compactMap { $0 }
            .first { $0.number == row.number }
        return freshRow == row
    }

    /// The dialog row for `decision`, or `nil`. A session grant only while
    /// the policy allows it (off today); a lasting rule never.
    static func row(
        for decision: CanvasAgentRequestDecision, in match: AntigravityPermissionMatch,
        policy: CanvasAgentRequest.PersistPolicy = .current
    ) -> AntigravityPermissionDialog.Row? {
        switch decision {
        case .accept: match.allow
        case .decline: match.deny
        case .acceptAndRemember(.session) where policy.allows(.session): match.conversation
        case .acceptAndRemember, .acceptForSession, .cancel, .answers: nil
        }
    }

    // MARK: Requests

    /// Allow and Deny for the command of the match. The folder is known only
    /// from the hook. The conversation row is a
    /// remember choice that `PersistPolicy.current` keeps hidden; the
    /// persist row is never a choice.
    static func request(
        for match: AntigravityPermissionMatch, event: AgentHookEvent?, askedAt: Date
    ) -> CanvasAgentRequest? {
        let remember =
            match.conversation.map {
                [CanvasAgentRequest.PersistChoice(kind: .session, line: $0.text)]
            } ?? []
        var request = CanvasAgentRequest(
            kind: .command, command: match.command,
            cwd: event.flatMap { $0.cwd.isEmpty ? nil : $0.cwd },
            reason: match.reason.map { reasonLabel + "\n" + $0 },
            persistChoices: remember, offersSessionAllow: false, offersCancel: false,
            receivedAt: event?.time ?? askedAt)
        request.isCommandFromScreen = match.isFromScreen
        let decisions = request.options.map(\.decision)
        guard decisions.contains(.accept), decisions.contains(.decline) else { return nil }
        return request
    }

    /// Why there are no buttons, then the words of the agent. The sentence is
    /// first, because a long text shows only its first rows.
    static func notice(for status: AntigravityTerminalStatus) -> CanvasAgentRequest {
        notice(
            text: AntigravityTerminalOnly(status: status).sentence + "\n"
                + (status.message ?? noticeFallbackText))
    }

    static func notice(text: String) -> CanvasAgentRequest {
        CanvasAgentRequest(
            kind: .notice, reason: noticeReason, text: text, offersSessionAllow: false,
            offersCancel: false)
    }

    // MARK: Observation

    /// Reconciles again when the store changes (the person chose an answer,
    /// or a terminal cleared its requests). Only while requests are open.
    private func observeRequestsIfNeeded() {
        guard book.entries.values.contains(where: { $0.key != nil }), !isObserving else { return }
        isObserving = true
        withObservationTracking {
            _ = requests.pending
            _ = requests.chosen
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isObserving = false
                self.reconcile()
            }
        }
    }
}
