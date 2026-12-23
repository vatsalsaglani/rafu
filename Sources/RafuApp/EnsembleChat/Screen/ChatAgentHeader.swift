import RafuCore
import SwiftUI

/// Who the conversation is with, and the buttons for the panel.
struct ChatAgentHeader: View {
    let agent: ChatAgentEntry
    let usage: String?
    let panel: ChatPanelSelection
    let board: CanvasBoardState

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .center, spacing: RafuMetrics.space3) {
            AgentIconView(cli: agent.cli, size: 20)
                .foregroundStyle(theme.palette.textPrimary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space3) {
                    Text(agent.name)
                        .font(.system(size: 22, design: .serif))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    ChatAgentState(agent: agent)
                }
                Text(ChatAgentText.subtitle(agent, usage: usage))
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: RafuMetrics.space2)
            ChatPanelButtons(agent: agent, panel: panel, board: board)
        }
        .chatColumnWidth()
        .padding(.top, RafuMetrics.space4)
        .padding(.bottom, RafuMetrics.space2)
    }
}

/// The state as a glyph and a word.
private struct ChatAgentState: View {
    let agent: ChatAgentEntry
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let word = ChatAgentText.state(agent) {
            HStack(spacing: 5) {
                if let status = agent.status { AgentActivityGlyph(status: status) }
                Text(word)
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
        }
    }
}

private struct ChatPanelButtons: View {
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let board: CanvasBoardState

    var body: some View {
        HStack(spacing: RafuMetrics.space1) {
            button("Terminal of \(agent.name)", symbol: "terminal", item: .terminal(agent.id))
            button("Messages between agents", symbol: "arrow.left.arrow.right", item: .links)
            if let card = ChatPanelCards.newest(in: board.cards) {
                button("Cards of this Ensemble", symbol: "square.on.square", item: .card(card))
            }
        }
    }

    private func button(_ title: String, symbol: String, item: ChatPanelItem) -> some View {
        let isShown = panel.item.map { ChatPanelCards.isSameKind($0, item) } ?? false
        return Button(title, systemImage: symbol) {
            panel.item = isShown ? nil : item
        }
        .buttonStyle(RafuIconButtonStyle(isActive: isShown, size: 28, iconSize: 13))
        .help(isShown ? "Close the panel" : title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

nonisolated enum ChatPanelCards {
    /// The card that the Cards button opens. The panel has the list of the others.
    static func newest(in cards: [CanvasCard]) -> CanvasCardID? {
        cards.last { card in
            switch card.content {
            case .file, .image, .note, .web, .mermaid, .generatedView: true
            case .terminal, .shape, .stroke, .text, .frame, .serviceIcon: false
            }
        }?.id
    }

    /// The Cards button stands for each card. The Terminal button stands for
    /// the open agent only.
    static func isSameKind(_ shown: ChatPanelItem, _ item: ChatPanelItem) -> Bool {
        if case .card = shown, case .card = item { return true }
        return shown == item
    }
}
