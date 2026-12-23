import RafuCore
import SwiftUI

/// A message between this agent and another one.
struct ChatPeerRow: View {
    let message: ChatPeerMessage
    let date: Date?
    /// Nil when no agent, or more than one, has the name.
    let peer: ChatAgentEntry?
    let model: ChatScreenModel
    let panel: ChatPanelSelection

    @Environment(\.rafuTheme) private var theme

    private var isSent: Bool { message.direction == .sent }
    private var isHeld: Bool { message.state == .held }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isSent ? "arrow.up.right" : "arrow.down.left")
                    .accessibilityHidden(true)
                Text(isSent ? "Sent to" : "Received from")
                if let peer {
                    AgentIconView(cli: peer.cli, size: 13).accessibilityHidden(true)
                }
                Text(message.peerName).foregroundStyle(theme.palette.textPrimary)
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
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .foregroundStyle(theme.palette.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isHeld {
                HStack(spacing: RafuMetrics.space2) {
                    Label("Held. The link is paused.", systemImage: "pause.fill")
                        .foregroundStyle(theme.palette.warning)
                    Button("Show Links") { panel.item = .links }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help("Show the links between agents, where you can resume this one")
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(theme.palette.textMuted)
        .padding(.horizontal, RafuMetrics.space3)
        .padding(.vertical, RafuMetrics.space2)
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .strokeBorder(
                    theme.palette.borderSubtle, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .padding(.trailing, 100)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(isSent ? "Message sent to" : "Message from") \(message.peerName)"
                + (isHeld ? ", held" : ", delivered"))
    }
}
