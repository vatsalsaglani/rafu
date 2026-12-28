import Foundation
import RafuCore

/// Why `agent_configure` did not run. `code` is the stable word a caller
/// reads (`agent_busy`, `unsupported_in_place`, ...).
struct CanvasAgentConfigureFailure: Error, Equatable {
    let code: String
    let message: String

    /// The MCP error text: the code first, so an agent can match it.
    var agentText: String { "\(code): \(message)" }
}

/// A checked `agent_configure` call: the agent, its plan, and whether it must
/// wait for the turn to end. `call` carries the resolved strategy, agent and
/// node title, so the question the user sees names the rung.
struct CanvasAgentConfigurePrepared {
    let call: CanvasAgentToolCall
    let card: CanvasCard
    let request: CanvasAgentConfigureRequest
    let plan: CanvasAgentConfigurePlan
    let readiness: CanvasAgentConfigureReadiness
    let terminal: CanvasAgentConfigureTerminal
    /// The caller did not make this terminal, so the user decides, also in Allow.
    var asksUser = false
}

/// What happens to a change that the user made in the chat, in order.
enum CanvasUserConfigureEvent {
    case refused(CanvasAgentConfigureFailure)
    /// It waits for the end of the turn.
    case queued
    case started
    case finished(CanvasAgentConfigureRunner.Outcome)
    /// It waited, and it does not run. The text is the reason, for the user.
    case dropped(String)
}

extension CanvasAgentCaller {
    /// The user, who acts in the chat. As for voice, the card is synthetic.
    static func user(session: WorkspaceSession, board: CanvasBoardState) -> CanvasAgentCaller {
        let id = UUID()
        return CanvasAgentCaller(
            session: session, board: board,
            card: CanvasCard(
                id: CanvasCardID(rawValue: id), title: "You", content: .note(snapshot: "")),
            controllerID: id, provider: "user", isUser: true,
            sendMessage: { _, _ in CanvasBridgeResponse(error: "Not available.") })
    }
}

extension CanvasAgentActions {
    static let configureUnknownAgentMessage =
        "That terminal runs no claude, codex or agy agent that Rafu knows of. Grok Build has no model change from Rafu: tell the user to change it in that terminal."

    /// Checks one `agent_configure` call without changing anything: the node,
    /// the creator rule for MCP callers (voice acts for the user, ADR 0035, and
    /// the chat has the user's own choice),
    /// the agent, whether it can take the change now, and the plan.
    static func prepareConfigure(
        _ call: CanvasAgentToolCall, caller: CanvasAgentCaller,
        terminal given: CanvasAgentConfigureTerminal? = nil,
        models: ConductorDiscoveredModelCache = .shared
    ) -> Result<CanvasAgentConfigurePrepared, CanvasAgentConfigureFailure> {
        func fail(_ code: String, _ message: String) -> Result<
            CanvasAgentConfigurePrepared, CanvasAgentConfigureFailure
        > {
            .failure(CanvasAgentConfigureFailure(code: code, message: message))
        }
        guard let card = try? findCard(call.nodeID, in: caller.board),
            case .terminal(let groupID) = card.content
        else { return fail("invalid_arguments", "node_id must name a terminal node.") }
        let creator = CanvasAgentCenter.shared.creator(of: card.id)
        let isVoice = caller.provider == CanvasAgentCaller.voiceProvider
        // The user decides about an agent that this caller did not make.
        let asksUser = !caller.isUser && !isVoice && creator?.caller != caller.controllerID
        let terminal =
            given
            ?? CanvasAgentConfigureRunner.terminal(card: card, groupID: groupID, caller: caller)
        guard terminal.isLive() else {
            return fail("agent_not_running", CanvasAgentConfigureReadiness.notRunning.message)
        }
        guard let agent = configureAgent(card: card, caller: caller, terminal: terminal) else {
            return fail("unknown_agent", configureUnknownAgentMessage)
        }
        let hookState = terminal.hookState()
        let readiness = CanvasAgentConfigureReadiness.check(
            hookState: hookState, secondsSinceOutput: terminal.secondsSinceOutput())
        // Without hooks, the agent must be the process in front; a shell
        // prompt would take `/model` as a command.
        if readiness == .notRunning || (hookState == nil && terminal.agentInFront() != agent) {
            return fail("agent_not_running", CanvasAgentConfigureReadiness.notRunning.message)
        }
        if readiness != .idle, !(call.queue == true && readiness.canQueue) {
            return fail(readiness.code, readiness.message)
        }
        let request = CanvasAgentConfigureRequest(
            model: call.model, effort: call.effort, mode: call.mode,
            speed: call.speed.flatMap(CodexSpeed.init(rawValue:)))
        let plan: CanvasAgentConfigurePlan
        do {
            plan = try CanvasAgentConfigurePlan.make(
                agent: agent, request: request,
                strategy: call.strategy.flatMap(CanvasAgentConfigureStrategy.init(rawValue:)),
                sessionID: terminal.sessionID(agent))
        } catch {
            return fail(error.code, error.message)
        }
        if let unknown = unknownAntigravityModel(plan: plan, request: request, models: models) {
            return fail("invalid_arguments", unknown)
        }
        var prepared = call
        prepared.strategy = plan.strategy.rawValue
        prepared.agent = agent.rawValue
        prepared.title = CanvasAgentText.validTitle(card.title) ? card.title : nil
        // A conversation that ran with full access keeps it when it resumes:
        // the question says so.
        if card.fullAccess == true, !prepared.grantsFullAccess { prepared.keepsFullAccess = true }
        return .success(
            CanvasAgentConfigurePrepared(
                call: prepared, card: card, request: request, plan: plan, readiness: readiness,
                terminal: terminal, asksUser: asksUser))
    }

