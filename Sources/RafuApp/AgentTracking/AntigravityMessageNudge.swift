import Foundation
import OSLog
import Observation
import RafuCore

/// Tells an idle Antigravity (`agy`) or Grok Build (`grok`) agent that
/// Ensemble messages wait, by one fixed typed line, and offers the "Deliver"
/// action on the node badge, the node's context menu and the Up next row.
/// The type keeps its first name.
///
/// Neither agent has a channel push. A busy agent learns at the end of its
/// turn that messages wait (the `Stop` hook: `AntigravityMessageNote`,
/// `GrokMessageNote`). An idle one gets nothing from a hook, so:
///
/// - **Automatic line** (opt-in for each Ensemble, default off: "Tell an idle
///   agent when a message waits"). Rafu types the agent's fixed line
///   (`AntigravityMessageNote.typedLine`, `GrokMessageNote.typedLine`) and
///   Return only when all hold, in one main-actor turn with no suspension,
///   at the moment of the write:
///   1. the Ensemble switch is on and Agent control is not Off;
///   2. messages wait on a live link (`CanvasLiveBridge.antigravityWaiting`);
///   3. the OSC 7501 status of that agent is `idle` or `done` and has been
///      so for 5 s;
///   4. the agent runs in the terminal (a live process, and it is the
///      terminal's agent);
///   5. the screen shows the idle prompt with an empty input row
///      (`AntigravityPromptScreen`, `GrokPromptScreen`);
///   6. the person pressed no key in that terminal in the last 5 s;
///   7. no line was typed for this batch (a batch starts when messages
///      begin to wait and ends when none waits);
///   8. fewer than 6 lines were typed into this terminal in the last 10
///      minutes.
///
///   Both agents get the automatic line (`automaticLineAgents`). Grok Build
///   got it on 2026-12-07, after its idle screen rule was checked on captures
///   of plan mode, scrollback focus, the panes, the dashboard, folder trust
///   and widths from 40 to 100 columns.
/// - **Deliver** (always offered, also with the switch off): the person's
///   click runs checks 2 to 5 (with no 5 s wait) and types the same line.
///   When a check fails, the action stays and gives the reason, with "Open
///   terminal" beside it.
///
/// Three additions make delivery reliable without loosening a check:
///
/// - **Scrollback focus (Grok Build only).** `grok` 2.0.21 shows an idle
///   session recap that leaves the keyboard focus in the scrollback
///   (`GrokPromptScreen.Verdict.scrollbackFocus`). In place of check 5
///   failing, Rafu then sends one Space (it moves the focus to the prompt),
///   at most once for each batch, and reads the screen again after
///   `spaceRecheck` seconds with all checks. Only the normal idle prompt
///   gets the line. `agy` never gets a Space.
/// - **Second look.** When the automatic line is allowed (checks 1, 7 and 8)
///   but a check fails, the notice opens and Rafu looks again after 5, 15
///   and 40 s (`retryDelays`), each time with all checks. Neither agent
///   sends a status after `done`, so no later event would come.
/// - **Confirmation.** `confirmWait` seconds after a typed line, a newer
///   status of the agent confirms that a turn started. With none, Rafu
///   permits one more line for this batch, still only on an empty idle
///   prompt and inside the rate limit; after that it shows the notice.
///
/// - **Protocol route (Grok Build only).** For a verified `grok` version,
///   Rafu first queues the same fixed line as one user turn through the
///   window's own daemon socket (`GrokProtocolRoute`, the decision record
///   about the Grok Build reminder through its private local interface,
///   ADR 0063): no screen read, no key. Checks 1 to 4, 6, 7 and 8 still come
///   first. The daemon must report the session idle; when it does not, Rafu
///   types nothing and looks again later. When the route is not available
///   (no byte of the request left Rafu), Rafu uses the typed line with all
///   its checks. When the result is uncertain (bytes left, no clean answer),
///   Rafu never types the line for that batch. A batch sent this way gets no
///   second line from the confirmation; with no newer status the notice
///   opens.
///
/// Up next shows a read-only notice row with "Deliver" when messages wait,
/// the agent has been idle for 5 s and Rafu did not type the line. The row
/// closes when the messages are read, or the agent works or asks a question.
/// Neither the line nor any surface holds message text.
@Observable
@MainActor
final class AntigravityMessageNudge {
    static let shared = AntigravityMessageNudge()

