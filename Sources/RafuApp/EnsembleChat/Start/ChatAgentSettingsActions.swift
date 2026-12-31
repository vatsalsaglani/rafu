import Foundation
import Observation
import RafuCore

/// The words for the model and the effort of an agent.
nonisolated enum ChatAgentSettingsText {
    /// "Opus 5.6 · High". Nil when they are not known, or when the card runs
    /// another program now.
    static func shown(_ settings: ChatAgentSettings?, _ agent: ChatAgentEntry) -> String? {
        guard let settings = current(settings, agent) else { return nil }
        return [modelName(settings.model), settings.effort.map(ChatStartForm.effortName)]
            .compactMap(\.self).joined(separator: " · ")
    }

    static func current(_ settings: ChatAgentSettings?, _ agent: ChatAgentEntry)
        -> ChatAgentSettings?
    {
        settings?.program == agent.program ? settings : nil
    }

    /// "Opus 5.6" for `claude-opus-5-6` and for `claude-opus-5-6-20260101`. Each
    /// other id stays as the program wrote it.
    static func modelName(_ id: String) -> String {
        guard
            let match = id.wholeMatch(
                of: /claude-([a-z]+)-(\d{1,2})(?:-(\d{1,2}))?(?:-\d{8})?/)
        else { return id }
        let version = [match.2, match.3].compactMap(\.self).joined(separator: ".")
        return "\(match.1.capitalized) \(version)"
    }

    /// "GPT-A · High, Fast speed". A normal speed adds nothing.
    static func withSpeed(_ title: String, _ speed: CodexSpeed?) -> String {
        guard let speed, speed != .normal else { return title }
        return "\(title), \(speed.displayName) speed"
    }

    /// "Sonnet · High", or "High effort" for the effort alone.
    static func change(_ request: CanvasAgentConfigureRequest, choices: [ConductorModelChoice])
        -> String
    {
        let effort = request.effort.map(ChatStartForm.effortName)
        let speed = request.speed.map { "\($0.displayName) speed" }
        guard let model = request.model else {
            return [effort.map { "\($0) effort" }, speed].compactMap(\.self)
                .joined(separator: " · ")
        }
        let name = choices.first { $0.id == model }?.displayName ?? modelName(model)
        return [name, effort, speed].compactMap(\.self).joined(separator: " · ")
    }

    /// "Sonnet · High at next start"
    static func nextStart(
        _ request: CanvasAgentConfigureRequest, choices: [ConductorModelChoice]
    ) -> String {
        change(request, choices: choices) + " at next start"
    }
}

/// The changes of model and effort that the user made in the chat, and their
/// results. In memory only.
@Observable
@MainActor
final class ChatAgentSettingsStore {
    static let shared = ChatAgentSettingsStore()

    struct Change: Equatable {
        fileprivate let id = UUID()
        let request: CanvasAgentConfigureRequest
        /// "Sonnet · High"
        let title: String
        /// It waits for the end of the turn. Else Rafu types it now.
        fileprivate(set) var isWaiting = false
    }

    struct Notice: Equatable {
        let text: String
        let isProblem: Bool
        /// What the conversation said at the time. A new value there makes a
        /// notice that is not a problem old.
        let settings: ChatAgentSettings?
    }

    /// A choice for an agent that is not running.
    private struct NextStart {
        let board: CanvasID
        /// The models of one program mean nothing to another one.
        let cli: ConductorCLIID
        let request: CanvasAgentConfigureRequest
    }

    private var nextStarts: [CanvasCardID: NextStart] = [:]
    private var changes: [CanvasCardID: Change] = [:]
    private var notices: [CanvasCardID: Notice] = [:]

    /// The model and the effort that the next start of `cli` in this card types.
    func nextStart(for card: CanvasCardID, cli: ConductorCLIID) -> CanvasAgentConfigureRequest? {
        guard let next = nextStarts[card], next.cli == cli else { return nil }
        return next.request
    }

    func setNextStart(
        _ request: CanvasAgentConfigureRequest, for card: CanvasCardID, on board: CanvasID,
        cli: ConductorCLIID
    ) {
        nextStarts[card] = NextStart(board: board, cli: cli, request: request)
    }

    func clearNextStart(for card: CanvasCardID) { nextStarts[card] = nil }

    /// A start took `request`. A choice that the user made after that stays.
    func endNextStart(_ request: CanvasAgentConfigureRequest, for card: CanvasCardID) {
        if nextStarts[card]?.request == request { nextStarts[card] = nil }
    }

