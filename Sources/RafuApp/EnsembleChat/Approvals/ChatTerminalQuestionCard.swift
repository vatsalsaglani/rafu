import RafuCore
import SwiftUI

/// An agent that waits for an approval in its terminal, when its program gave
/// Rafu the state and not the question (Antigravity, `run_command`). Rafu cannot
/// answer it, so the card has no Allow and no Deny.
nonisolated struct ChatTerminalQuestion: Equatable, Sendable {
    let agentName: String
    let cli: ConductorCLIID
    /// The call that the question is probably about.
    let step: ChatStep?

    /// The newest step, when it has no result. Nil for a program that records no
    /// results: there, an old step looks the same as an open one.
    static func openStep(in events: [ChatEvent], capabilities: ChatCapabilities?) -> ChatStep? {
        guard capabilities?.hasToolResults == .yes else { return nil }
        for event in events.reversed() {
            if case .step(let step) = event.kind { return step.result == nil ? step : nil }
        }
        return nil
    }
}

struct ChatTerminalQuestionCard: View {
    let question: ChatTerminalQuestion
    let openTerminal: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                ChatAgentMark(cli: question.cli, size: 15)
                Text("\(question.agentName) waits for your approval in its terminal.")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let step = question.step {
                // Outside text: never as Markdown.
                Text(verbatim: "\(ChatToolName.shown(step.toolName)) \(step.summary)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            HStack(spacing: RafuMetrics.space2) {
                Text("Rafu does not have the question, so you answer it there.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Open terminal", action: openTerminal)
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .help("Show the terminal of \(question.agentName)")
            }
        }
        .padding(RafuMetrics.space3)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .chatApprovalBorder()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(question.agentName) needs approval")
    }
}