    /// An unknown `--model` makes `agy` exit, and the conversation is then
    /// closed with no agent. So, before Rafu quits Antigravity for a model
    /// change, the slug must be one that `agy models` listed. An empty cache
    /// (discovery never ran) does not block. Names at most six known slugs.
    static func unknownAntigravityModel(
        plan: CanvasAgentConfigurePlan, request: CanvasAgentConfigureRequest,
        models: ConductorDiscoveredModelCache
    ) -> String? {
        guard plan.agent == .agy, let model = request.model else { return nil }
        let known = models.models(for: .antigravity).map(\.id)
        guard !known.isEmpty, !known.contains(model) else { return nil }
        return
            "Antigravity does not list model \(model), and an unknown model makes it quit. Known models include: \(known.prefix(6).joined(separator: ", "))."
    }

    /// Why the Codex model list does not permit the speed or the effort of a call
    /// for Codex. The model is
    /// the one in the call, else the one of the conversation in `terminal`.
    static func codexRefusal(
        _ call: CanvasAgentToolCall, terminal: CanvasAgentConfigureTerminal? = nil
    ) async -> CanvasAgentConfigureFailure? {
        let speed = call.speed.flatMap(CodexSpeed.init(rawValue:)).flatMap {
            $0 == .normal ? nil : $0
        }
        guard speed != nil || call.effort != nil else { return nil }
        let store = CodexSpeedStore.current
        await store.refresh()
        var model = call.model
        if model == nil, let terminal, let id = terminal.sessionID(.codex),
            let file = await terminal.codexSessionFile(id)
        {
            model = await CodexSessionSettings.newest(in: file)?.model
        }
        let reason =
            speed.flatMap { store.catalog.refusal(of: $0, for: model) }
            ?? call.effort.flatMap { store.catalog.refusal(ofEffort: $0, for: model) }
        return reason.map {
            CanvasAgentConfigureFailure(code: "invalid_arguments", message: $0)
        }
    }

