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
    /// The replies that the live preview read before it draws.
    var keptReplies: ChatReadReplyCache? = nil

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuSidebar) private var sidebar
    @State private var ownModel = ChatScreenModel()
    @State private var ownReplies = ChatReadReplyCache()

    /// What decides which conversations the screen needs.
    private struct Sources: Equatable {
        let terminals: [CanvasCardID: UUID?]
        let hasProvider: Bool
    }

    var body: some View {
        let model = keptModel ?? ownModel
        let agents = model.titled(services.directory?.agents(on: board, session: session) ?? [])
        let isTopRow = sidebar.chatAgents == .topRow
        // One layout, so that a change of the option keeps the conversation.
        let layout =
            isTopRow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            if isTopRow {
                ChatAgentTopRow(
                    agents: agents, openCardID: model.openAgent(in: agents)?.id, model: model,
                    panel: panel, board: board, session: session)
            } else {
                ChatAgentRail(
                    agents: agents, openCardID: model.openAgent(in: agents)?.id, model: model,
                    panel: panel, board: board, session: session)
            }
            if let agent = model.openAgent(in: agents) {
                VStack(spacing: 0) {
                    ChatConversationView(
                        agent: agent, agents: agents, conversation: model.conversations[agent.id],
                        model: model, panel: panel, board: board, session: session,
                        replyCache: keptReplies ?? ownReplies, sender: services.sender
                    )
                    .task(id: services.conversations != nil) {
                        services.conversations?.loadHistory(board: board.id, card: agent.id)
                    }
                    .task(id: agent.runState) {
                        await ChatAgentActions.prepareStart(agent, on: board)
                    }
                    .id(agent.id)
                    ChatDock(
                        agent: agent, agents: agents, model: model, panel: panel, board: board,
                        session: session, sender: services.sender, voice: services.voice)
                }
            } else {
                ChatEmptyStart(board: board, session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(alignment: .top) { ChatTopWash(cli: model.openAgent(in: agents)?.cli) }
        .background(theme.palette.editorBackground)
        .chatStyled()
        .focusedSceneValue(\.chatScreen, model)
        .onChange(of: model.openAgent(in: agents)?.id) { old, new in
            panel.media.release(window: panel.windowID)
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

/// A light of the open agent's colour at the top. It ends before the text.
private struct ChatTopWash: View {
    let cli: ConductorCLIID?
    @Environment(\.chatStyle) private var style

    var body: some View {
        if let cli, !style.isFlat {
            LinearGradient(
                colors: [style.tint(cli).opacity(ChatStyle.washFill), .clear], startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: ChatStyle.washHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
    let voice: VoiceSession?
    @Environment(\.rafuSidebar) private var sidebar

    /// Nil when nothing shows at the message field.
    private var work: ChatRunningWork? {
        guard sidebar.runningWork != .off, let work = model.runningWork[agent.id], !work.isEmpty
        else { return nil }
        return work
    }

    /// The sound that plays, when its row is out of view.
    private var away: ChatMediaAway? { panel.media.away }

    /// The agent asks something in its terminal. The card shows only when Rafu
    /// has no request with the text of the question.
    private var question: ChatTerminalQuestion? {
        guard agent.status == .needsYou(.approval) else { return nil }
        let conversation = model.conversations[agent.id]
        let controller = session.terminal.sessions.first { $0.id == agent.controllerID }
        return .make(
            agentName: agent.name, cli: agent.cli, status: controller?.antigravityStatus?.status,
            answersOn: AgentActivityStore.shared.antigravityAnswersEnabled,
            events: conversation?.events ?? [], capabilities: conversation?.capabilities)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if let controllerID = agent.controllerID {
                ChatApprovalBlock(
                    controllerID: controllerID, board: board, session: session, panel: panel,
                    agents: agents, question: question)
            }
            VStack(alignment: .leading, spacing: 5) {
                if let work {
                    ChatRunningWorkStrip(
                        work: work, agent: agent, model: model,
                        isOneLine: sidebar.runningWork == .line
                    )
                    .transition(.opacity.combined(with: .offset(y: 10)))
                }
                VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                    if let away, away.key.window == panel.windowID {
                        ChatMediaMiniBar(away: away, media: panel.media)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                    }
                    ChatComposer(
                        agents: agents, model: model, board: board, session: session,
                        sender: sender, voice: voice
                    )
                    .environment(
                        \.chatFieldExit,
                        ChatFieldExit { work != nil && model.enterRunningWork(of: agent.id) })
                }
            }
            .chatMotion(ChatRunningWorkMotion.rise, on: work == nil)
            .chatMotion(.easeOut(duration: 0.18), on: away == nil)
            .previewPart(.composer)
        }
        .chatRunningWork(
            events: model.conversations[agent.id]?.workEvents, card: agent.id, model: model
        )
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
