import RafuCore
import SwiftUI

/// The agents of the Ensemble in one row above the conversation, in place of
/// `ChatAgentRail` (Settings: "Agents in Ensemble chat", Top row).
struct ChatAgentTopRow: View {
    let agents: [ChatAgentEntry]
    let openCardID: CanvasCardID?
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let numbers = ChatAgentText.programNumbers(agents)
        HStack(spacing: 8) {
            Text(board.title)
                .font(.rafu(13, weight: .bold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .rafuFrame(maxWidth: 260, alignment: .leading)
                .fixedSize(horizontal: board.title.count < 24, vertical: false)
                .accessibilityAddTraits(.isHeader)
            Text(Self.count(agents.count))
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textMuted)
                .fixedSize()
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(agents) { agent in
                        ChatAgentTopButton(
                            agent: agent, number: numbers[agent.id],
                            isOpen: agent.id == openCardID,
                            conversation: model.conversations[agent.id], model: model,
                            panel: panel, board: board, session: session)
                    }
                    ChatAddAgentButton(board: board, session: session)
                        .overlay(alignment: .leading) {
                            Circle()
                                .strokeBorder(
                                    theme.palette.borderStrong,
                                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                                )
                                .rafuFrame(width: 26, height: 26)
                                .allowsHitTesting(false)
                        }
                }
                .padding(.horizontal, 8)
                .rafuFrame(height: 38)
            }
            .scrollIndicators(.never)
        }
        .padding(.leading, 14)
        .rafuFrame(height: 38)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents")
    }

    nonisolated static func count(_ agents: Int) -> String {
        agents == 1 ? "1 agent" : "\(agents) agents"
    }
}

private struct ChatAgentTopButton: View {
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
        let summary = ChatAgentText.summary(
            agent, unreadCount: unreadCount,
            work: conversation?.runningWork ?? AgentBackgroundWork(), namesProgram: false)
        let name = ChatAgentText.spokenName(agent)
        Button(name) { model.open(agent.id) }
            .buttonStyle(
                ChatAgentTopButtonStyle(
                    cli: agent.cli, isOpen: isOpen, status: agent.status,
                    unreadCount: unreadCount, number: number)
            )
            .contextMenu {
                ChatAgentRailMenu(
                    agent: agent, model: model, panel: panel, board: board, session: session)
            }
            .help(summary.isEmpty ? name : "\(name): \(summary)")
            .accessibilityValue(summary)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

private struct ChatAgentTopButtonStyle: ButtonStyle {
    let cli: ConductorCLIID
    let isOpen: Bool
    let status: AgentCardStatus?
    let unreadCount: Int
    let number: Int?

    func makeBody(configuration: Configuration) -> some View { StyleBody(style: self) }

    private struct StyleBody: View {
        let style: ChatAgentTopButtonStyle
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false

        var body: some View {
            let palette = theme.palette
            AgentIconView(
                cli: style.cli, size: 14,
                tint: style.isOpen || isHovering ? palette.textPrimary : palette.textSecondary
            )
            .accessibilityHidden(true)
            .rafuFrame(width: 26, height: 26)
            .background(
                style.isOpen ? palette.selection : isHovering ? palette.hover : .clear, in: .circle
            )
            .overlay {
                if style.isOpen {
                    Circle().strokeBorder(palette.borderStrong, lineWidth: 1.5)
                }
            }
            .overlay {
                if isFocused { Circle().stroke(palette.focusRing, lineWidth: 2).padding(-2) }
            }
            .overlay(alignment: .bottomTrailing) { state }
            .overlay(alignment: .bottomLeading) {
                if let number = style.number {
                    Text("\(number)")
                        .font(.rafu(9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.textSecondary)
                        .rafuFrame(width: 13, height: 13)
                        .background(palette.editorBackground, in: .circle)
                        .offset(x: -3, y: 3)
                }
            }
            .contentShape(.circle)
            .onHover { isHovering = $0 }
        }

        @ViewBuilder private var state: some View {
            if style.unreadCount > 0 {
                Text(style.unreadCount > 99 ? "99+" : "\(style.unreadCount)")
                    .font(.rafu(9, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.badgeInk.color)
                    .padding(.horizontal, 2)
                    .rafuFrame(minWidth: 13, minHeight: 13)
                    .background(theme.palette.warning, in: .capsule)
                    .offset(x: 3, y: 3)
            } else if let status = style.status {
                AgentActivityGlyph(status: status, size: 9, tint: theme.palette.textPrimary)
                    .rafuFrame(width: 13, height: 13)
                    .background(theme.palette.editorBackground, in: .circle)
                    .offset(x: 3, y: 3)
            }
        }
    }
}
