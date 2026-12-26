import RafuCore
import SwiftUI

/// The agents of the Ensemble as icons: one flat list, in board order.
struct ChatAgentRail: View {
    let agents: [ChatAgentEntry]
    let openCardID: CanvasCardID?
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let numbers = ChatAgentText.programNumbers(agents)
        ScrollView {
            VStack(spacing: RafuMetrics.space4) {
                ForEach(agents) { agent in
                    ChatAgentRailButton(
                        agent: agent, number: numbers[agent.id], isOpen: agent.id == openCardID,
                        conversation: model.conversations[agent.id], model: model, panel: panel,
                        board: board, session: session)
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
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let unreadCount = isOpen ? 0 : conversation?.unreadCount ?? 0
        let subagentCount = conversation?.workingSubagentCount ?? 0
        let summary = ChatAgentText.summary(
            agent, unreadCount: unreadCount, workingSubagents: subagentCount)
        Button {
            model.open(agent.id)
        } label: {
            ChatAgentMark(cli: agent.cli, size: 17)
        }
        .buttonStyle(
            ChatAgentRailButtonStyle(
                cli: agent.cli, isOpen: isOpen, status: agent.status, unreadCount: unreadCount,
                number: number, subagentCount: subagentCount)
        )
        .contextMenu {
            ChatAgentRailMenu(
                agent: agent, model: model, panel: panel, board: board, session: session)
        }
        .help("\(agent.name): \(summary)")
        .accessibilityLabel(agent.name)
        .accessibilityValue(summary)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// The menu of an agent in the rail and in the top row.
struct ChatAgentRailMenu: View {
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        ChatAgentMenuItems(agent: agent, board: board, session: session)
        Divider()
        Button("Show Terminal") {
            // The panel shows the terminal of the open agent only.
            model.open(agent.id)
            panel.item = .terminal(agent.id)
        }
    }
}

private struct ChatAgentRailButtonStyle: ButtonStyle {
    let cli: ConductorCLIID
    let isOpen: Bool
    let status: AgentCardStatus?
    let unreadCount: Int
    let number: Int?
    let subagentCount: Int

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, style: self)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let style: ChatAgentRailButtonStyle

        @Environment(\.rafuTheme) private var theme
        @Environment(\.chatStyle) private var chat
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .frame(width: 32, height: 32)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(ring, lineWidth: style.isOpen ? 2 : 1))
                .overlay { ChatRailStateRing(status: style.status) }
                .overlay(alignment: .bottomTrailing) {
                    // The ring shows "Working". Each other state has its glyph.
                    if let status = style.status, status != .working {
                        AgentActivityGlyph(status: status, size: 9, tint: chat.statusMark(status))
                            .rafuFrame(width: 14, height: 14)
                            .background(Circle().fill(theme.palette.editorBackground))
                            .offset(x: 4, y: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if style.unreadCount > 0 {
                        ChatRailCount(count: style.unreadCount)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let number = style.number {
                        Text("\(number)")
                            .font(.rafu(9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(theme.palette.textSecondary)
                            .rafuFrame(width: 14, height: 14)
                            .background(Circle().fill(theme.palette.editorBackground))
                            .offset(x: -4, y: 3)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if style.subagentCount > 0 { ChatRailSubagentCount(count: style.subagentCount) }
                }
                .contentShape(Circle())
                .onHover { isHovering = $0 }
                .chatFade(on: style.status)
                .chatMotion(.easeOut(duration: 0.16), on: style.unreadCount > 0)
        }

        private var tint: Color { chat.tint(style.cli) }

        private var fill: Color {
            if chat.isFlat {
                return isHovering ? theme.palette.hover : theme.palette.elevatedBackground
            }
            let isStrong = style.isOpen || isHovering || configuration.isPressed
            return tint.opacity(isStrong ? 0.22 : ChatStyle.markFill)
        }

        private var ring: Color {
            if isFocused { return theme.palette.focusRing }
            return style.isOpen || chat.isFlat ? tint : tint.opacity(0.35)
        }
    }
}

/// The state around the mark: an arc that turns while the agent works, a whole
/// ring while it needs the user. The shape tells the two apart.
private struct ChatRailStateRing: View {
    let status: AgentCardStatus?
    @Environment(\.chatStyle) private var style

    var body: some View {
        Group {
            switch status {
            case .working:
                AgentActivityGlyph(
                    status: .working, size: 40, tint: style.statusMark(.working), lineWidth: 1.8)
            case .needsYou:
                Circle()
                    .strokeBorder(style.statusMark(status), lineWidth: 1.8)
                    .frame(width: 41, height: 41)
            default: EmptyView()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How many subagents of the agent work. The square and the mark tell it apart
/// from the round numbers.
private struct ChatRailSubagentCount: View {
    let count: Int
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        HStack(spacing: 1) {
            Image(systemName: "person.2.fill").font(.rafu(6))
            Text(count > 99 ? "99+" : "\(count)")
                .font(.rafu(9, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(theme.palette.textPrimary)
        .padding(.horizontal, 3)
        .rafuFrame(minHeight: 13)
        .background(shape.fill(theme.palette.editorBackground))
        .overlay(shape.strokeBorder(style.subagentDot))
        .fixedSize()
        .offset(x: -9, y: -4)
    }
}

/// How many new items an agent has.
private struct ChatRailCount: View {
    let count: Int
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.rafu(9, weight: .bold).monospacedDigit())
            .foregroundStyle(theme.palette.editorBackground)
            .padding(.horizontal, 4)
            .rafuFrame(minWidth: 14, minHeight: 14)
            .background(Capsule().fill(theme.palette.textPrimary))
            .overlay(Capsule().strokeBorder(theme.palette.editorBackground).padding(-1))
            .offset(x: 6, y: -4)
    }
}