    /// Tests set this for one task tree instead of the shared instance.
    @TaskLocal static var override: AntigravityMessageNudge?

    /// The instance that a view reads.
    static var current: AntigravityMessageNudge { override ?? shared }

    /// The agents that receive Ensemble messages by a typed line.
    static let agents: Set<ConductorCLIID> = [.antigravity, .grokBuild]

    /// The agents that may get the automatic line.
    static let automaticLineAgents: Set<ConductorCLIID> = [.antigravity, .grokBuild]

    /// One live terminal, reduced to what the nudge needs.
    struct Terminal {
        /// `.antigravity` or `.grokBuild` while that agent runs in the
        /// terminal (a live process, and it is the terminal's agent); `nil`
        /// otherwise.
        let agent: ConductorCLIID?
        let status: AntigravityStatusSnapshot?
        /// When the person last pressed a key in the terminal.
        let lastUserKey: Date?
        /// The full viewport, or `nil` when no view is mounted.
        let readScreen: @MainActor () -> [String]?
        /// Types one line and Return; `false` when the terminal refused.
        let typeLine: @MainActor (String) -> Bool
        /// Sends one Space to move Grok Build's focus from the scrollback to
        /// the prompt; `false` when the terminal refused.
        let pressSpace: @MainActor () -> Bool
        /// Queues the line through Grok Build's daemon (`GrokProtocolRoute`);
        /// `nil` for `agy`, for a terminal with no Grok Build, and in tests
        /// that do not model it.
        var sendByProtocol: (@MainActor (String) async -> GrokProtocolOutcome)? = nil
        /// `agy` only: a message waiter (`rafu-wait-messages`) is registered
        /// or ended less than 20 s ago, and the hook session is not working.
        /// Then a leftover OSC `working` reads as idle since this time, the
        /// newest hook event. `nil` otherwise.
        var waiterIdleSince: Date? = nil
    }

    /// What one checked attempt did.
    enum Outcome: Equatable {
        /// The line was typed.
        case typed
        /// One Space was sent to Grok Build's scrollback focus screen; the
        /// screen is read again after `spaceRecheck`.
        case spaceSent
        /// A check failed; nothing was sent.
        case refused(DeliverProblem)
    }

    /// Why the last Deliver of a terminal typed nothing, or is not sure.
    enum DeliverProblem: Equatable {
        case noMessage
        /// The agent works, asks something, or is gone.
        case notIdle
        case noScreen
        /// The screen does not show the empty prompt.
        case screen
        case terminalRefused
        /// The line left Rafu, and no clean answer came.
        case uncertain

        /// Short words for the user.
        func text(agentName: String) -> String {
            switch self {
            case .noMessage: "No message waits any more."
            case .notIdle: "\(agentName) works or shows a question, so Rafu typed nothing."
            case .noScreen: "Rafu cannot read the terminal screen now, so it typed nothing."
            case .screen:
                "Rafu did not recognise the empty prompt of \(agentName), so it typed nothing."
            case .terminalRefused: "The terminal did not take the line."
            case .uncertain:
                "Rafu cannot tell whether \(agentName) got the note. Look at the terminal."
            }
        }
    }

    /// The Ensemble switch and the Agent control of the terminal's board.
    struct EnsembleSetting: Equatable {
        let tellsIdleAgent: Bool
        let mode: CanvasAgentControlMode
    }

    typealias Lookup = @MainActor (UUID) -> Terminal?
    typealias Waiting = @MainActor (UUID) -> Int
    /// True while an `agy` message waiter is registered, or woke with
    /// messages less than `confirmWait` seconds ago.
    typealias WaiterHolds = @MainActor (UUID) -> Bool
    typealias Setting = @MainActor (UUID) -> EnsembleSetting?
    /// Runs `work` after `delay` seconds on the main actor; the task is
    /// cancelled on the next state change. A test seam.
    typealias Schedule =
        @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Task<Void, Never>

