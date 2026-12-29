import RafuCore
import SwiftUI

/// The messages between two agents: one quiet slip with the newest line. A click
/// shows the messages, and nothing else does. It has no colour of an agent on its
/// edge, no light and no line of time, so that a reply stays the louder one.
struct CanvasReplyPairObject: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.rafuReduceMotion) private var reduceMotion

    let pair: CanvasReplyPair
    let agents: [CanvasCardID: CanvasReplyAgent]
    let isOpen: Bool
    /// The most height of the messages.
    let limit: CGFloat
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: nil, edge: .pair, mode: mode)
        let radius = CanvasReplyLayout.radius(mode, isOpen: isOpen)
        VStack(spacing: 0) {
            if let last = pair.messages.last { header(last, tint, radius) }
            if isOpen { messages(tint) }
        }
        .background {
            CanvasReplySurface(tint: tint, edge: .pair, mode: mode, radius: radius, motion: motion)
        }
        .animation(
            store.isInstant
                ? nil
                : motionLevel.limited(reduceMotion: reduceMotion).once(
                    CanvasReplyMotion.shape(mode), reduced: CanvasReplyMotion.reduced),
            value: isOpen
        )
        .contentShape(.rect(cornerRadius: radius))
        .onHover { store.pointer(isOn: $0, pair.id) }
        .onDisappear { store.pointer(isOn: false, pair.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Messages between agents")
    }

    private func header(
        _ last: CanvasReplyMessage, _ tint: CanvasReplyTint, _ radius: CGFloat
    ) -> some View {
        let title = last.ends.title(agents)
        return HStack(spacing: 0) {
            Button {
                store.perform(.toggle(pair.id))
            } label: {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        mark(last.from)
                        Image(systemName: "arrow.right").font(.rafu(8, weight: .semibold))
                        mark(last.to)
                    }
                    Text(title).font(.rafu(11, weight: .medium))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if pair.count > 1 {
                        Text("\(pair.count)").font(.rafu(10, weight: .medium)).monospacedDigit()
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(tint.text.color.opacity(0.08)))
                            .fixedSize()
                    }
                    Text(isOpen ? "" : last.line).font(.rafu(11))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(last.time).font(.rafu(10.5)).monospacedDigit().fixedSize()
                }
                .foregroundStyle(tint.smallText.color)
                .padding(.horizontal, 10)
                .rafuFrame(minHeight: CanvasReplyLayout.pairRowHeight)
                .contentShape(.rect)
            }
            .buttonStyle(CanvasReplyRowStyle(radius: radius))
            .accessibilityLabel(pair.count > 1 ? "\(title), \(pair.count) messages" : title)
            .accessibilityValue("\(last.line), \(last.time)")
            .accessibilityHint(isOpen ? "Hides the messages" : "Shows the messages")
            .accessibilityAction(named: "Dismiss") { store.perform(.dismiss(pair.id)) }
            if isOpen {
                RafuIconButton(
                    "Dismiss", icon: "xmark", tooltip: "Dismiss", size: 22, iconSize: 10
                ) { store.perform(.dismiss(pair.id)) }
                .padding(.trailing, 6)
            }
        }
    }

    private func messages(_ tint: CanvasReplyTint) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if pair.count > pair.messages.count {
                    Text("The newest \(pair.messages.count) of \(pair.count)").font(.rafu(10.5))
                        .foregroundStyle(tint.smallText.color)
                }
                ForEach(pair.messages) { message in
                    CanvasReplyPeerRow(
                        from: agents[message.from]?.cli, to: agents[message.to]?.cli, isSent: true,
                        line: message.line, time: message.time, tint: tint,
                        label: message.ends.title(agents))
                }
            }
            .padding(EdgeInsets(top: 2, leading: 10, bottom: 10, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                contentHeight = $0
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.bottom)
        .frame(height: min(contentHeight, limit), alignment: .top)
        .clipped()
    }

    @ViewBuilder
    private func mark(_ card: CanvasCardID) -> some View {
        if let cli = agents[card]?.cli {
            AgentIconView(
                cli: cli, size: 12,
                tint: CanvasReplyTint.of(theme, agent: cli, mode: mode).agent.color)
        }
    }
}
