import RafuCore
import SwiftUI

/// Start, stop and remove, for the context menu of the agent rail and for the
/// menu bar. No agent: each item is off.
struct ChatAgentMenuItems: View {
    let agent: ChatAgentEntry?
    let board: CanvasBoardState?
    let session: WorkspaceSession?

    var body: some View {
        Button("Start Agent") {
            perform { ChatAgentActions.start($0, on: $1, session: $2) }
        }
        .disabled(agent.map { !ChatAgentActions.canStart($0) } ?? true)
        ChatNewConversationButton(agent: agent, board: board, session: session)
        Button("Stop Agent") {
            perform { ChatAgentActions.stop($0, on: $1, session: $2) }
        }
        .disabled(agent?.runState != .running)
        Button("Remove Agent…") {
            perform { ChatAgentActions.requestRemoval($0, on: $1, session: $2) }
        }
        .disabled(agent == nil)
    }

    private func perform(
        _ action: (ChatAgentEntry, CanvasBoardState, WorkspaceSession) -> Void
    ) {
        guard let agent, let board, let session else { return }
        action(agent, board, session)
    }
}

/// The one other start: it does not continue the last conversation.
struct ChatNewConversationButton: View {
    let agent: ChatAgentEntry?
    let board: CanvasBoardState?
    let session: WorkspaceSession?

    var body: some View {
        Button(ChatAgentActions.newConversationTitle, systemImage: "plus.bubble") {
            guard let agent, let board, let session else { return }
            ChatAgentActions.start(agent, on: board, session: session, mode: .newConversation)
        }
        .disabled(!isEnabled)
        .help(
            "Start the agent in this terminal with a new conversation. The last one stays on this Mac."
        )
    }

    private var isEnabled: Bool {
        guard let agent, let board, let session else { return false }
        return ChatAgentActions.canStartNew(agent, on: board, session: session)
    }
}

/// The items of the Ensemble menu. They act on the open agent of the chat, or
/// on the one selected node of the board.
struct ChatAgentCommandItems: View {
    let board: CanvasBoardState?
    let viewMode: CanvasViewMode
    let session: WorkspaceSession?

    var body: some View {
        ChatAgentMenuItems(agent: openAgent, board: board, session: session)
    }

    private var openAgent: ChatAgentEntry? {
        guard let board, let session else { return nil }
        if viewMode == .board {
            guard board.selection.count == 1,
                let card = board.cards.first(where: { board.selection.contains($0.id) })
            else { return nil }
            return ChatBoardAgentDirectory().agent(card, on: board, session: session)
        }
        guard
            let agents = EnsembleChatServices.shared.directory?.agents(on: board, session: session)
        else { return nil }
        return EnsembleChatViewStates.shared.state(for: board).screen.openAgent(in: agents)
    }
}
