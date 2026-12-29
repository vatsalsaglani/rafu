import RafuCore
import SwiftUI

/// The motion of the replies. Pure values, from the prototype.
enum CanvasReplyMotion {
    static let shape = Animation.smooth(duration: 0.5)
    static let slipsShape = Animation.easeOut(duration: 0.24)
    static let text = Animation.easeOut(duration: 0.2).delay(0.06)
    static let icons = Animation.easeOut(duration: 0.2).delay(0.09)
    static let line = Animation.easeOut(duration: 0.2)
    static let reduced = Animation.linear(duration: 0.15)

    static func shape(_ mode: CanvasReplyMode) -> Animation { mode == .flow ? shape : slipsShape }
}

/// The replies of one agent: a slip, and the sheet that it becomes. It is one view
/// with one identity. Only its height, its radius and the opacity of its parts
/// change, so the text has its final layout before the motion starts.
struct CanvasReplyObject: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes

    let group: CanvasReplyGroup
    let agent: CanvasReplyAgent?
    let isOpen: Bool
    /// Nil when this object has no reading time.
    let time: CanvasReplyBoard.ReadingTime?
    /// The most height of the text.
    let limit: CGFloat
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    @State private var isHovering = false
    /// The same as `isOpen`, for the end of an animation.
    @State private var isSheet = false
    @State private var hasBody = false
    @State private var bodyHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var lineIsCut = false

    /// The text has this height at once, also while the object still grows.
    private var textHeight: CGFloat {
        if let lock = group.heightLock, lock > 0 { return min(lock, limit) }
        return min(contentHeight, limit)
    }

    private var level: RafuMotionLevel { motionLevel.limited(reduceMotion: reduceMotion) }

    private func animation(_ animation: Animation, reduced: Animation? = CanvasReplyMotion.reduced)
        -> Animation?
    {
        store.isInstant ? nil : level.once(animation, reduced: reduced)
    }

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: agent?.cli, mode: mode)
        let name = agent?.name ?? "Agent"
        let radius = CanvasReplyLayout.radius(mode, isOpen: isOpen)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        VStack(spacing: 0) {
            CanvasReplyHeader(
                group: group, name: name, cli: agent?.cli, isWorking: agent?.isWorking == true,
                isOpen: isOpen, tint: tint, radius: radius, lineIsCut: $lineIsCut, store: store)
            if hasBody {
                text(name, tint)
                    .frame(height: bodyHeight, alignment: .top)
                    .clipped()
                    .opacity(isOpen ? 1 : 0)
                    .animation(animation(CanvasReplyMotion.text), value: isOpen)
                    .accessibilityHidden(!isOpen)
            }
        }
        .background {
            CanvasReplySurface(
                tint: tint, mode: mode, radius: radius, motion: motion,
                showsLight: mode == .flow && level == .full && !store.isInstant
            )
            .animation(animation(CanvasReplyMotion.shape(mode), reduced: nil), value: isOpen)
        }
        .overlay {
            // Not `brightness`: that would draw the glass as a picture.
            if isHovering, !isOpen {
                shape.fill(.white.opacity(theme.isDark ? 0.05 : 0.25)).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let time, level == .full {
                CanvasReplyTimeLine(time: time, color: tint.agent.color)
                    .frame(height: 2)
                    .padding(.horizontal, 12)
                    .opacity(0.75)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(shape)
        .onHover {
            isHovering = $0
            store.pointer(isOn: $0, group.id)
        }
        .onDisappear { store.pointer(isOn: false, group.id) }
        .onChange(of: isOpen, initial: true) { _, isOpen in
            isSheet = isOpen
            if isOpen { hasBody = true }
            grow(to: isOpen ? textHeight : 0)
        }
        .onChange(of: textHeight) { _, height in
            if isOpen { grow(to: height) }
        }
        .onChange(of: measure, initial: true) { _, measure in
            store.perform(.measured(group.id, measure))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.items.count > 1 ? "Replies of \(name)" : "Reply of \(name)")
    }

    private var measure: CanvasReplyGroup.Measure {
        .init(
            height: isOpen ? textHeight : 0, scrolls: isOpen && contentHeight > textHeight + 2,
            isLineCut: lineIsCut)
    }

    /// A click during the motion turns it round from where it is.
    private func grow(to height: CGFloat) {
        guard bodyHeight != height || (height == 0 && hasBody) else { return }
        // With less motion the height changes at once, and the text fades.
        withAnimation(animation(CanvasReplyMotion.shape(mode), reduced: nil)) {
            bodyHeight = height
        } completion: {
            if !isSheet { hasBody = false }
        }
    }

    private func text(_ name: String, _ tint: CanvasReplyTint) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                    VStack(alignment: .leading, spacing: 6) {
                        if index > 0 {
                            HStack(spacing: 8) {
                                Text(item.time).font(.rafu(10.5))
                                    .foregroundStyle(tint.smallText.color)
                                theme.palette.borderSubtle.frame(height: 1)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Reply at \(item.time)")
                        }
                        ChatReplyRow(
                            text: item.text, isMarkdown: item.isMarkdown, name: name,
                            isSelectable: false,
                            size: max(13 * scale, sizes.reading.size(13, body: 13))
                        )
                    }
                }
            }
            .padding(EdgeInsets(top: 2, leading: 12, bottom: 10, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                contentHeight = $0
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentSize.height > $0.containerSize.height + 2
                && $0.contentOffset.y + $0.containerSize.height >= $0.contentSize.height - 3
        } action: { _, isAtEnd in
            if isAtEnd, isSheet { store.perform(.reachedEnd(group.id)) }
        }
        .frame(height: contentHeight == 0 ? limit : textHeight)
    }
}

