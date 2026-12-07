import Foundation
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
///   Grok Build gets no automatic line yet (`automaticLineAgents`): its idle
///   screen rule has seen too few screens (plan mode, scrollback focus, the
///   tasks pane, folder trust and narrow windows were not captured).
/// - **Deliver** (always offered, also with the switch off): the person's
///   click runs checks 2 to 5 (with no 5 s wait) and types the same line.
///   When a check fails, the action turns into "Open terminal".
///
/// Up next shows a read-only notice row with "Deliver" when messages wait,
/// the agent has been idle for 5 s and Rafu did not type the line. The row
/// closes when the messages are read, or the agent works or asks a question.
/// Neither the line nor any surface holds message text.
@Observable
@MainActor
final class AntigravityMessageNudge {
    static let shared = AntigravityMessageNudge()

    /// The agents that receive Ensemble messages by a typed line.
    static let agents: Set<ConductorCLIID> = [.antigravity, .grokBuild]

    /// The agents that may get the automatic line. Grok Build only gets
    /// Deliver until more of its idle screens are captured.
    static let automaticLineAgents: Set<ConductorCLIID> = [.antigravity]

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
    }

    /// The Ensemble switch and the Agent control of the terminal's board.
    struct EnsembleSetting: Equatable {
        let tellsIdleAgent: Bool
        let mode: CanvasAgentControlMode
    }

    typealias Lookup = @MainActor (UUID) -> Terminal?
    typealias Waiting = @MainActor (UUID) -> Int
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

    static let noticeReason = "Ensemble messages"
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

    /// The terminals whose last Deliver failed a check: their action reads
    /// "Open terminal" until the state changes.
    private(set) var deliverFailed: Set<UUID> = []

    @ObservationIgnored private let requests: AgentRequestStore
    @ObservationIgnored private let waiting: Waiting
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

    init(
        requests: AgentRequestStore = .shared,
        waiting: Waiting? = nil,
        lookup: Lookup? = nil,
        setting: Setting? = nil,
        schedule: Schedule? = nil,
        now: @escaping @MainActor () -> Date = { Date() },
        entryName: String = AntigravityToolServerConfiguration.entryName(for: .current)
    ) {
        self.requests = requests
        self.waiting = waiting ?? { CanvasLiveBridge.shared.antigravityWaitingCount(for: $0) }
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
        if waiting(id) == 0 { typedInBatch.remove(id) }
        deliverFailed.remove(id)
        evaluate(id)
    }

    /// A terminal accepted an OSC 7501 status or dropped it.
    func statusChanged(_ id: UUID) {
        deliverFailed.remove(id)
        evaluate(id)
    }

    /// The Ensemble switch or Agent control changed: look at each terminal
    /// with waiting messages again.
    func settingChanged(ids: [UUID]) {
        for id in ids { evaluate(id) }
    }

    /// Whether the Deliver action of a terminal reads "Open terminal".
    func deliverFails(_ id: UUID) -> Bool { deliverFailed.contains(id) }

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
        case .working, .blocked: return nil
        }
    }

    /// Check 5: the agent's own idle screen rule.
    static func showsIdlePrompt(_ screen: [String], agent: ConductorCLIID) -> Bool {
        agent == .grokBuild
            ? GrokPromptScreen.showsIdlePrompt(screen)
            : AntigravityPromptScreen.showsIdlePrompt(screen)
    }

    /// Looks at one terminal: closes everything when no message waits,
    /// waits for the idle and key spells, types the automatic line when
    /// allowed, else shows the Up next notice.
    func evaluate(_ id: UUID) {
        waits.removeValue(forKey: id)?.cancel()
        let count = waiting(id)
        guard count > 0 else {
            typedInBatch.remove(id)
            deliverFailed.remove(id)
            closeNotice(id)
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
        let idleFor = current.timeIntervalSince(snapshot.receivedAt)
        let keyFor = terminal.lastUserKey.map { current.timeIntervalSince($0) } ?? .infinity
        let remaining = max(Self.idleWait - idleFor, Self.keyWait - keyFor)
        if remaining > 0 {
            closeNotice(id)
            waits[id] = schedule(remaining) { [weak self] in self?.evaluate(id) }
            return
        }
        if automaticLineAllowed(id, agent: agent), typeChecked(id, terminal: terminal) {
            typedInBatch.insert(id)
            closeNotice(id)
            return
        }
        openNotice(id, count: count)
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

    /// Checks 2 to 5 again on a fresh read, then types. One main-actor
    /// turn, no suspension.
    private func typeChecked(_ id: UUID, terminal: Terminal) -> Bool {
        guard waiting(id) > 0, let agent = Self.idleAgent(terminal),
            let screen = terminal.readScreen(), Self.showsIdlePrompt(screen, agent: agent),
            terminal.typeLine(line(for: agent))
        else { return false }
        typedTimes[id, default: []].append(now())
        return true
    }

    // MARK: Deliver

    /// The person's Deliver: checks 2 to 5, then types the line. `false`
    /// (and the action reads "Open terminal") when a check fails.
    @discardableResult
    func deliver(_ id: UUID) -> Bool {
        waits.removeValue(forKey: id)?.cancel()
        guard let terminal = lookup(id), typeChecked(id, terminal: terminal) else {
            deliverFailed.insert(id)
            return false
        }
        deliverFailed.remove(id)
        typedInBatch.insert(id)
        closeNotice(id)
        return true
    }

    // MARK: Up next

    static func isMessageNotice(_ request: CanvasAgentRequest) -> Bool {
        request.kind == .notice && request.reason == noticeReason
    }

    private func openNotice(_ id: UUID, count: Int) {
        let text = Self.badgeText(count: count) + "."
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
            })
    }

    private static func liveSetting(_ id: UUID) -> EnsembleSetting? {
        guard let board = CanvasLiveBridge.shared.ensembleBoard(controllerID: id) else {
            return nil
        }
        return EnsembleSetting(
            tellsIdleAgent: board.tellsIdleAntigravity, mode: board.agentControlMode)
    }
}
