import RafuCore
import SwiftUI

extension EnvironmentValues {
    /// The text colour of `CompanionNoticeActions`. Nil: the one of the black notch.
    @Entry var companionNoticeInk: Color?
}

/// The buttons of a notice that Rafu itself opened, thus the user can act on it
/// here and not only in the terminal. The notch card, Up next, Chat, the
/// Review of an Ensemble card and the replies on the board show this one view.
struct CompanionNoticeActions: View {
    let controllerID: UUID
    let request: CanvasAgentRequest
    /// False just after the rows changed (`ApprovalClickGuard`).
    var allowsClick: () -> Bool = { true }
    let openTerminal: () -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.companionNoticeInk) private var ink

    nonisolated static func handles(_ request: CanvasAgentRequest) -> Bool {
        AntigravityMessageNudge.isMessageNotice(request)
            || CanvasLinkQuestion.isLinkQuestion(request)
    }

    var body: some View {
        if CanvasLinkQuestion.isLinkQuestion(request) { linkQuestion } else { messages }
    }

    /// The only place that answers `CanvasLinkQuestion`.
    private var linkQuestion: some View {
        HStack(spacing: RafuMetrics.space2) {
            Button(CanvasLinkQuestion.useNewTitle) { answer(useNew: true) }
                .help("The new session gets the messages. The old session stays out.")
            Button(CanvasLinkQuestion.keepTitle) { answer(useNew: false) }
                .help(
                    "Nothing changes. Rafu does not ask again until this terminal starts again.")
        }
    }

    private func answer(useNew: Bool) {
        guard allowsClick() else { return }
        CanvasLiveBridge.shared.answerLinkQuestion(
            controllerID: controllerID, key: request.key, useNew: useNew)
    }

    private var messages: some View {
        let nudge = AntigravityMessageNudge.current
        return VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                Button(AntigravityMessageNudge.deliverTitle) {
                    if allowsClick() { nudge.deliver(controllerID) }
                }
                .accessibilityLabel(nudge.deliverAccessibilityLabel(for: controllerID))
                Button(AntigravityMessageNudge.openTerminalTitle, action: openTerminal)
            }
            // For Grok Build it can come some seconds after the click.
            if let problem = nudge.deliverProblemText(for: controllerID) {
                Label {
                    Text("Not delivered. \(problem)").fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.palette.warning)
                }
                .font(.system(size: 11))
                .foregroundStyle(ink ?? NotchInk(theme: theme).primary)
            }
        }
    }
}
