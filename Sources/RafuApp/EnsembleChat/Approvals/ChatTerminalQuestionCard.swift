import RafuCore
import SwiftUI

/// An agent that waits for an approval in its terminal, when Rafu has no request
/// that it can answer. So the card has no Allow and no Deny, and says why.
nonisolated struct ChatTerminalQuestion: Equatable, Sendable {
    let agentName: String
    let cli: ConductorCLIID
    /// The call that the question is probably about. Nil for Antigravity: with
    /// parallel calls it was the wrong one.
    var step: ChatStep?
    /// The words of the question, from the status of the program.
    var words: String?
    var sentence = AntigravityTerminalOnly.cannotCheck.sentence

    static let switchOffSentence =
        "To answer here, turn on \"Answers from Up next\" in Settings ▸ Agents ▸ Antigravity."

    /// The card of an agent that waits. `status` is the newest one of its
    /// terminal, and `answersOn` is the switch of Antigravity.
    static func make(
        agentName: String, cli: ConductorCLIID, status: AntigravityTerminalStatus?,
        answersOn: Bool, events: [ChatEvent], capabilities: ChatCapabilities?
    ) -> ChatTerminalQuestion {
        guard cli == .antigravity else {
            return ChatTerminalQuestion(
                agentName: agentName, cli: cli,
                step: openStep(in: events, capabilities: capabilities))
        }
        guard let status, status.app == .antigravity, status.isPermission else {
            return ChatTerminalQuestion(agentName: agentName, cli: cli)
        }
        let reason = AntigravityTerminalOnly(status: status)
        let message = status.messageIsExact ? status.message : nil
        let switchHelps =
            !answersOn && reason != .otherQuestion && AntigravityAnswerPolicy.allowsTwoSignals
        return ChatTerminalQuestion(
            agentName: agentName, cli: cli,
            words: message.map {
                AntigravityPermissionMatch.command(inStatusMessage: $0) ?? $0
            },
            sentence: switchHelps ? switchOffSentence : reason.sentence)
    }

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

extension ChatTerminalQuestion {
    /// The line under the title. Nil when Rafu does not know the question.
    var shownWords: String? {
        words ?? step.map { "\(ChatToolName.shown($0.toolName)) \($0.summary)" }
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
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let words = question.shownWords {
                // Outside text: never as Markdown.
                Text(verbatim: words)
                    .font(.rafu(11.5, design: .monospaced))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
            HStack(spacing: RafuMetrics.space2) {
                Text(question.sentence)
                    .font(.rafu(11.5))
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
