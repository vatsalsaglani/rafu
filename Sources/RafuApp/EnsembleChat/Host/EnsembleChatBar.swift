import SwiftUI

/// The bar of the chat: the view switch at the same place as on the board,
/// the Ensemble's name, Agent control, Add and the side panel. It has no
/// drawing tools.
struct EnsembleChatBar: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    let panel: ChatPanelSelection

    var body: some View {
        HStack(spacing: 8) {
            EnsembleViewSwitch(board: board)
            Text(board.title)
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            CanvasAgentControlItem(board: board)
            ChatAddAgentButton(board: board, session: session)
            panelButton
        }
        .padding(.horizontal, 12)
        .rafuFrame(height: CanvasBarLayout.height)
        // The tab's context menu and the Ensemble menu list recents. The
        // board's bar loads them, and it is not there in Chat.
        .task { await session.prepareCanvasLibrary() }
    }

    private var panelButton: some View {
        let title = panel.item == nil ? "Show Side Panel" : "Hide Side Panel"
        return Button {
            panel.item = EnsembleChatLayoutRules.toggledPanelItem(
                panel.item, cards: panel.cardsWithTab(board.cards))
            if panel.item == nil { panel.isFullSize = false }
        } label: {
            Label(title, systemImage: "sidebar.right")
        }
        .buttonStyle(RafuIconButtonStyle(isActive: panel.item != nil, size: 24, iconSize: 13))
        .help(title)
        .accessibilityLabel(title)
    }
}