    /// Forgets the choices of cards that are no longer on `board`.
    func prune(_ board: CanvasBoardState) {
        guard !nextStarts.isEmpty else { return }
        let present = Set(board.cards.map(\.id))
        let gone = nextStarts.filter { $0.value.board == board.id && !present.contains($0.key) }
        for card in gone.keys { nextStarts[card] = nil }
    }

    func change(for card: CanvasCardID) -> Change? { changes[card] }

    /// Rafu types a change into the terminal of this card now, or waits for its
    /// result.
    func isChanging(_ card: CanvasCardID) -> Bool { changes[card].map { !$0.isWaiting } ?? false }

    func notice(for card: CanvasCardID, settings: ChatAgentSettings?) -> Notice? {
        guard let notice = notices[card], notice.isProblem || notice.settings == settings
        else { return nil }
        return notice
    }

    func dismissNotice(for card: CanvasCardID) { notices[card] = nil }

    fileprivate func setNotice(_ notice: Notice, for card: CanvasCardID) { notices[card] = notice }

    fileprivate func begin(_ change: Change, for card: CanvasCardID) {
        changes[card] = change
        notices[card] = nil
    }

    fileprivate func setWaiting(_ isWaiting: Bool, _ change: Change, for card: CanvasCardID) {
        guard changes[card]?.id == change.id else { return }
        changes[card]?.isWaiting = isWaiting
    }

    /// A newer change has its own result, so the end of an old one says nothing.
    fileprivate func end(_ change: Change, for card: CanvasCardID, notice: Notice) {
        guard changes[card]?.id == change.id else { return }
        changes[card] = nil
        notices[card] = notice
    }

    fileprivate func forget(_ card: CanvasCardID) { changes[card] = nil }
}

/// Shows and changes the model and the effort of one agent.
@MainActor
struct ChatAgentSettingsActions {
    enum Availability: Equatable {
        case ready
        /// The agent works. The change runs when its turn ends.
        case atTurnEnd
        /// The agent does not run. Its next start uses the choice.
        case atNextStart
        /// `isBrief`: it can end with no sign, so look again soon.
        case blocked(String, isBrief: Bool = false)
    }

    /// The answer to a choice in the menu.
    enum Choice: Equatable {
        case done
        case refused
        /// Rafu must ask first.
        case needsConfirmation(Confirmation)
    }

    struct Confirmation: Identifiable, Equatable {
        let id = UUID()
        let agent: ChatAgentEntry
        let request: CanvasAgentConfigureRequest
        let title: String
        let message: String
    }

    static let grokReason =
        "Change it in the terminal with /model. This changes the default for all Grok sessions."

    let agent: ChatAgentEntry
    /// What the conversation says now.
    let settings: ChatAgentSettings?
    let board: CanvasBoardState
    let session: WorkspaceSession
    var store: ChatAgentSettingsStore = .shared
    var readiness: @MainActor (WorkspaceTerminalController) -> ChatTerminalReadiness.State = {
        ChatTerminalReadiness.shared.state(of: $0)
    }

    // MARK: Lists

    /// The chat has a menu for this program. For Grok Build it is off.
    static func hasMenu(_ cli: ConductorCLIID) -> Bool {
        cli == .grokBuild || program(cli) != nil
    }

    static func program(_ cli: ConductorCLIID) -> CanvasAgentConfigureAgent? {
        AgentHookProvider(cli: cli).flatMap(CanvasAgentConfigureAgent.init(hookProvider:))
    }

    static func models(for cli: ConductorCLIID) -> [ConductorModelChoice] {
        let models = ConductorSettingsModel.shared.availableModels(for: cli)
            .filter { CanvasAgentConfigurePlan.isValidModel($0.id) }
        guard cli == .antigravity else { return models }
        // Rafu refuses a slug that `agy models` did not list.
        let known = Set(ConductorDiscoveredModelCache.shared.models(for: cli).map(\.id))
        return known.isEmpty ? models : models.filter { known.contains($0.id) }
    }

    /// None for Antigravity: its slug has the effort.
    static func efforts(for cli: ConductorCLIID) -> [String] {
        cli == .antigravity ? [] : program(cli)?.efforts ?? []
    }

    /// The efforts for a start. `auto` is not one: a start line cannot have it.
    static func nextStartEfforts(for cli: ConductorCLIID) -> [String] {
        efforts(for: cli).isEmpty ? [] : ChatStartForm.efforts(for: cli)
    }

