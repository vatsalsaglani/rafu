import Foundation
import Observation
import RafuCore

/// What the Grok Build coordinator remembers: the newest answer-mode hook
/// event of each `grok` session, and the request it opened for each terminal.
/// A value type with no I/O, so tests drive it directly. A copy of
/// `AntigravityRequestBook` for Grok Build, with one change: a question ends
/// only when a status that asks is followed by one that does not, because
/// `grok` sends a `working` report about once a second.
nonisolated struct GrokRequestBook: Equatable, Sendable {
    /// What a terminal's open entry is.
    enum Phase: Equatable, Sendable {
        /// A read-only "Open terminal" row: some signal is missing.
        /// `attempts` counts the looks at the screen for this question.
        case notice(attempts: Int)
        /// Answer rows that may become one key press.
        case answerable(GrokPermissionMatch, eventID: UUID)
        /// The person chose an answer; the key waits until no key went to the
        /// terminal for `GrokRequestCoordinator.keyQuietInterval`. The row
        /// stays and says "Sending answer…".
        case waiting(GrokPermissionMatch, eventID: UUID)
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
    /// turn end (`StopCancelled` reads as `Interrupt`), or a new session.
    static let boundaryEvents: Set<String> = [
        "UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionStart", "SessionEnd",
    ]

    /// The newest answer-mode `PreToolUse` of each session, by session id.
    private(set) var newestEvents: [String: AgentHookEvent] = [:]
    private(set) var entries: [UUID: Entry] = [:]
    /// When each terminal last left a question.
    private(set) var questionEndedAt: [UUID: Date] = [:]
    /// Whether the last status of each terminal asked (`blocked`).
    private(set) var lastAsked: [UUID: Bool] = [:]

    /// Records one drained event. Only Grok Build events count.
    mutating func record(_ event: AgentHookEvent) {
        guard event.provider == .grok else { return }
        let current = newestEvents[event.sessionID]
        if let current, event.time < current.time { return }
        if event.hookEventName == AgentHookGrokInput.answerEventName,
            event.requestSummary != nil
        {
            newestEvents[event.sessionID] = event
            if newestEvents.count > Self.sessionLimit,
                let oldest = newestEvents.min(by: { $0.value.time < $1.value.time })?.key
            {
                newestEvents.removeValue(forKey: oldest)
            }
        } else if Self.boundaryEvents.contains(event.hookEventName) {
            newestEvents.removeValue(forKey: event.sessionID)
        }
    }

    /// Notes one status report of a terminal. A report that does not ask
    /// ends the question when the report before it asked, or when none was
    /// seen yet. The hook runs before `grok` asks, so a `PreToolUse` from
    /// before that moment belongs to an earlier question.
    mutating func noteStatus(controllerID: UUID, asks: Bool, at date: Date) {
        if !asks, lastAsked[controllerID] != false {
            questionEndedAt[controllerID] = date
        }
        lastAsked[controllerID] = asks
    }

    mutating func forget(controllerID: UUID) {
        questionEndedAt.removeValue(forKey: controllerID)
        lastAsked.removeValue(forKey: controllerID)
    }

    /// The newest answer-mode event of a session whose helper ran below the
    /// terminal's process, written after the terminal's last question ended.
    /// The process chain only: never the folder rule.
    func newestEvent(for terminal: AgentTerminalCandidate) -> AgentHookEvent? {
        guard let processID = terminal.processID, processID > 1 else { return nil }
        let after = questionEndedAt[terminal.id] ?? .distantPast
        return newestEvents.values
            .filter { $0.ancestorProcessIDs.contains(processID) && $0.time > after }
            .max { $0.time == $1.time ? $0.id.uuidString < $1.id.uuidString : $0.time < $1.time }
    }

    func isNewest(_ eventID: UUID, sessionID: String) -> Bool {
        newestEvents[sessionID]?.id == eventID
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

/// Answers Grok Build (`grok`) permission questions and single-choice
/// questions from the Up next row and the agent peek by one checked key
/// press. A Grok hook cannot approve a call, so the answer is a key, as for
/// Antigravity (the decision record about answering agent requests from Up
/// next, amendment for Grok Build).
///
/// Three signals must agree before a row offers answers, and again, in one
/// main-actor turn with no suspension, before a digit is typed:
///
/// 1. the terminal's status (OSC 7501) is `blocked` with `kind=permission`
///    or `kind=question` and an exact message, while `grok` is the
///    terminal's agent;
/// 2. the newest answer-mode `PreToolUse` event of the session that the
///    process chain puts in that terminal, written after the terminal's last
///    question ended;
/// 3. a fresh read of the full viewport (`GrokPermissionMatch`).
///
/// Covered: a shell command ("Run", "Deny and stop"), a whole-file write
/// ("Allow", "Deny and stop") and one single-choice question (its labels).
/// "No, reject" ends Grok's turn, so the only refusal is "Deny and stop".
/// Every other prompt is a read-only notice with "Open terminal".
///
/// The digit of an option differs in each dialog, so it is read from the
/// fresh screen at the moment of the answer, from the row of the expected
/// class. Return is never pressed: the selected row is not always "allow
/// once". Grok drops a digit that comes less than about one second after
/// other input, so no key may have gone to the terminal (from the person or
/// from Rafu) in the last `keyQuietInterval`; if only that check fails, the
/// key waits for the rest of the interval and every check runs again, once.
/// After the key the request closes; when the status is still the same 2 s
/// later, the row says "Could not answer. Open the terminal." There is no
/// second key. Request and screen text never reach a log.
@MainActor
final class GrokRequestCoordinator {
    /// One live terminal, reduced to what the coordinator needs.
    struct Terminal {
        let candidate: AgentTerminalCandidate
        /// A live process, and `grok` is the terminal's agent.
        let runsGrok: Bool
        let status: AntigravityStatusSnapshot?
        /// When the person or Rafu last sent input to the terminal.
        let lastInput: Date?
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
    /// The first look at the screen waits for the dialog to be drawn.
    static let firstLookDelay: Duration = .milliseconds(60)
    static let retryDelay: Duration = .milliseconds(250)
    /// Looks at the screen for one question before the row stays a notice.
    static let maximumLooks = 8
    /// Seconds with no input to the terminal before a digit is typed.
    static let keyQuietInterval: TimeInterval = 1.1

    static let noticeReason = "Permission request"
    static let questionNoticeReason = "Question"
    static let noticeFallbackText = "Grok Build asks for permission."
    static let failedText = "Could not answer. Open the terminal."
    /// The reason line of a file write, as for Claude Code.
    static let fileChangeReasonPrefix = "Change file: "

    /// The outcome of the checks before a key.
    enum KeyCheck: Equatable {
        case ready(digit: Int)
        /// Only the quiet time is missing; wait this long.
        case wait(Duration)
        case refused
    }

    private let channel: AgentAnswerChannel
    private let requests: AgentRequestStore
    private let terminals: Terminals
    private let schedule: Schedule
    private let isProcessAlive: (Int32) -> Bool
    private let now: @MainActor () -> Date
    private var lock: AgentAnswerWatchLock?
    private(set) var book = GrokRequestBook()
    private var isObserving = false

    /// `channel` is the Grok Build watch-lock folder
    /// (`AgentTrackingPaths.grokAnswers`): no answer file is written.
    init(
        channel: AgentAnswerChannel,
        requests: AgentRequestStore,
        terminals: @escaping Terminals,
        isProcessAlive: @escaping (Int32) -> Bool = AgentActivityStore.processExists,
        now: @escaping @MainActor () -> Date = { Date() },
        schedule: Schedule? = nil
    ) {
        self.channel = channel
        self.requests = requests
        self.terminals = terminals
        self.isProcessAlive = isProcessAlive
        self.now = now
        self.schedule =
            schedule ?? { delay, work in
                Task { @MainActor in
                    try? await Task.sleep(for: delay)
                    work()
                }
            }
    }

    /// True while Rafu holds the Grok Build watch lock.
    var isWatching: Bool { lock != nil }

    /// Takes or releases the watch lock. Releasing it ends every request.
    func setWatching(_ watching: Bool) {
        if watching {
            guard lock == nil else { return }
            lock = AgentAnswerWatchLock(channel: channel)
            if lock != nil { evaluateAll() }
        } else {
            guard let held = lock else { return }
            held.release()
            lock = nil
            closeAll()
        }
    }

    /// App quit.
    func stop() { setWatching(false) }

    /// Folds drained events, then looks at every terminal again.
    func handle(_ events: [AgentHookEvent]) {
        for event in events { book.record(event) }
        evaluateAll()
    }

    /// A status that asks for the person (not the sign-in check).
    static func asks(_ status: AntigravityTerminalStatus) -> Bool {
        status.app == .grok && status.needsPerson
    }

    /// A terminal accepted a status report, or dropped its status.
    func statusChanged(controllerID: UUID) {
        let terminal = terminals().first { $0.candidate.id == controllerID }
        if let snapshot = terminal?.status {
            book.noteStatus(
                controllerID: controllerID, asks: snapshot.status.state == .blocked,
                at: snapshot.receivedAt)
        } else {
            // The process ended or restarted: the next `grok` starts afresh.
            book.forget(controllerID: controllerID)
        }
        guard isWatching else { return }
        // A question that ended closes at once; a new one waits for its rows.
        if let entry = book.entry(for: controllerID),
            terminal?.status?.sequence != entry.sequence
        {
            close(controllerID)
        }
        guard let status = terminal?.status?.status, Self.asks(status) else { return }
        schedule(Self.firstLookDelay) { [weak self] in
            self?.evaluate(controllerID: controllerID)
        }
    }

    /// Answers chosen requests and drops requests that are gone. Runs after
    /// each change of the request store.
    func reconcile() {
        let live = Dictionary(
            terminals().map { ($0.candidate.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (controllerID, entry) in book.entries {
            guard let key = entry.key else { continue }
            guard requests.requests(for: controllerID).contains(where: { $0.key == key }) else {
                book.set(nil, for: controllerID)
                continue
            }
            guard let terminal = live[controllerID] else {
                close(controllerID)
                continue
            }
            if case .answerable = entry.phase,
                let decision = requests.decision(for: controllerID, key: key)
            {
                answer(decision, entry: entry, terminal: terminal, mayWait: true)
            }
        }
        observeRequestsIfNeeded()
    }

    // MARK: Opening and closing

    private func evaluateAll() {
        guard isWatching else { return }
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
        guard isWatching, terminal.runsGrok, let snapshot = terminal.status,
            Self.asks(snapshot.status)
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
            case .answerable, .waiting, .sent, .failed: return
            case .notice(let attempts): looks = attempts
            }
        }
        if let event = book.newestEvent(for: terminal.candidate),
            let match = GrokPermissionMatch.match(
                status: snapshot.status, event: event, screen: terminal.readScreen()),
            let request = Self.request(for: match, event: event),
            !request.terminalOnly
        {
            close(controllerID)
            guard requests.requests(for: controllerID).isEmpty else { return }
            if open(request, controllerID: controllerID) {
                book.set(
                    .init(
                        key: request.key, sequence: snapshot.sequence,
                        phase: .answerable(match, eventID: event.id)),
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

    /// Checks the three signals again and types one digit, in this one
    /// main-actor turn. When only the quiet time is missing and `mayWait`,
    /// the row stays ("Sending answer…") and every check runs again once
    /// after the wait. Any other failed check types nothing and shows the
    /// "Could not answer" notice.
    private func answer(
        _ decision: CanvasAgentRequestDecision, entry: GrokRequestBook.Entry,
        terminal: Terminal, mayWait: Bool
    ) {
        let controllerID = terminal.candidate.id
        let match: GrokPermissionMatch
        let eventID: UUID
        switch entry.phase {
        case .answerable(let value, let id), .waiting(let value, let id):
            match = value
            eventID = id
        case .notice, .sent, .failed:
            return
        }
        let check = keyCheck(
            terminal, sequence: entry.sequence, eventID: eventID, match: match,
            decision: decision)
        if case .wait(let delay) = check, mayWait {
            var waiting = entry
            waiting.phase = .waiting(match, eventID: eventID)
            book.set(waiting, for: controllerID)
            let key = entry.key
            let sequence = entry.sequence
            schedule(delay) { [weak self] in
                self?.waitEnded(controllerID: controllerID, key: key, sequence: sequence)
            }
            return
        }
        close(controllerID)
        guard case .ready(let digit) = check, terminal.sendDigit(digit) else {
            fail(controllerID, sequence: entry.sequence)
            return
        }
        book.set(.init(key: nil, sequence: entry.sequence, phase: .sent), for: controllerID)
        let sequence = entry.sequence
        schedule(Self.watchdogDelay) { [weak self] in
            self?.watchdogFired(controllerID: controllerID, sequence: sequence)
        }
    }

    /// The quiet time passed: every check runs again, and there is no second
    /// wait.
    private func waitEnded(controllerID: UUID, key: UUID?, sequence: Int) {
        guard let entry = book.entry(for: controllerID), entry.key == key,
            entry.sequence == sequence, case .waiting = entry.phase
        else { return }
        guard let key, let terminal = terminals().first(where: { $0.candidate.id == controllerID }),
            let decision = requests.decision(for: controllerID, key: key)
        else {
            close(controllerID)
            fail(controllerID, sequence: sequence)
            return
        }
        answer(decision, entry: entry, terminal: terminal, mayWait: false)
    }

    /// The status is still the same 2 s after the key: say so once.
    private func watchdogFired(controllerID: UUID, sequence: Int) {
        guard let entry = book.entry(for: controllerID), entry.phase == .sent,
            entry.sequence == sequence
        else { return }
        let terminal = terminals().first { $0.candidate.id == controllerID }
        book.set(nil, for: controllerID)
        guard terminal?.status?.sequence == sequence else { return }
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

    /// Everything that must still hold when the person answers, and the
    /// digit read from the fresh screen now.
    func keyCheck(
        _ terminal: Terminal, sequence: Int, eventID: UUID, match: GrokPermissionMatch,
        decision: CanvasAgentRequestDecision
    ) -> KeyCheck {
        guard isWatching, terminal.runsGrok, let snapshot = terminal.status,
            snapshot.sequence == sequence,
            let event = book.newestEvent(for: terminal.candidate),
            event.id == eventID, book.isNewest(eventID, sessionID: event.sessionID),
            // The `grok` that asked still runs: a dead `grok` never gets a
            // digit typed at the shell prompt.
            let agentProcessID = event.agentProcessID, isProcessAlive(agentProcessID),
            let fresh = GrokPermissionMatch.match(
                status: snapshot.status, event: event, screen: terminal.readScreen()),
            fresh.subject == match.subject,
            let digit = fresh.digit(for: decision)
        else { return .refused }
        if let last = terminal.lastInput {
            let quiet = now().timeIntervalSince(last)
            if quiet < Self.keyQuietInterval {
                return .wait(.seconds(Self.keyQuietInterval - quiet))
            }
        }
        return .ready(digit: digit)
    }

    // MARK: Requests

    /// The row for a match. A command: "Run" and "Deny and stop". A file
    /// write: "Allow" and "Deny and stop". A question: its labels. No
    /// session grant, no remember choice, no "Deny" that keeps the turn.
    static func request(for match: GrokPermissionMatch, event: AgentHookEvent)
        -> CanvasAgentRequest?
    {
        guard let summary = event.requestSummary else { return nil }
        let cwd = event.cwd.isEmpty ? nil : event.cwd
        let request: CanvasAgentRequest
        switch match.subject {
        case .command(let command, let description):
            request = CanvasAgentRequest(
                kind: .command, command: command, cwd: cwd, reason: description,
                stopsTurnOnCancel: true, offersSessionAllow: false, offersDecline: false,
                receivedAt: event.time)
        case .fileWrite(let path):
            request = CanvasAgentRequest(
                kind: .fileChange, cwd: cwd, reason: fileChangeReasonPrefix + path,
                fileChanges: summary.fileChanges, stopsTurnOnCancel: true,
                offersSessionAllow: false, offersDecline: false, receivedAt: event.time)
        case .question:
            return CanvasAgentRequest(
                kind: .userInput, cwd: cwd, questions: summary.questions,
                offersSessionAllow: false, offersDecline: false, receivedAt: event.time)
        }
        let decisions = request.options.map(\.decision)
        guard decisions == [.accept, .cancel] else { return nil }
        return request
    }

    /// The notice for a status with no match: its message, or a fixed text.
    static func notice(for status: AntigravityTerminalStatus) -> CanvasAgentRequest {
        CanvasAgentRequest(
            kind: .notice,
            reason: status.kind == .question ? questionNoticeReason : noticeReason,
            text: status.message ?? noticeFallbackText, offersSessionAllow: false,
            offersCancel: false)
    }

    static func notice(text: String) -> CanvasAgentRequest {
        CanvasAgentRequest(
            kind: .notice, reason: noticeReason, text: text, offersSessionAllow: false,
            offersCancel: false)
    }

    // MARK: Observation

    /// Reconciles again when the store changes. Only while requests are open.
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