// MARK: - The top row

/// The row of a slip, and the top row of the sheet. A click on it opens or closes
/// the object; the buttons are beside it.
private struct CanvasReplyHeader: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let group: CanvasReplyGroup
    let name: String
    let cli: ConductorCLIID?
    let isWorking: Bool
    let isOpen: Bool
    let tint: CanvasReplyTint
    let radius: CGFloat
    @Binding var lineIsCut: Bool
    let store: CanvasReplyStore

    @State private var lineWidth: CGFloat = 0
    @State private var lineRoom: CGFloat = 0

    private func animation(_ animation: Animation, reduced: Animation? = CanvasReplyMotion.reduced)
        -> Animation?
    {
        store.isInstant
            ? nil
            : motionLevel.limited(reduceMotion: reduceMotion).once(animation, reduced: reduced)
    }

    var body: some View {
        let last = group.items.last
        HStack(spacing: isOpen ? 6 : 0) {
            Button {
                store.perform(.toggle(group.id))
            } label: {
                HStack(spacing: 6) {
                    AgentIconView(cli: cli ?? .claudeCode, size: 14, tint: tint.agent.color)
                        .opacity(cli == nil ? 0 : 1)
                    Text(name).font(.rafu(12, weight: .semibold))
                        .foregroundStyle(tint.text.color)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if group.items.count > 1 {
                        CanvasReplyCount(count: group.items.count, color: tint.agent.color)
                    }
                    if isWorking {
                        AgentActivityGlyph(
                            status: .working, animates: false, size: 10,
                            tint: CanvasCardPalette.of(theme).state(.working))
                    }
                    line(last?.line ?? "")
                    Text(last?.time ?? "").font(.rafu(11)).monospacedDigit()
                        .foregroundStyle(tint.smallText.color)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.leading, 10)
                .padding(.trailing, isOpen ? 0 : 10)
                .rafuFrame(minHeight: CanvasReplyLayout.rowHeight)
                .contentShape(.rect)
            }
            .buttonStyle(CanvasReplyRowStyle(radius: radius))
            .accessibilityLabel(
                group.items.count > 1 ? "\(name), \(group.items.count) replies" : name
            )
            .accessibilityValue("\(last?.line ?? ""), \(last?.time ?? "")")
            .accessibilityHint(isOpen ? "Closes the reply" : "Shows all of the reply")
            .accessibilityActions { CanvasReplyActions(group: group, name: name, store: store) }
            CanvasReplyIcons(group: group, name: name, isOpen: isOpen, store: store)
        }
        .padding(.trailing, isOpen ? 6 : 0)
        .animation(animation(CanvasReplyMotion.shape, reduced: nil), value: isOpen)
        .onChange(of: !isOpen && lineWidth > lineRoom + 1, initial: true) { _, isCut in
            if !isOpen { lineIsCut = isCut }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.rafu(12))
            .foregroundStyle(tint.smallText.color)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                lineRoom = $0
            }
            .background(alignment: .leading) {
                // The width with no cut.
                Text(text).font(.rafu(12)).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        lineWidth = $0
                    }
            }
            .opacity(isOpen ? 0 : 1)
            .animation(animation(CanvasReplyMotion.line), value: isOpen)
    }
}