    /// The part of `request` that a start of `cli` can type. Antigravity quits
    /// when it does not know the model, so an unlisted one is left out.
    static func startable(_ request: CanvasAgentConfigureRequest, for cli: ConductorCLIID)
        -> CanvasAgentConfigureRequest
    {
        guard cli == .antigravity, let model = request.model,
            !models(for: cli).contains(where: { $0.id == model })
        else { return request }
        return CanvasAgentConfigureRequest(effort: request.effort)
    }

    /// A change of the model quits the program and continues the conversation.
    static func restarts(_ cli: ConductorCLIID) -> Bool {
        program(cli)?.defaultStrategy(for: .init(model: "a")) == .resume
    }

    // MARK: Now

    func availability() -> Availability {
        if agent.cli == .grokBuild { return .blocked(Self.grokReason) }
        if waitsForStart { return .atNextStart }
        // A valid request that shows whether the agent takes any change now.
        return check(.init(effort: "high"))
    }

    /// The choice waits for a start. Grok Build has no such choice: a model on
    /// its resume line changes the default of all sessions.
    private var waitsForStart: Bool {
        agent.cli != .grokBuild && Self.program(agent.cli) != nil
            && ChatAgentActions.offersStart(agent)
            && (agent.isNew || board.cards.contains { $0.id == agent.id })
    }

    /// What the next start uses, while the agent does not run.
    var nextStart: CanvasAgentConfigureRequest? {
        waitsForStart ? store.nextStart(for: agent.id, cli: agent.cli) : nil
    }

    private func check(_ request: CanvasAgentConfigureRequest) -> Availability {
        guard agent.runState == .running, board.cards.contains(where: { $0.id == agent.id })
        else { return .blocked("\(agent.name) is not running.") }
        let terminal = ChatSendQueue.controller(of: agent.id, on: board, session: session)
            .map(readiness)
        switch terminal {
        case .stopped, .noAgent: return .blocked(notSeen)
        case .starting, .question: return .blocked("\(agent.name) is starting.")
        case .ready, .approval, nil: break
        }
        let caller = CanvasAgentCaller.user(session: session, board: board)
        switch CanvasAgentActions.prepareUserConfigure(agent.id, request: request, caller: caller) {
        case .failure(let failure):
            return .blocked(reason(failure), isBrief: failure.code == "agent_busy")
        case .success(let prepared):
            guard prepared.plan.agent == Self.program(agent.cli) else { return .blocked(notSeen) }
            guard prepared.readiness == .idle else { return .atTurnEnd }
            // Return would answer the question.
            return terminal == .approval
                ? .blocked("\(agent.name) asks a question. Answer it first.") : .ready
        }
    }

    private var notSeen: String { "Rafu does not see \(agent.name) in its terminal." }

    private var notListed: String {
        "\(agent.cli.displayName) does not list this model. Refresh its models in the Agents pane."
    }

    /// The text of a failure is for an agent, so the user gets other words.
    private func reason(_ failure: CanvasAgentConfigureFailure) -> String {
        switch failure.code {
        case "agent_busy":
            "\(agent.name) works now. Connect activity hooks in the Agents pane, then Rafu can make the change when the turn ends."
        case "no_session":
            "Rafu does not know the conversation of \(agent.name), so it cannot continue it after a restart. Connect activity hooks in the Agents pane."
        case "invalid_arguments": notListed
        default: notSeen
        }
    }

    // MARK: Changes

    /// A choice in the menu. It joins a change that still waits, so that a model
    /// and then an effort give one change.
    func choose(model: String? = nil, effort: String? = nil, speed: CodexSpeed? = nil) -> Choice {
        if waitsForStart {
            return chooseForNextStart(model: model, effort: effort, speed: speed)
        }
        let waiting = store.change(for: agent.id)
        if let waiting, !waiting.isWaiting { return .refused }
        guard
            let request = joined(waiting?.request, model: model, effort: effort, speed: speed)
        else { return .refused }
        let now = check(request)
        if case .blocked(let reason, _) = now {
            store.setNotice(problem(reason), for: agent.id)
            return .refused
        }
        guard let program = Self.program(agent.cli) else { return .refused }
        guard program.defaultStrategy(for: request) == .resume else {
            apply(request)
            return .done
        }
        return .needsConfirmation(confirmation(request, isBusy: now == .atTurnEnd))
    }

    /// The new choice on top of an earlier one. A speed that the user chose for
    /// another model goes when the new model does not have it. Nil, with a
    /// notice, when the user chose a speed that the model does not have.
    private func joined(
        _ earlier: CanvasAgentConfigureRequest?, model: String?, effort: String?,
        speed: CodexSpeed?
    ) -> CanvasAgentConfigureRequest? {
        var request = CanvasAgentConfigureRequest(
            model: model ?? earlier?.model, effort: effort ?? earlier?.effort,
            speed: speed ?? earlier?.speed)
        let current = ChatAgentSettingsText.current(settings, agent)?.model
        if let wanted = request.speed,
            let refusal = CodexSpeedStore.current.catalog.refusal(
                of: wanted, for: request.model ?? current)
        {
            guard speed == nil else {
                store.setNotice(problem(refusal), for: agent.id)
                return nil
            }
            request.speed = nil
        }
        return request
    }

