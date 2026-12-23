import RafuCore
import SwiftUI

/// Why the chat cannot show the conversation, and what the user can do.
nonisolated struct ChatProblemText: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case connectClaudeCode
        case showTerminal
    }

    let message: String
    let action: Action

    /// Nil when there is nothing to tell. `program` is nil when the chat cannot
    /// read the sessions of the agent's program.
    static func notice(
        problem: ChatSourceProblem?, program: ChatProgram?, name: String
    ) -> ChatProblemText? {
        guard program != nil else {
            return ChatProblemText(
                message: "Rafu cannot read the replies of this program. They are in the terminal.",
                action: .showTerminal)
        }
        return switch problem {
        case nil: nil
        case .sessionNotFound:
            ChatProblemText(
                message: "Rafu did not find the session of \(name) yet. The terminal shows it.",
                action: .showTerminal)
        case .claudeCodeHooksNotConnected:
            ChatProblemText(
                message:
                    "Claude Code is not connected to Rafu, so this chat cannot find its session.",
                action: .connectClaudeCode)
        case .fileUnreadable:
            ChatProblemText(
                message: "Rafu cannot read the session file of \(name). The terminal still works.",
                action: .showTerminal)
        case .formatNotRecognized:
            ChatProblemText(
                message:
                    "Rafu does not know the session format of this program version. "
                    + "The terminal still works.",
                action: .showTerminal)
        }
    }
}

struct ChatProblemNotice: View {
    let notice: ChatProblemText
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            Image(systemName: "info.circle")
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(notice.message)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch notice.action {
            case .connectClaudeCode:
                Button("Connect…") {
                    AgentConnectNoticeStore.shared.requestConnect(.claudeCode, session: session)
                }
                .help("Open the setup of Claude Code in the Agents pane")
            case .showTerminal:
                Button("Show Terminal") { panel.item = .terminal(agent.id) }
                    .help("Show the terminal of \(agent.name)")
            }
        }
        .font(.system(size: 12.5))
        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        .padding(.horizontal, RafuMetrics.space3)
        .padding(.vertical, RafuMetrics.space2)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .chatColumnWidth()
        .padding(.vertical, RafuMetrics.space1)
        .accessibilityElement(children: .contain)
    }
}