    /// Seconds of `idle` status before the automatic line or the Up next row.
    static let idleWait: TimeInterval = 5
    /// Seconds with no key of the person before the automatic line.
    static let keyWait: TimeInterval = 5
    /// At most this many lines for one terminal in `rateWindow` seconds.
    static let rateLimit = 6
    static let rateWindow: TimeInterval = 600
    /// Seconds after the Space before the screen is read again.
    static let spaceRecheck: TimeInterval = 0.5
    /// The delays of the second looks after a failed check, in order.
    static let retryDelays: [TimeInterval] = [5, 15, 40]
    /// Seconds after a typed line before Rafu checks that a turn started.
    static let confirmWait: TimeInterval = 10

    nonisolated static let noticeReason = "Ensemble messages"
    static let deliverTitle = "Deliver"
    static let openTerminalTitle = "Open terminal"

    /// "1 message waits", "3 messages wait".
    static func badgeText(count: Int) -> String {
        count == 1 ? "1 message waits" : "\(count) messages wait"
    }

    /// The accessibility label of the Deliver action, with the agent's name.
    static func deliverAccessibilityLabel(agentName: String) -> String {
        "Deliver Ensemble messages to \(agentName)"
    }

    /// The accessibility label of the Deliver action of a terminal: names the
    /// agent that runs there ("Antigravity" when none is known).
    func deliverAccessibilityLabel(for id: UUID) -> String {
        Self.deliverAccessibilityLabel(agentName: agentName(for: id))
    }

    /// The name of the agent that runs in a terminal, for labels.
    func agentName(for id: UUID) -> String {
        (lookup(id)?.agent ?? .antigravity).displayName
    }

    /// Why the last Deliver of a terminal failed, until the state changes.
    private(set) var deliverProblems: [UUID: DeliverProblem] = [:]

    @ObservationIgnored private let requests: AgentRequestStore
    @ObservationIgnored private let waiting: Waiting
    @ObservationIgnored private let waiterHolds: WaiterHolds
    @ObservationIgnored private let lookup: Lookup
    @ObservationIgnored private let setting: Setting
    @ObservationIgnored private let schedule: Schedule
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let entryName: String
    /// A line was typed for the current batch.
    @ObservationIgnored private var typedInBatch: Set<UUID> = []
    @ObservationIgnored private var typedTimes: [UUID: [Date]] = [:]
    @ObservationIgnored private var waits: [UUID: Task<Void, Never>] = [:]
    /// The open Up next notice of each terminal.
    @ObservationIgnored private var notices: [UUID: UUID] = [:]
    /// A Space was sent for the current batch (Grok Build only).
    @ObservationIgnored private var spaceSentInBatch: Set<UUID> = []
    /// The second looks scheduled since the last status or batch start.
    @ObservationIgnored private var retryCount: [UUID: Int] = [:]
    /// A Deliver waits for its screen read after the Space.
    @ObservationIgnored private var manualPending: Set<UUID> = []
    /// When the last line of the batch was typed, until a status confirms it.
    @ObservationIgnored private var typedAt: [UUID: Date] = [:]
    /// The confirmation timers; `evaluate` does not cancel them.
    @ObservationIgnored private var confirms: [UUID: Task<Void, Never>] = [:]
    /// A second line was permitted for the current batch.
    @ObservationIgnored private var retypedInBatch: Set<UUID> = []
    /// The pending protocol delivery of each terminal, with its token. At
    /// most one for each terminal; `evaluate` does not cancel it, the end of
    /// the batch does.
    @ObservationIgnored private var protocolRuns: [UUID: (token: UUID, task: Task<Void, Never>)] =
        [:]
    /// The current batch was sent (or perhaps sent) through the protocol:
    /// the confirmation never types a second line for it.
    @ObservationIgnored private var protocolBatch: Set<UUID> = []
    /// The protocol route was not available: the next look uses the typed
    /// line with its screen check.
    @ObservationIgnored private var protocolFallback: Set<UUID> = []
    /// The `grok` version of a terminal that direct delivery refused in this
    /// batch, because Rafu did not check that version. The notice says it.
    @ObservationIgnored private var uncheckedVersions: [UUID: String] = [:]
    /// The versions that this run of Rafu wrote in the log.
    @ObservationIgnored private var loggedVersions: Set<String> = []

