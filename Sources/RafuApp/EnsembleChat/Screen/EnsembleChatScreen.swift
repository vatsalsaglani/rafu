import RafuCore
import SwiftUI

/// The conversation screen of an Ensemble: the agent rail, and the
/// conversation of the open agent with its composer.
struct EnsembleChatScreen: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let panel: ChatPanelSelection
    var services: EnsembleChatServices = .shared
    /// The host's model, so that the draft stays when this view goes.
    var keptModel: ChatScreenModel? = nil

    @Environment(\.rafuTheme) private var theme
    @State private var ownModel = ChatScreenModel()

    /// What decides which conversations the screen needs.
    private struct Sources: Equatable {
        let terminals: [CanvasCardID: UUID?]
        let hasProvider: Bool
    }

    var body: some View {
        let model = keptModel ?? ownModel
        let agents = services.directory?.agents(on: board, session: session) ?? []
        HStack(spacing: 0) {
            ChatAgentRail(
                agents: agents, openCardID: model.openAgent(in: agents)?.id, model: model,
                board: board, session: session)
            if let agent = model.openAgent(in: agents) {
                VStack(spacing: 0) {
                    ChatConversationView(
                        agent: agent, agents: agents, conversation: model.conversations[agent.id],
                        model: model, panel: panel, board: board, session: session
                    )
                    .id(agent.id)
                    ChatDock(
                        agent: agent, agents: agents, model: model, panel: panel, board: board,
                        session: session, sender: services.sender)
                }
            } else {
                ChatEmptyStart(board: board, session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.editorBackground)
        .onChange(of: model.openAgent(in: agents)?.id) { old, new in
            let item = ChatPanelFollow.item(panel.item, from: old, to: new)
            if item != panel.item { panel.item = item }
        }
        .onChange(
            of: Sources(
                terminals: Dictionary(
                    agents.map { ($0.id, $0.controllerID) }, uniquingKeysWith: { first, _ in first }
                ),
                hasProvider: services.conversations != nil),
            initial: true
        ) {
            model.updateConversations(
                agents: agents, board: board.id, provider: services.conversations)
        }
    }
}

/// A terminal in the side panel is the terminal of the open agent.
nonisolated enum ChatPanelFollow {
    /// The panel item after the open agent changed from `old` to `new`.
    static func item(_ shown: ChatPanelItem?, from old: CanvasCardID?, to new: CanvasCardID?)
        -> ChatPanelItem?
    {
        guard old != nil, let new, case .terminal = shown else { return shown }
        return .terminal(new)
    }
}

/// The part below the conversation: an approval request, then the composer.
private struct ChatDock: View {
    let agent: ChatAgentEntry
    let agents: [ChatAgentEntry]
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession
    let sender: (any ChatMessageSending)?

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if let controllerID = agent.controllerID {
                ChatApprovalBlock(
                    controllerID: controllerID, board: board, session: session, panel: panel)
            }
            ChatComposer(
                agents: agents, model: model, board: board, session: session, sender: sender)
        }
        .chatColumnWidth()
        .padding(.top, RafuMetrics.space1)
        .padding(.bottom, RafuMetrics.space3)
    }
}

extension View {
    /// The reading width of the chat, in the middle of the space it gets.
    func chatColumnWidth() -> some View {
        frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
    }
}
