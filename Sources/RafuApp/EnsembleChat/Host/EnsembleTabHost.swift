import SwiftUI

/// The content of an Ensemble tab: its board, or its chat.
struct EnsembleTabHost: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    var store: CanvasViewModeStore = .ensemble
    var services: EnsembleChatServices = .shared

    var body: some View {
        let mode = EnsembleViewSwitching.mode(for: board.id, in: store)
        let state = EnsembleChatViewStates.shared.state(for: board)
        Group {
            switch mode {
            case .board:
                // It lets go of its live content when it goes (`hide(owner:)`).
                WorkspaceCanvasView(board: board, session: session)
                    // A card is revealed only when the board has its size.
                    .onChange(of: board.visibleSize.width > 0, initial: true) { _, hasSize in
                        guard hasSize, let card = state.pendingReveal else { return }
                        state.pendingReveal = nil
                        board.revealCard(card)
                    }
            case .chat:
                EnsembleChatLayout(
                    board: board, session: session, store: store, services: services,
                    state: state)
            }
        }
        .environment(\.ensembleViewModes, store)
        .onAppear { EnsembleViewSwitching.keep(board.id, in: store) }
    }
}

/// The bar, then the conversation and the side panel. The panel stays at one
/// place in the view tree, so that its terminal is not made again.
private struct EnsembleChatLayout: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    let store: CanvasViewModeStore
    let services: EnsembleChatServices
    let state: EnsembleChatViewState

    var body: some View {
        let panel = state.panel
        VStack(spacing: 0) {
            EnsembleChatBar(board: board, session: session, panel: panel)
            Divider()
            HStack(spacing: 0) {
                if EnsembleChatLayoutRules.showsConversation(
                    item: panel.item, isFullSize: panel.isFullSize)
                {
                    EnsembleChatScreen(
                        board: board, session: session, panel: panel, services: services,
                        keptModel: state.screen
                    )
                    .opensChatLinks(on: board, session: session, view: .chat)
                    .environment(\.chatAskAboutFile) { state.ask(aboutFile: $0) }
                    .frame(
                        minWidth: EnsembleChatLayoutRules.conversationMinimumWidth,
                        maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
                }
                EnsembleChatPanel(board: board, session: session, selection: panel)
                    .environment(\.chatShowOnBoard) { card in
                        EnsembleViewSwitching.showOnBoard(
                            card, of: board, in: store, state: state)
                    }
                    .environment(\.chatAskAboutFrame) { state.ask(aboutFrame: $0) }
                    .environment(\.chatAskAboutFile) { state.ask(aboutFile: $0) }
            }
            .frame(
                minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                alignment: .topLeading
            )
            .clipped()
            .contentShape(.rect)
            .overlay(alignment: .bottom) { ChatReplyNoticeView(actions: state.actions) }
        }
        .frame(
            minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top
        )
        .rafuDeckFill(theme.palette.editorBackground, .deck)
        .onAppear { services.installOnce() }
        // Another tab, the board, or a closed window: nothing plays with no control.
        .onDisappear { panel.media.release(window: panel.windowID) }
        .background(
            ChatMediaWindowWatcher { panel.media.release(window: panel.windowID) }
        )
        // A card that leaves the board lets go of its terminal and web page.
        // The board view does this while it shows.
        .onChange(of: board.changeStamp) { _, _ in
            session.canvasResources[board.id]?.prune()
            ChatStartRecords.shared.prune(board)
            ChatAgentSettingsStore.shared.prune(board)
        }
    }
}

extension EnsembleViewSwitching {
    /// "Show on the Board", from the side panel of the chat.
    static func showOnBoard(
        _ card: CanvasCardID, of board: CanvasBoardState, in store: CanvasViewModeStore,
        state: EnsembleChatViewState
    ) {
        state.pendingReveal = card
        set(.board, for: board, in: store)
        board.select([card])
    }
}