    init(
        requests: AgentRequestStore = .shared,
        waiting: Waiting? = nil,
        waiterHolds: WaiterHolds? = nil,
        lookup: Lookup? = nil,
        setting: Setting? = nil,
        schedule: Schedule? = nil,
        now: @escaping @MainActor () -> Date = { Date() },
        entryName: String = AntigravityToolServerConfiguration.entryName(for: .current)
    ) {
        self.requests = requests
        self.waiting = waiting ?? { CanvasLiveBridge.shared.antigravityWaitingCount(for: $0) }
        self.waiterHolds =
            waiterHolds ?? {
                CanvasLiveBridge.shared.messageWaiterHolds(
                    controllerID: $0, within: Self.confirmWait)
            }
        self.lookup = lookup ?? Self.liveTerminal
        self.setting = setting ?? Self.liveSetting
        self.schedule =
            schedule ?? { delay, work in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    work()
                }
            }
        self.now = now
        self.entryName = entryName
    }

    /// The fixed line this app types for `agent`.
    func line(for agent: ConductorCLIID) -> String {
        agent == .grokBuild
            ? GrokMessageNote.typedLine(entryName: entryName)
            : AntigravityMessageNote.typedLine(entryName: entryName)
    }

    /// At app launch: connects the shared nudge to the shared bridge and
    /// gives the bridge its marker writer for this app's spool. Idempotent
    /// for the callback; call it once.
    func start(paths: AgentTrackingPaths = AgentActivityStore.shared.paths) {
        let bridge = CanvasLiveBridge.shared
        bridge.onAntigravityWaitingChanged = { [weak self] id in
            self?.waitingChanged(id)
        }
        bridge.installMessageNotes(.live(AntigravityMessageNote(spool: paths.spool)))
    }

    // MARK: Events

    /// The number of waiting messages of a terminal changed.
    func waitingChanged(_ id: UUID) {
        if waiting(id) == 0 { endBatch(id) }
        deliverProblems[id] = nil
        evaluate(id)
    }

    /// A terminal accepted an OSC 7501 status or dropped it.
    func statusChanged(_ id: UUID) {
        deliverProblems[id] = nil
        retryCount[id] = nil
        evaluate(id)
    }

    /// No message waits: the batch ends, and its state with it.
    private func endBatch(_ id: UUID) {
        typedInBatch.remove(id)
        spaceSentInBatch.remove(id)
        retryCount[id] = nil
        retypedInBatch.remove(id)
        typedAt[id] = nil
        manualPending.remove(id)
        confirms.removeValue(forKey: id)?.cancel()
        protocolRuns.removeValue(forKey: id)?.task.cancel()
        protocolBatch.remove(id)
        protocolFallback.remove(id)
        uncheckedVersions[id] = nil
    }

    /// The Ensemble switch or Agent control changed: look at each terminal
    /// with waiting messages again.
    func settingChanged(ids: [UUID]) {
        for id in ids { evaluate(id) }
    }

    /// Whether the last Deliver of a terminal typed nothing. Deliver stays, with
    /// the reason, and "Open terminal" comes beside it.
    func deliverFails(_ id: UUID) -> Bool { deliverProblems[id] != nil }

    /// Why the last Deliver of a terminal typed nothing. A Deliver to Grok Build
    /// can fail some seconds after the click, so a view must read this and not
    /// only the answer of `deliver(_:)`.
    func deliverProblemText(for id: UUID) -> String? {
        deliverProblems[id]?.text(agentName: agentName(for: id))
    }

    // MARK: Deciding

    /// The agent of `terminal` when it runs one of `agents` and its newest
    /// status comes from that agent and reads idle (check 3 without the
    /// wait, and check 4). `nil` otherwise.
    static func idleAgent(_ terminal: Terminal) -> ConductorCLIID? {
        guard let agent = terminal.agent, agents.contains(agent),
            let status = terminal.status?.status,
            WorkspaceTerminalController.agent(reporting: status.app) == agent
        else { return nil }
        switch status.state {
        // Both agents report `done` at a turn end and then nothing until the
        // next turn; the prompt is idle then. (`agy` 1.5.25, checked
        // 2026-12-07: `working`, `done`, and no `idle` after it, for a typed
        // prompt and for `agy -i`.) The screen rule is the second check.
        case .idle, .done: return agent
        // A waiter's background task keeps `agy`'s OSC at `working`; the
        // hook session decides (`waiterIdleSince`).
        case .working: return agent == .antigravity && terminal.waiterIdleSince != nil ? agent : nil
        case .blocked: return nil
        }
    }

    /// Check 5: the agent's own idle screen rule.
    static func showsIdlePrompt(_ screen: [String], agent: ConductorCLIID) -> Bool {
        screenVerdict(screen, agent: agent) == .idle
    }

    /// The agent's own screen rule. `agy` reads only `idle` or `other`.
    static func screenVerdict(_ screen: [String], agent: ConductorCLIID)
        -> GrokPromptScreen.Verdict
    {
        if agent == .grokBuild { return GrokPromptScreen.classify(screen) }
        return AntigravityPromptScreen.showsIdlePrompt(screen) ? .idle : .other
    }

    /// Looks at one terminal: closes everything when no message waits,
    /// waits for the idle and key spells, types the automatic line when
    /// allowed, else shows the Up next notice.
    func evaluate(_ id: UUID) {
        waits.removeValue(forKey: id)?.cancel()
        manualPending.remove(id)
        let count = waiting(id)
        guard count > 0 else {
            endBatch(id)
            deliverProblems[id] = nil
            closeNotice(id)
            return
        }
        // A protocol delivery is pending: its outcome decides.
        guard protocolRuns[id] == nil else { return }
        // An `agy` message waiter takes this batch: look again later.
        if waiterHolds(id), lookup(id)?.agent == .antigravity {
            waits[id] = schedule(Self.confirmWait) { [weak self] in self?.evaluate(id) }
            return
        }
        guard let terminal = lookup(id), let agent = Self.idleAgent(terminal),
            let snapshot = terminal.status
        else {
            // Working: the turn-end note tells it. A question or another
            // state: the person's own row, or the node badge.
            closeNotice(id)
            return
        }
        let current = now()
        let idleSince =
            snapshot.status.state == .working ? terminal.waiterIdleSince : nil
        let idleFor = current.timeIntervalSince(idleSince ?? snapshot.receivedAt)
        let keyFor = terminal.lastUserKey.map { current.timeIntervalSince($0) } ?? .infinity
        let remaining = max(Self.idleWait - idleFor, Self.keyWait - keyFor)
        if remaining > 0 {
            closeNotice(id)
            waits[id] = schedule(remaining) { [weak self] in self?.evaluate(id) }
            return
        }
        guard automaticLineAllowed(id, agent: agent) else {
            openNotice(id, count: count)
            return
        }
        if agent == .grokBuild, let send = terminal.sendByProtocol,
            protocolFallback.remove(id) == nil
        {
            startProtocolRun(id, send: send, manual: false)
            return
        }
        switch typeChecked(id, terminal: terminal) {
        case .typed:
            typedInBatch.insert(id)
            closeNotice(id)
            startConfirmation(id)
        case .spaceSent:
            waits[id] = schedule(Self.spaceRecheck) { [weak self] in self?.evaluate(id) }
        case .refused:
            openNotice(id, count: count)
            scheduleRetry(id)
        }
    }

    /// The next second look after a failed check, until `retryDelays` is
    /// used up.
    private func scheduleRetry(_ id: UUID) {
        let tries = retryCount[id, default: 0]
        guard tries < Self.retryDelays.count else { return }
        retryCount[id] = tries + 1
        waits[id] = schedule(Self.retryDelays[tries]) { [weak self] in self?.evaluate(id) }
    }

    /// Checks 1, 7 and 8 of the automatic line, and the agent may get it.
    private func automaticLineAllowed(_ id: UUID, agent: ConductorCLIID) -> Bool {
        guard Self.automaticLineAgents.contains(agent),
            let setting = setting(id), setting.tellsIdleAgent, setting.mode != .off,
            !typedInBatch.contains(id)
        else { return false }
        let since = now().addingTimeInterval(-Self.rateWindow)
        let recent = (typedTimes[id] ?? []).filter { $0 > since }
        typedTimes[id] = recent
        return recent.count < Self.rateLimit
    }

    /// Checks 2 to 5 again on a fresh read, then types. On Grok Build's
    /// scrollback focus screen it sends one Space in place of the line, once
    /// for each batch. One main-actor turn, no suspension.
    private func typeChecked(_ id: UUID, terminal: Terminal) -> Outcome {
        guard waiting(id) > 0 else { return .refused(.noMessage) }
        guard let agent = Self.idleAgent(terminal) else {
            Self.note(id, "status", terminal.status.map { "\($0.status.app):\($0.status.state)" })
            return .refused(.notIdle)
        }
        guard let screen = terminal.readScreen() else {
            Self.note(id, "no-view", nil)
            return .refused(.noScreen)
        }
        switch Self.screenVerdict(screen, agent: agent) {
        case .idle:
            guard terminal.typeLine(line(for: agent)) else {
                Self.note(id, "write-refused", nil)
                return .refused(.terminalRefused)
            }
            typedTimes[id, default: []].append(now())
            return .typed
        case .scrollbackFocus:
            guard agent == .grokBuild, !spaceSentInBatch.contains(id), terminal.pressSpace()
            else {
                Self.note(id, "space", spaceSentInBatch.contains(id) ? "already-sent" : "refused")
                return .refused(.screen)
            }
            spaceSentInBatch.insert(id)
            return .spaceSent
        case .other:
            Self.note(
                id, "screen",
                agent == .grokBuild
                    ? GrokPromptScreen.shapeReport(screen) : "agy-rows=\(screen.count)")
            return .refused(.screen)
        }
    }

    private static let log = Logger(
        subsystem: "dev.vatsalsaglani.rafu", category: "EnsembleDelivery")

    /// One line when a delivery check refuses: the terminal id, the check and
    /// fixed words only. Never screen text.
    private static func note(_ id: UUID, _ check: String, _ detail: String?) {
        log.notice(
            "nudge \(id.uuidString, privacy: .public) refused \(check, privacy: .public) \(detail ?? "", privacy: .public)"
        )
    }

    // MARK: Confirmation

    /// Starts the check that the typed line started a turn.
    private func startConfirmation(_ id: UUID) {
        typedAt[id] = now()
        confirms.removeValue(forKey: id)?.cancel()
        confirms[id] = schedule(Self.confirmWait) { [weak self] in self?.confirm(id) }
    }

    /// A newer status of any state confirms the line (a short turn can be
    /// `done` already). With none, one more line is permitted for this
    /// batch; after a second unconfirmed line the notice opens.
    private func confirm(_ id: UUID) {
        confirms[id] = nil
        guard let typed = typedAt.removeValue(forKey: id) else { return }
        let count = waiting(id)
        guard count > 0, let terminal = lookup(id), terminal.agent != nil else { return }
        if let received = terminal.status?.receivedAt, received > typed { return }
        guard !retypedInBatch.contains(id), !protocolBatch.contains(id) else {
            openNotice(id, count: count)
            return
        }
        retypedInBatch.insert(id)
        typedInBatch.remove(id)
        retryCount[id] = 0
        evaluate(id)
    }

    // MARK: Deliver

    /// The person's Deliver: checks 2 to 5, then types the line. `false`
    /// (and `deliverProblemText` gives the reason) when a check fails.
    /// On Grok Build's scrollback focus screen it sends one Space, returns
    /// `true`, and types the line after `spaceRecheck` seconds only when the
    /// screen then shows the idle prompt.
    @discardableResult
    func deliver(_ id: UUID) -> Bool {
        waits.removeValue(forKey: id)?.cancel()
        manualPending.remove(id)
        guard let terminal = lookup(id) else {
            deliverProblems[id] = .notIdle
            return false
        }
        if let send = terminal.sendByProtocol, waiting(id) > 0,
            Self.idleAgent(terminal) == .grokBuild
        {
            deliverProblems[id] = nil
            if protocolRuns[id] == nil { startProtocolRun(id, send: send, manual: true) }
            return true
        }
        return deliverTyped(id, terminal: terminal)
    }

    /// The typed half of a Deliver: checks 2 to 5, then the line.
    private func deliverTyped(_ id: UUID, terminal: Terminal) -> Bool {
        switch typeChecked(id, terminal: terminal) {
        case .typed:
            delivered(id)
            return true
        case .spaceSent:
            deliverProblems[id] = nil
            manualPending.insert(id)
            waits[id] = schedule(Self.spaceRecheck) { [weak self] in self?.finishDeliver(id) }
            return true
        case .refused(let problem):
            refuseDeliver(id, problem)
            return false
        }
    }

    /// The second half of a Deliver after the Space: all checks again on a
    /// fresh read, then the line or the reason.
    private func finishDeliver(_ id: UUID) {
        guard manualPending.remove(id) != nil else { return }
        waits[id] = nil
        guard let terminal = lookup(id) else {
            deliverProblems[id] = .notIdle
            return
        }
        switch typeChecked(id, terminal: terminal) {
        case .typed: delivered(id)
        case .spaceSent: refuseDeliver(id, .screen)
        case .refused(let problem): refuseDeliver(id, problem)
        }
    }

    /// Keeps the reason, and brings an open notice up to date.
    private func refuseDeliver(_ id: UUID, _ problem: DeliverProblem) {
        deliverProblems[id] = problem
        let count = waiting(id)
        if notices[id] != nil, count > 0 { openNotice(id, count: count) }
    }

    private func delivered(_ id: UUID) {
        deliverProblems[id] = nil
        typedInBatch.insert(id)
        closeNotice(id)
        startConfirmation(id)
    }

    // MARK: Protocol route

    /// Starts the one protocol delivery of a terminal. Its outcome applies
    /// on the main actor only when the run is still the current one.
    private func startProtocolRun(
        _ id: UUID, send: @escaping @MainActor (String) async -> GrokProtocolOutcome,
        manual: Bool
    ) {
        let token = UUID()
        let text = line(for: .grokBuild)
        let task = Task { [weak self] in
            let outcome = await send(text)
            guard let self, !Task.isCancelled, self.protocolRuns[id]?.token == token else {
                return
            }
            self.protocolRuns[id] = nil
            self.finishProtocolRun(id, outcome: outcome, manual: manual)
        }
        protocolRuns[id] = (token, task)
    }

    /// The pending protocol delivery of a terminal. Internal for tests.
    func protocolRunTask(_ id: UUID) -> Task<Void, Never>? {
        protocolRuns[id]?.task
    }

    private func finishProtocolRun(_ id: UUID, outcome: GrokProtocolOutcome, manual: Bool) {
        // Step 9: the messages still wait.
        let count = waiting(id)
        guard count > 0 else {
            evaluate(id)
            return
        }
        switch outcome {
        case .sent:
            Self.protocolNote(id, "sent", nil)
            typedTimes[id, default: []].append(now())
            protocolBatch.insert(id)
            if manual {
                delivered(id)
            } else {
                typedInBatch.insert(id)
                closeNotice(id)
                startConfirmation(id)
            }
        case .uncertain(let reason):
            Self.protocolNote(id, "uncertain", reason)
            typedTimes[id, default: []].append(now())
            protocolBatch.insert(id)
            typedInBatch.insert(id)
            if manual { deliverProblems[id] = .uncertain }
            openNotice(id, count: count)
        case .unavailable(let reason) where outcome.isNotIdle:
            // The daemon says a turn or a dialog is open: the turn-end note
            // covers it, and a queued line would cost one more turn.
            Self.protocolNote(id, "fallback", reason)
            if manual {
                deliverProblems[id] = .notIdle
            } else {
                openNotice(id, count: count)
                scheduleRetry(id)
            }
        case .unavailable(let reason):
            Self.protocolNote(id, "fallback", reason)
            if let version = outcome.unverifiedVersion { noteVersion(version, for: id) }
            if manual {
                guard let terminal = lookup(id) else {
                    deliverProblems[id] = .notIdle
                    return
                }
                _ = deliverTyped(id, terminal: terminal)
            } else {
                protocolFallback.insert(id)
                evaluate(id)
            }
        }
    }

    /// One line for each protocol result: the terminal id and fixed words
    /// only. Never the line, a path or a session id.
    private static func protocolNote(_ id: UUID, _ result: String, _ reason: String?) {
        log.notice(
            "nudge \(id.uuidString, privacy: .public) protocol \(result, privacy: .public) \(reason ?? "", privacy: .public)"
        )
    }

    /// Grok Build updated itself to a version that Rafu did not check, so Rafu
    /// sends nothing through its local interface.
    private func noteVersion(_ version: String, for id: UUID) {
        uncheckedVersions[id] = version
        guard loggedVersions.insert(version).inserted else { return }
        Self.log.notice(
            "Grok Build \(version, privacy: .public) is not a checked version: direct delivery is off, Rafu types the line"
        )
    }

    // MARK: Up next

    /// The words of the notice: the number of messages, and the version of Grok
    /// Build when it turns direct delivery off.
    static func noticeText(count: Int, uncheckedVersion: String?) -> String {
        let waits = badgeText(count: count) + "."
        guard let uncheckedVersion else { return waits }
        return waits
            + " Grok Build updated to version \(uncheckedVersion). Rafu did not check direct delivery for this version, so it types the note at the empty prompt."
    }

    nonisolated static func isMessageNotice(_ request: CanvasAgentRequest) -> Bool {
        request.kind == .notice && request.reason == noticeReason
    }

    private func openNotice(_ id: UUID, count: Int) {
        let text = Self.noticeText(count: count, uncheckedVersion: uncheckedVersions[id])
        if let key = notices[id],
            let open = requests.requests(for: id).first(where: { $0.key == key })
        {
            guard open.text != text else { return }
            requests.close(controllerID: id, key: key)
        }
        notices[id] = nil
        // Another request (a permission question) keeps the row.
        guard requests.requests(for: id).isEmpty else { return }
        let notice = CanvasAgentRequest(
            kind: .notice, reason: Self.noticeReason, text: text, offersSessionAllow: false,
            offersCancel: false)
        switch requests.open(notice, controllerID: id) {
        case .opened, .alreadyOpen: notices[id] = notice.key
        case .conflict, .full: break
        }
    }

    private func closeNotice(_ id: UUID) {
        guard let key = notices.removeValue(forKey: id) else { return }
        requests.close(controllerID: id, key: key)
    }

    // MARK: Live lookups

    private static func liveTerminal(_ id: UUID) -> Terminal? {
        let controller = WorkspaceWindowRegistry.shared.entries.values
            .compactMap(\.session)
            .lazy.compactMap { $0.terminal.terminalController(sessionID: id) }
            .first
        guard let controller else { return nil }
        let observed = controller.hasLiveProcess ? controller.observedAgentProvider : nil
        let agent = observed.flatMap { agents.contains($0) ? $0 : nil }
        var sendByProtocol: (@MainActor (String) async -> GrokProtocolOutcome)?
        if agent == .grokBuild {
            sendByProtocol = { [weak controller] line in
                guard let controller else { return .unavailable("no-target") }
                return await GrokProtocolRoute.send(line, controller: controller)
            }
        }
        var waiterIdleSince: Date?
        if agent == .antigravity,
            CanvasLiveBridge.shared.messageWaiterRecent(controllerID: id),
            let session = AgentActivityStore.shared.hookSession(for: controller),
            session.provider == .agy, session.state != .working
        {
            waiterIdleSince = session.updatedAt
        }
        return Terminal(
            agent: agent,
            status: controller.antigravityStatus,
            lastUserKey: controller.lastUserKeyDate,
            readScreen: { [weak controller] in
                controller?.recentOutputLines(maxLines: 1_000, fullViewport: true)
            },
            typeLine: { [weak controller] line in
                guard let agent else { return false }
                return controller?.sendAgentMessageLine(line, expecting: agent) ?? false
            },
            pressSpace: { [weak controller] in
                guard let agent else { return false }
                return controller?.sendPromptFocusSpace(expecting: agent) ?? false
            },
            sendByProtocol: sendByProtocol,
            waiterIdleSince: waiterIdleSince)
    }

    private static func liveSetting(_ id: UUID) -> EnsembleSetting? {
        guard let board = CanvasLiveBridge.shared.ensembleBoard(controllerID: id) else {
            return nil
        }
        return EnsembleSetting(
            tellsIdleAgent: board.tellsIdleAntigravity, mode: board.agentControlMode)
    }
}
