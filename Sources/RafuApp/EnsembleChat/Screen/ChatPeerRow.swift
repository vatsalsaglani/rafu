import RafuCore
import SwiftUI

/// A message between this agent and another one.
struct ChatPeerRow: View {
    let message: ChatPeerMessage
    let date: Date?
    /// Nil when no agent, or more than one, has the name.
    let peer: ChatAgentEntry?
    /// The agent of this chat.
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    let panel: ChatPanelSelection

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.chatStyle) private var style

    private var isSent: Bool { message.direction == .sent }
    private var isHeld: Bool { message.state == .held }
    /// "Waits for Reviewer": the agent that gets the message.
    private var target: String { isSent ? name : agent.name }
    private var name: String { ChatAgentText.peerName(message.peerName, peer: peer) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isSent ? "arrow.up.right" : "arrow.down.left")
                    .foregroundStyle(style.tint(peer?.cli))
                    .accessibilityHidden(true)
                Text(isSent ? "Sent to" : "Received from")
                if let peer { ChatAgentMark(cli: peer.cli, size: 13) }
                Text(name).fontWeight(.medium).foregroundStyle(theme.palette.textPrimary)
                if let date { ChatTime(date: date) }
                Spacer(minLength: 0)
                if let peer {
                    Button("Open the chat with \(peer.name)", systemImage: "bubble.left") {
                        model.open(peer.id)
                    }
                    .buttonStyle(RafuIconButtonStyle(size: 22, iconSize: 11))
                    .help("Open the chat with \(peer.name)")
                }
            }
            Text(message.text)
                .font(.rafuReading(13.5, body: 13.5))
                .lineSpacing(3)
                .foregroundStyle(theme.palette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isHeld {
                HStack(spacing: RafuMetrics.space2) {
                    ChatTag(text: "Waits for \(target)", symbol: "hourglass", tone: .warning)
                    Text("It starts, or the link is paused.")
                        .foregroundStyle(theme.palette.textSecondary)
                    Button("Show Links") { panel.item = .links }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .rafuKeepsWidth()
                        .help("Show the links between agents, where you can resume this one")
                }
            }
        }
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textMuted)
        .padding(.leading, RafuMetrics.space3 + 3)
        .padding(.trailing, RafuMetrics.space3)
        .padding(.vertical, RafuMetrics.space2)
        .background(style.fill(style.tint(peer?.cli), ChatStyle.cardFill))
        .overlay(alignment: .leading) { style.tint(peer?.cli).frame(width: 3) }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                style.tint(peer?.cli).opacity(style.isFlat ? 1 : 0.35), lineWidth: style.lineWidth
            )
            .allowsHitTesting(false)
        )
        // Larger text needs the space more than the message shape does.
        .padding(.trailing, typeScale > 1 ? 56 : 100)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(isSent ? "Message sent to" : "Message from") \(name)"
                + (isHeld ? ", waits for \(target)" : ", delivered"))
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
    }
}
