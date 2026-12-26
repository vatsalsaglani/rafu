import Foundation
import RafuCore

/// The agents of an Ensemble: each terminal card that runs an agent, or that
/// was added for one.
@MainActor
struct ChatBoardAgentDirectory: ChatAgentDirectory {
    var readiness: @MainActor (WorkspaceTerminalController) -> ChatTerminalReadiness.State = {
        ChatTerminalReadiness.shared.state(of: $0)
    }

    func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry] {
        let entries = board.cards.compactMap { entry(for: $0, on: board, session: session) }
        return entries.map { entry in
            guard case .agent = entry.startedBy,
                let starter = board.cards.first(where: { $0.id == entry.id })?.startedBy
            else { return entry }
            return entry.startedBy(Self.origin(starter, cards: board.cards, agents: entries))
        }
    }

    /// One node, for the actions of its card. The name of its starter is the
    /// name at the start.
    func agent(
        _ card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession
    ) -> ChatAgentEntry? {
        entry(for: card, on: board, session: session)
    }

    private func entry(
        for card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession
    ) -> ChatAgentEntry? {
        guard case .terminal(let groupID) = card.content else { return nil }
        let pane = session.terminal.terminalGroup(groupID)?.panes.first
        let controller = pane.flatMap { session.terminal.terminalController(for: $0.id) }
        let running = Self.runningCLI(pane: pane, controller: controller)
        // A program that the user typed leaves only its last conversation.
        guard
            let cli = running ?? card.startedBy?.cli
                ?? CanvasAgentResumes.current.lastProgram(board: board.id, card: card.id)?
                .hookProvider.cli
        else { return nil }
        let status = pane.flatMap { CanvasCardCommands.agentCardStatus(pane: $0, in: session) }
        let runState = Self.runState(of: pane)
        let program = AgentHookProvider(cli: cli).map(ChatProgram.init)
        return ChatAgentEntry(
            cardID: card.id, controllerID: controller?.id,
            name: ChatAgentText.displayName(title: card.title, cli: cli),
            // The bridge gives a connected peer the same mention.
            mention: CanvasBridgePeer.mention(for: card.title), cli: cli,
            program: program,
            status: status, startedBy: Self.origin(card.startedBy, cards: [], agents: []),
            runState: runState, startedProgram: card.startedBy?.cli,
            isAgentSeen: running != nil || status != nil,
            isStarting: status == nil && runState == .running && program != nil
                && isStarting(controller, card: card.id, on: board))
    }

    /// Only for the programs that can tell Rafu that they are ready: for the
    /// others "Starting" could stay for ever.
    private func isStarting(
        _ controller: WorkspaceTerminalController?, card: CanvasCardID, on board: CanvasBoardState
    ) -> Bool {
        if board.pendingTerminalLineCount(for: card) > 0 { return true }
        return controller.map { readiness($0) == .starting } ?? false
    }

    static func runState(of pane: TerminalPaneSnapshot?) -> ChatAgentRunState {
        guard let pane else { return .noTerminal }
        if pane.status == .live { return .running }
        return CanvasTerminalStarter.canStart(pane) ? .stopped : .cannotStart
    }

    private static func runningCLI(
        pane: TerminalPaneSnapshot?, controller: WorkspaceTerminalController?
    ) -> ConductorCLIID? {
        if case .directAgentTerminal(let cli)? = pane?.runtimeKind { return cli }
        guard let controller else { return nil }
        return controller.resolvedAgentProvider
            ?? CanvasLiveBridge.shared.connectedProvider(controllerID: controller.id)
            .flatMap(CanvasAgentStartLine.cli(forAgent:))
    }

    /// The starter by the name that it has now: by its card, then by a title
    /// that only one node has. An older board has only the title at that time.
    static func origin(
        _ starter: CanvasTerminalOrigin?, cards: [CanvasCard], agents: [ChatAgentEntry]
    ) -> ChatAgentOrigin {
        guard let starter else { return .unknown }
        guard let title = starter.agentName else { return .user }
        let sameTitle = cards.filter { $0.title == title }
        let card =
            cards.first { $0.id == starter.agentCardID }
            ?? (sameTitle.count == 1 ? sameTitle[0] : nil)
        let name = agents.first { $0.id == card?.id }?.name ?? card?.title ?? title
        return .agent(name: ChatAgentText.peerName(name, peer: nil))
    }
}