    /// The agent CLI in the node: the bridge client, the process in front,
    /// the agent Rafu started there, or the agent a command launched.
    private static func configureAgent(
        card: CanvasCard, caller: CanvasAgentCaller, terminal: CanvasAgentConfigureTerminal
    ) -> CanvasAgentConfigureAgent? {
        var names: [String?] = []
        if case .terminal(let groupID) = card.content,
            let controllerID = caller.session.terminal.terminalGroup(groupID)?.panes.first?
                .sessionID
        {
            names.append(CanvasLiveBridge.shared.connectedProvider(controllerID: controllerID))
        }
        names.append(terminal.agentInFront()?.rawValue)
        names.append(CanvasAgentCenter.shared.creator(of: card.id)?.agent)
        names.append(CanvasAgentCenter.shared.launchedAgent(of: card.id))
        return names.lazy.compactMap { $0.flatMap(CanvasAgentConfigureAgent.init(agent:)) }.first
    }

    /// Runs an allowed `agent_configure`: now when the agent is idle, else
    /// queued for the end of its turn (the call asked for `queue`).
    static func agentConfigure(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async
        -> CanvasBridgeResponse
    {
        let prepared: CanvasAgentConfigurePrepared
        switch prepareConfigure(call, caller: caller) {
        case .failure(let failure): return .init(error: failure.agentText)
        case .success(let value): prepared = value
        }
        let title = CanvasAgentText.singleLine(prepared.card.title, limit: 40)
        let name = "\(prepared.plan.agent.displayName) in “\(title)”"
        if prepared.readiness != .idle {
            enqueueConfigure(prepared, caller: caller)
            var result = CanvasAgentToolResult(
                message:
                    "\(name) is mid-turn. Rafu runs the change when its turn ends (within 15 minutes) and does not report back; check ensemble_describe or the terminal later."
            )
            result.nodeID = prepared.card.id.rawValue.uuidString
            result.strategy = "queued"
            result.confirmed = false
            return .init(toolResult: result)
        }
        grantFullAccess(prepared)
        let outcome = await CanvasAgentConfigureRunner.run(
            prepared.plan, request: prepared.request, terminal: prepared.terminal,
            title: prepared.card.title)
        guard outcome.completed else {
            CanvasFullAccessTerminals.shared.revokeGrant(prepared.card.id)
            return .init(error: "configure_failed: \(outcome.message)")
        }
        noteFullAccess(prepared, board: caller.board)
        var result = CanvasAgentToolResult(message: outcome.message)
        result.nodeID = prepared.card.id.rawValue.uuidString
        result.strategy = prepared.plan.strategy.rawValue
        result.confirmed = outcome.confirmed
        result.readback = outcome.readback
        return .init(toolResult: result)
    }

    /// An approved mode full change: one grant for the resumed Codex start.
    private static func grantFullAccess(_ prepared: CanvasAgentConfigurePrepared) {
        guard prepared.call.grantsFullAccess else { return }
        CanvasFullAccessTerminals.shared.grant(prepared.card.id)
    }

    /// After a mode full change ran, the node shows the Full access badge.
    /// Another mode never clears it: a Codex conversation that ran with full
    /// access keeps it when it resumes (docs/references/codex-full-access.md).
    private static func noteFullAccess(
        _ prepared: CanvasAgentConfigurePrepared, board: CanvasBoardState
    ) {
        guard prepared.call.grantsFullAccess, case .terminal(let groupID) = prepared.card.content
        else { return }
        board.markFullAccess(prepared.card.id)
        CanvasFullAccessTerminals.shared.insert(groupID)
    }

    /// Hands the change to the queue. When the turn ends, the board must
    /// still be open with Agent control not Off; the change is checked again
    /// and runs without a second question (the user already confirmed it).
    /// Agent control is for agents, so it does not drop a change of the user.
    private static func enqueueConfigure(
        _ prepared: CanvasAgentConfigurePrepared, caller: CanvasAgentCaller,
        onEvent: @escaping @MainActor (CanvasUserConfigureEvent) -> Void = { _ in }
    ) {
        let board = caller.board
        let agentName = caller.agentName
        let action = CanvasAgentTool.agentConfigure.actionTitle
        let title = CanvasAgentText.singleLine(prepared.card.title, limit: 40)
        let record: @MainActor (String) -> Void = { outcome in
            CanvasAgentCenter.shared.record(
                board.id, agent: agentName, action: action, outcome: outcome)
        }
        var call = prepared.call
        call.queue = nil
        let terminal = prepared.terminal
        CanvasAgentConfigureQueue.shared.enqueue(
            prepared.card.id, state: terminal.hookState,
            run: { [weak board] in
                guard let board, caller.session.canvas.boards[board.id] === board,
                    caller.isUser || board.agentControlMode != .off
                else {
                    onEvent(.dropped("The Ensemble is closed."))
                    record("Queued change for \"\(title)\" dropped: the Ensemble is closed or Off")
                    return
                }
                guard
                    case .success(let ready) = prepareConfigure(
                        call, caller: caller, terminal: terminal),
                    ready.readiness == .idle,
                    !caller.isUser || ready.plan.agent == prepared.plan.agent
                else {
                    onEvent(.dropped("The agent was not ready."))
                    record("Queued change for \"\(title)\" dropped: the agent was not ready")
                    return
                }
                if call.grantsFullAccess, !CanvasFullAccessPreference.isOn() {
                    record(
                        "Queued change for \"\(title)\" dropped: \(CanvasAgentFullAccess.switchName) is off"
                    )
                    return
                }
                onEvent(.started)
                grantFullAccess(ready)
                let outcome = await CanvasAgentConfigureRunner.run(
                    ready.plan, request: ready.request, terminal: terminal, title: ready.card.title)
                if outcome.completed {
                    noteFullAccess(ready, board: board)
                } else {
                    CanvasFullAccessTerminals.shared.revokeGrant(ready.card.id)
                }
                record(
                    "Queued change for \"\(title)\": \(outcome.confirmed ? "confirmed" : "not confirmed")"
                )
                onEvent(.finished(outcome))
            },
            drop: { reason in
                record("Queued change for \"\(title)\" dropped: \(reason)")
                onEvent(.dropped(reason))
            })
    }

    /// Changes the model or effort of an agent for the user, who chose it in the
    /// chat. No Agent control question, and any agent of the board. A busy agent
    /// with hooks gets the change at the end of its turn.
    ///
    /// - Parameter agent: The program the user saw. Another one there now gets
    ///   nothing.
    static func userConfigure(
        _ card: CanvasCardID, agent: CanvasAgentConfigureAgent,
        request: CanvasAgentConfigureRequest, on board: CanvasBoardState,
        session: WorkspaceSession,
        onEvent: @escaping @MainActor (CanvasUserConfigureEvent) -> Void
    ) async {
        let caller = CanvasAgentCaller.user(session: session, board: board)
        guard session.canvas.boards[board.id] === board else {
            return onEvent(.dropped("The Ensemble is closed."))
        }
        let prepared: CanvasAgentConfigurePrepared
        switch prepareUserConfigure(card, request: request, caller: caller) {
        case .failure(let failure): return onEvent(.refused(failure))
        case .success(let value): prepared = value
        }
        guard prepared.plan.agent == agent else {
            return onEvent(
                .refused(.init(code: "unknown_agent", message: configureUnknownAgentMessage)))
        }
        guard prepared.readiness == .idle else {
            onEvent(.queued)
            enqueueConfigure(prepared, caller: caller, onEvent: onEvent)
            return
        }
        onEvent(.started)
        onEvent(
            .finished(
                await CanvasAgentConfigureRunner.run(
                    prepared.plan, request: prepared.request, terminal: prepared.terminal,
                    title: prepared.card.title)))
    }

    /// The check of `userConfigure`, which changes nothing.
    static func prepareUserConfigure(
        _ card: CanvasCardID, request: CanvasAgentConfigureRequest, caller: CanvasAgentCaller
    ) -> Result<CanvasAgentConfigurePrepared, CanvasAgentConfigureFailure> {
        var call = CanvasAgentToolCall(tool: .agentConfigure)
        call.nodeID = card.rawValue.uuidString
        call.model = request.model
        call.effort = request.effort
        call.speed = request.speed?.rawValue
        call.queue = true
        return prepareConfigure(call, caller: caller)
    }
}