/// The buttons of an open object, in the order of the prototype.
private struct CanvasReplyIcons: View {
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @RafuScaled(22) private var side
    let group: CanvasReplyGroup
    let name: String
    let isOpen: Bool
    let store: CanvasReplyStore

    var body: some View {
        let id = group.id
        HStack(spacing: 0) {
            RafuIconButton(
                "Reply to \(name)", icon: "arrowshape.turn.up.left", tooltip: "Reply to \(name)",
                shortcut: "⌃⌘↩", size: 22, iconSize: 11
            ) { store.perform(.reply(id)) }
            RafuIconButton(
                "Show the card", icon: "scope", tooltip: "Show the card", shortcut: "⌃⌘O",
                size: 22, iconSize: 11
            ) { store.perform(.showCard(id)) }
            RafuIconButton(
                "Open in Chat", icon: "bubble.left", tooltip: "Open in Chat", shortcut: "⌃⌘⇧O",
                size: 22, iconSize: 11
            ) { store.perform(.openChat(id)) }
            CanvasReplyKeepButton(isKept: group.isPinned) { store.perform(.pin(id)) }
            RafuIconButton(
                "Dismiss", icon: "xmark", tooltip: "Dismiss", shortcut: "Esc", size: 22,
                iconSize: 10
            ) { store.perform(.dismiss(id)) }
        }
        .fixedSize()
        .frame(
            width: isOpen ? 5 * max(side, RafuIconButton.minimumHitSize) : 0, alignment: .leading
        )
        .clipped()
        .opacity(isOpen ? 1 : 0)
        .animation(
            store.isInstant
                ? nil
                : motionLevel.limited(reduceMotion: reduceMotion).once(
                    CanvasReplyMotion.icons, reduced: CanvasReplyMotion.reduced), value: isOpen
        )
        .disabled(!isOpen)
        .accessibilityHidden(!isOpen)
    }
}

/// Lit in the accent while the user keeps the replies.
private struct CanvasReplyKeepButton: View {
    @Environment(\.rafuTheme) private var theme
    let isKept: Bool
    let toggle: () -> Void

    var body: some View {
        RafuIconButton(
            "Keep on the board", icon: isKept ? "pin.fill" : "pin",
            tooltip: isKept ? "Do not keep" : "Keep on the board", shortcut: "⌃⌘P",
            isActive: isKept, size: 22, iconSize: 11, action: toggle
        )
        .overlay(alignment: .bottom) {
            if isKept {
                Capsule().fill(theme.palette.accent).frame(width: 10, height: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The actions of the buttons, for VoiceOver on a slip.
private struct CanvasReplyActions: View {
    let group: CanvasReplyGroup
    let name: String
    let store: CanvasReplyStore

    var body: some View {
        Button("Reply to \(name)") { store.perform(.reply(group.id)) }
        Button("Show the card") { store.perform(.showCard(group.id)) }
        Button("Open in Chat") { store.perform(.openChat(group.id)) }
        Button(group.isPinned ? "Do not keep" : "Keep on the board") {
            store.perform(.pin(group.id))
        }
        Button("Dismiss") { store.perform(.dismiss(group.id)) }
    }
}

/// A row that is a button. It shows the ring of the keyboard and nothing more.
struct CanvasReplyRowStyle: ButtonStyle {
    let radius: CGFloat
    var showsHover = false

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, radius: radius, showsHover: showsHover)
    }

    private struct Row: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false
        let configuration: Configuration
        let radius: CGFloat
        let showsHover: Bool

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .background {
                    if showsHover, isHovering { shape.fill(theme.palette.hover) }
                }
                .overlay {
                    if isFocused {
                        shape.strokeBorder(theme.palette.focusRing, lineWidth: 2)
                    }
                }
                .onHover { if showsHover { isHovering = $0 } }
        }
    }
}

struct CanvasReplyCount: View {
    @Environment(\.rafuTheme) private var theme
    let count: Int
    let color: Color

    var body: some View {
        Text("\(count)").font(.rafu(10, weight: .bold)).monospacedDigit()
            .foregroundStyle(theme.palette.editorBackground)
            .padding(.horizontal, 4)
            .rafuFrame(minWidth: 16)
            .rafuFrame(height: 16)
            .background(Capsule().fill(color))
            .fixedSize()
            .accessibilityHidden(true)
    }
}
