import RafuCore
import SwiftUI

/// A change to the board that an agent asked for. The same question as in the
/// Agent control panel.
struct ChatBoardApprovalCard: View {
    let approval: CanvasAgentApproval
    /// How many other changes wait behind this one.
    let moreCount: Int
    let choose: (CanvasAgentApprovalChoice) -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                Text(approval.agentName).fontWeight(.semibold)
                Text("asks: \(approval.call.tool.actionTitle)")
                Spacer(minLength: 0)
                if moreCount > 0 {
                    Text("\(moreCount) more after this")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.palette.textMuted)
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
            // Outside text: shown whole and never as Markdown.
            if !approval.summary.isEmpty {
                ChatApprovalScroll {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(approval.summary.enumerated()), id: \.offset) { line in
                            Text(verbatim: line.element)
                        }
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                }
            }
            HStack(spacing: RafuMetrics.space2) {
                Spacer(minLength: 0)
                Button("Deny") { choose(.deny) }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .help("Refuse this change")
                Button("Approve") { choose(.once) }
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .help("Allow this change one time")
            }
        }
        .padding(RafuMetrics.space3)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .chatApprovalBorder()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(approval.agentName) asks: \(approval.call.tool.actionTitle)")
    }
}

@MainActor
enum ChatBoardApprovalAnswer {
    /// Answers only a question that still waits on this board.
    @discardableResult
    static func send(
        _ choice: CanvasAgentApprovalChoice, to id: UUID, on board: CanvasID,
        center: CanvasAgentCenter = .shared
    ) -> Bool {
        guard center.approvals(for: board).contains(where: { $0.id == id }) else { return false }
        center.decide(id, choice)
        return true
    }
}
