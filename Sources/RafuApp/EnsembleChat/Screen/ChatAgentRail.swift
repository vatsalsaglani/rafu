import RafuCore
import SwiftUI

/// The agents of the Ensemble as icons: one flat list, in board order.
struct ChatAgentRail: View {
    let agents: [ChatAgentEntry]
    let openCardID: CanvasCardID?
    let model: ChatScreenModel
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let numbers = ChatAgentText.programNumbers(agents)
        ScrollView {
            VStack(spacing: RafuMetrics.space3) {
                ForEach(agents) { agent in
                    ChatAgentRailButton(
                        agent: agent, number: numbers[agent.id], isOpen: agent.id == openCardID,
                        conversation: model.conversations[agent.id], model: model)
                }
                ChatAddAgentButton(board: board, session: session)
            }
            .padding(.vertical, RafuMetrics.space3)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .frame(width: 52)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents")
    }
}

private struct ChatAgentRailButton: View {
    let agent: ChatAgentEntry
    let number: Int?
    let isOpen: Bool
    let conversation: (any ChatConversationViewing)?
    let model: ChatScreenModel

    var body: some View {
        let unreadCount = isOpen ? 0 : conversation?.unreadCount ?? 0
        let summary = ChatAgentText.summary(agent, unreadCount: unreadCount)
        Button {
            model.open(agent.id)
        } label: {
            AgentIconView(cli: agent.cli, size: 16)
        }
        .buttonStyle(
            ChatAgentRailButtonStyle(
                isOpen: isOpen, status: agent.status, unreadCount: unreadCount, number: number)
        )
        .help("\(agent.name): \(summary)")
        .accessibilityLabel(agent.name)
        .accessibilityValue(summary)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

private struct ChatAgentRailButtonStyle: ButtonStyle {
    let isOpen: Bool
    let status: AgentCardStatus?
    let unreadCount: Int
    let number: Int?

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, style: self)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let style: ChatAgentRailButtonStyle

        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(
                    style.isOpen || isHovering
                        ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .frame(width: 32, height: 32)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(ring, lineWidth: style.isOpen ? 1.5 : 1))
                .overlay(alignment: .bottomTrailing) {
                    if let status = style.status {
                        AgentActivityGlyph(status: status, size: 8)
                            .frame(width: 14, height: 14)
                            .background(Circle().fill(theme.palette.editorBackground))
                            .offset(x: 4, y: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if style.unreadCount > 0 { ChatRailCount(count: style.unreadCount) }
                }
                .overlay(alignment: .bottomLeading) {
                    if let number = style.number {
                        Text("\(number)")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.palette.textSecondary)
                            .frame(width: 14, height: 14)
                            .background(Circle().fill(theme.palette.editorBackground))
                            .offset(x: -4, y: 3)
                    }
                }
                .contentShape(Circle())
                .onHover { isHovering = $0 }
        }

        private var fill: Color {
            if style.isOpen || configuration.isPressed { return theme.palette.selection }
            return isHovering ? theme.palette.hover : theme.palette.elevatedBackground
        }

        private var ring: Color {
            if isFocused { return theme.palette.focusRing }
            return style.isOpen ? theme.palette.textPrimary : theme.palette.borderSubtle
        }
    }
}

/// How many new items an agent has.
private struct ChatRailCount: View {
    let count: Int
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.system(size: 9, weight: .bold).monospacedDigit())
            .foregroundStyle(theme.palette.editorBackground)
            .padding(.horizontal, 4)
            .frame(minWidth: 14, minHeight: 14)
            .background(Capsule().fill(theme.palette.textPrimary))
            .offset(x: 6, y: -4)
    }
}
