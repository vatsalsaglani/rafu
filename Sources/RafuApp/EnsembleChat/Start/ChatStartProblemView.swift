import RafuCore
import SwiftUI

/// Says that a start did not work, in place of "No messages yet".
struct ChatStartProblemView: View {
    let message: String
    let instruction: String?
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.palette.textSecondary)
                    .accessibilityHidden(true)
                Text(message)
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let instruction {
                VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                    Text("Your first instruction. Copy it to send it again.")
                        .foregroundStyle(theme.palette.textMuted)
                    Text(instruction)
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(8)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, RafuMetrics.space3)
                .overlay(alignment: .leading) {
                    Rectangle().fill(theme.palette.borderSubtle).frame(width: 2)
                }
            }
            HStack(spacing: RafuMetrics.space2) {
                if agent.runState != .noTerminal {
                    Button("Show Terminal") { panel.item = .terminal(agent.id) }
                        .help("Show the terminal of \(agent.name)")
                }
                if ChatAgentActions.offersStart(agent) {
                    Button("Start again") {
                        ChatAgentActions.start(agent, on: board, session: session)
                    }
                    .disabled(!ChatAgentActions.canStart(agent))
                    .help(ChatAgentActions.startHelp(agent, on: board))
                }
                ChatNewConversationButton(agent: agent, board: board, session: session)
                    .labelStyle(.titleOnly)
            }
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        }
        .font(.system(size: 12.5))
        .padding(RafuMetrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .chatColumnWidth()
        .padding(.vertical, RafuMetrics.space1)
        .accessibilityElement(children: .contain)
    }
}