    /// Starts nothing and types nothing.
    private func chooseForNextStart(model: String?, effort: String?, speed: CodexSpeed?) -> Choice {
        guard let request = joined(nextStart, model: model, effort: effort, speed: speed)
        else { return .refused }
        guard Self.startable(request, for: agent.cli) == request else {
            store.setNotice(problem(notListed), for: agent.id)
            return .refused
        }
        store.setNextStart(request, for: agent.id, on: board.id, cli: agent.cli)
        store.dismissNotice(for: agent.id)
        return .done
    }

    private func confirmation(_ request: CanvasAgentConfigureRequest, isBusy: Bool)
        -> Confirmation
    {
        let name = agent.cli.displayName
        var message =
            "Rafu quits \(name) and continues the same conversation with \(title(request))."
        if isBusy { message += " It waits until the turn ends." }
        if board.cards.first(where: { $0.id == agent.id })?.fullAccess == true {
            message += " \(CanvasAgentFullAccess.keepsFullAccessLine)."
        }
        return Confirmation(
            agent: agent, request: request, title: "Restart \(agent.name)?", message: message)
    }

    /// Runs the change now or at the end of the turn. A change that restarts the
    /// agent comes here only after the user confirmed it.
    func apply(_ request: CanvasAgentConfigureRequest) {
        guard let program = Self.program(agent.cli) else { return }
        let card = agent.id
        if store.change(for: card)?.isWaiting == true { cancel() }
        guard store.change(for: card) == nil else { return }
        // The question can stay open for a long time, so look again.
        if case .blocked(let reason, _) = check(request) {
            store.setNotice(problem(reason), for: card)
            return
        }
        let change = ChatAgentSettingsStore.Change(request: request, title: title(request))
        store.begin(change, for: card)
        Task(name: "Change the settings of an agent") {
            await CanvasAgentActions.userConfigure(
                card, agent: program, request: request, on: board, session: session
            ) { event in
                switch event {
                case .queued: store.setWaiting(true, change, for: card)
                case .started: store.setWaiting(false, change, for: card)
                case .refused(let failure):
                    store.end(change, for: card, notice: problem(reason(failure)))
                case .dropped(let reason):
                    store.end(
                        change, for: card,
                        notice: problem(
                            "\(agent.name) did not change to \(change.title). \(reason)"))
                case .finished(let outcome):
                    store.end(
                        change, for: card,
                        notice: notice(outcome, change.title, request: request, program: program))
                }
            }
        }
    }

    /// Takes back a change that waits.
    func cancel() {
        guard store.change(for: agent.id)?.isWaiting == true else { return }
        store.forget(agent.id)
        CanvasAgentConfigureQueue.shared.cancel(agent.id)
    }

    private func title(_ request: CanvasAgentConfigureRequest) -> String {
        ChatAgentSettingsText.change(request, choices: Self.models(for: agent.cli))
    }

    private func problem(_ text: String) -> ChatAgentSettingsStore.Notice {
        .init(text: text, isProblem: true, settings: settings)
    }

    /// The chat shows a new value only when the session file has it.
    private func notice(
        _ outcome: CanvasAgentConfigureRunner.Outcome, _ title: String,
        request: CanvasAgentConfigureRequest, program: CanvasAgentConfigureAgent
    ) -> ChatAgentSettingsStore.Notice {
        guard outcome.completed else {
            return problem(
                outcome.message == CanvasAgentConfigureRunner.exitHintMissing
                    ? "Antigravity quit, and Rafu could not continue its conversation. Run agy -c in its terminal."
                    : "Rafu could not change \(agent.name) to \(title). Look at its terminal.")
        }
        let isRestart = program.defaultStrategy(for: request) == .resume
        let text =
            if outcome.confirmed {
                "\(agent.name) changed to \(title). The chat shows it after the next answer."
            } else if isRestart {
                "Rafu restarted \(agent.name) with \(title), but did not see a confirmation. The chat shows the model after the next answer."
            } else {
                "Rafu typed the change to \(title), but \(agent.name) did not confirm it. The chat shows the model after the next answer."
            }
        return .init(text: text, isProblem: false, settings: settings)
    }
}
