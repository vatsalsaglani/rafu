import RafuCore
import SwiftUI

/// The buttons of a notice that Rafu itself opened, thus the user can act on it
/// here and not only in the terminal. The notch card, Up next, Chat and the
/// Review of an Ensemble card show this one view.
struct CompanionNoticeActions: View {
    let controllerID: UUID
    /// False just after the rows changed (`ApprovalClickGuard`).
    var allowsClick: () -> Bool = { true }
    let openTerminal: () -> Void

    @Environment(\.rafuTheme) private var theme

    nonisolated static func handles(_ request: CanvasAgentRequest) -> Bool {
        AntigravityMessageNudge.isMessageNotice(request)
    }

    var body: some View {
        let nudge = AntigravityMessageNudge.current
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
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
                .foregroundStyle(NotchInk(theme: theme).primary)
            }
        }
    }
}
