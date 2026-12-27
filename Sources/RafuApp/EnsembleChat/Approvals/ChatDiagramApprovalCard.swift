import RafuCore
import SwiftUI

/// The question of `diagram_build`, in the words that the chat uses for it. The
/// title of a frame comes from the board (`CanvasAgentActions.nameFrame`).
struct ChatDiagramApprovalCard: View {
    let approval: CanvasAgentApproval
    /// The agent that asks. Nil when the chat does not have it.
    let agent: ChatAgentEntry?
    /// The frame has a diagram already.
    let addsToDiagram: Bool
    let moreCount: Int
    let choose: (CanvasAgentApprovalChoice) -> Void

    @Environment(\.rafuTheme) private var theme

    /// The least width of a text. The window takes its minimum size from its
    /// content, and a text with no width is one letter wide and very tall.
    private static let textWidth: CGFloat = 160

    private var name: String { agent?.name ?? approval.agentName }

    var body: some View {
        let question = Self.question(approval.call, name: name, addsToDiagram: addsToDiagram)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RafuMetrics.space2) {
                if let agent { ChatAgentMark(cli: agent.cli, size: 13) }
                Text(verbatim: question)
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: Self.textWidth, alignment: .leading)
                Spacer(minLength: 0)
                if moreCount > 0 {
                    Text("\(moreCount) more after this")
                        .font(.rafu(11.5))
                        .foregroundStyle(theme.palette.textMuted)
                        .rafuKeepsWidth()
                }
            }
            .padding(.horizontal, RafuMetrics.space3)
            .padding(.vertical, RafuMetrics.space2)
            theme.palette.borderSubtle.frame(height: RafuMetrics.hairline)
            VStack(alignment: .leading, spacing: RafuMetrics.space3) {
                Text(Self.detail(approval.call))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: Self.textWidth, alignment: .leading)
                RafuRowOrTwoLines {
                    Text("Agent control is Ask, so Rafu waits for you.").rafuLineLimit(1)
                } trailing: {
                    HStack(spacing: RafuMetrics.space2) {
                        Button("Deny") { choose(.deny) }
                            .buttonStyle(RafuSecondaryButtonStyle())
                            .help("Refuse this diagram")
                        Button("Approve") { choose(.once) }
                            .buttonStyle(RafuProminentButtonStyle())
                            .help("Allow this diagram one time")
                    }
                    .rafuKeepsWidth()
                }
            }
            .foregroundStyle(theme.palette.textSecondary)
            .padding(RafuMetrics.space3)
        }
        .font(.rafu(13.5))
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .chatApprovalBorder()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question)
    }

    /// `Claude asks to build a diagram in the frame “Message flow”`
    static func question(_ call: CanvasAgentToolCall, name: String, addsToDiagram: Bool)
        -> String
    {
        if call.frameID != nil {
            let action = addsToDiagram ? "add to the diagram in" : "build a diagram in"
            // With no title Rafu did not find the frame, and it does not ask then.
            return "\(name) asks to \(action) the frame “\(call.frameTitle ?? "")”"
        }
        // This title is new, so it can only come from the request.
        if let title = call.diagram?.frame {
            return
                "\(name) asks to build a diagram in a new frame “\(ChatFrameLine.plainTitle(title))”"
        }
        return "\(name) asks to build a diagram on the board"
    }

    /// `4 nodes and 4 arrows. Agents make diagrams. They do not draw by hand.`
    static func detail(_ call: CanvasAgentToolCall) -> String {
        let counts = ChatFrameResultText.counts(
            nodes: call.diagram?.nodes.count ?? 0, links: call.diagram?.edges.count ?? 0,
            joined: " and ")
        return "\(counts). Agents make diagrams. They do not draw by hand."
    }
}
