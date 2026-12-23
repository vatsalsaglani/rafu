import Foundation
import RafuCore

/// The agents of an Ensemble: each terminal card that runs an agent, or that
/// was added for one.
@MainActor
struct ChatBoardAgentDirectory: ChatAgentDirectory {
    func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry] {
        board.cards.compactMap { card in
            guard case .terminal(let groupID) = card.content else { return nil }
            let pane = session.terminal.terminalGroup(groupID)?.panes.first
            let controller = pane.flatMap { session.terminal.terminalController(for: $0.id) }
            guard
                let cli = Self.runningCLI(pane: pane, controller: controller)
                    ?? card.startedBy?.cli
            else { return nil }
            return ChatAgentEntry(
                cardID: card.id, controllerID: controller?.id, name: card.title,
                // The bridge gives a connected peer the same mention.
                mention: CanvasBridgePeer.mention(for: card.title), cli: cli,
                program: AgentHookProvider(cli: cli).map(ChatProgram.init),
                status: pane.flatMap { CanvasCardCommands.agentCardStatus(pane: $0, in: session) },
                startedBy: Self.origin(card.startedBy))
        }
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

    static func origin(_ starter: CanvasTerminalOrigin?) -> ChatAgentOrigin {
        guard let starter else { return .unknown }
        return starter.agentName.map(ChatAgentOrigin.agent(name:)) ?? .user
    }
}
