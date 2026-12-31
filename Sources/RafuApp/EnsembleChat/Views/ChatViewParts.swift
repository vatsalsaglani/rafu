import RafuCore
import SwiftUI

extension View {
    /// The font of a text in a view, with the line height of the design (1.4).
    func chatViewText(_ size: CGFloat = 12.5, weight: Font.Weight? = nil) -> some View {
        modifier(ChatViewTextStyle(size: size, weight: weight, design: nil, spacing: 0.2))
    }

    /// A path, an address or a time: the fixed-width font.
    func chatViewCode(_ size: CGFloat = 11.5, spacing: CGFloat = 0) -> some View {
        modifier(
            ChatViewTextStyle(size: size, weight: nil, design: .monospaced, spacing: spacing))
    }

    /// Up and Down go to the row before and after, as in a list of answers.
    func chatViewArrowKeys(_ move: @escaping (Int) -> Bool) -> some View {
        onKeyPress(.upArrow) { move(-1) ? .handled : .ignored }
            .onKeyPress(.downArrow) { move(1) ? .handled : .ignored }
    }
}

private struct ChatViewTextStyle: ViewModifier {
    @Environment(\.chatView) private var view
    let size: CGFloat
    let weight: Font.Weight?
    let design: Font.Design?
    /// The part of the size that a line gets above its own height, which is
    /// about 1.2 times the size.
    let spacing: CGFloat

    func body(content: Content) -> some View {
        let extra = size * spacing * view.scale
        content
            .font(.chatView(size, weight: weight, design: design))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2)
    }
}

/// The sign of a mark: a shape in its colour. The row that has it also has the
/// word of the mark for VoiceOver, so this is hidden there.
struct ChatViewMarkSign: View {
    /// Nil: a plain event of a timeline.
    let mark: ChatViewMark?
    let kind: ChatViewKind
    /// Beside a line of code, which has no extra height.
    var isTight = false
    @Environment(\.chatView) private var view

    var body: some View {
        sign
            .foregroundStyle(color.color)
            .frame(width: 14 * view.scale, height: 14 * view.scale)
            .padding(.vertical, isTight ? 0 : 1.75 * view.scale)
            .help(mark?.word(in: kind) ?? "")
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var sign: some View {
        switch (kind, mark) {
        case (.steps, .now), (.timeline, .now):
            ChatViewNowRing()
        case (.steps, .notYet), (.steps, nil), (.timeline, .notYet), (.timeline, nil):
            Circle().strokeBorder(lineWidth: 1.5 * view.scale)
                .frame(width: 7 * view.scale, height: 7 * view.scale)
        case (_, .changed):
            ChatViewIconImage(icon: .tilde, size: 12 * view.scale, lineWidth: 2)
        case (.files, .good):
            symbol("plus", 9.5)
        case (_, .good):
            symbol("checkmark", 9)
        case (_, .failed):
            symbol("xmark", 9)
        case (_, .attention):
            symbol("exclamationmark.triangle", 9.5)
        case (_, .now):
            symbol("play", 9)
        case (_, .notYet):
            symbol("minus", 9.5)
        case (_, nil):
            Color.clear
        }
    }

    private func symbol(_ name: String, _ size: CGFloat) -> some View {
        Image(systemName: name).font(.chatView(size, weight: .bold))
    }

    private var color: ChatTone {
        let ink = view.ink
        return switch (kind, mark) {
        case (.files, .notYet): ink.bad
        case (.steps, .notYet), (.timeline, .notYet), (_, nil): ink.strongLine
        case (_, .good): ink.good
        case (_, .failed): ink.bad
        case (_, .attention): ink.warning
        case (_, .now), (_, .changed): ink.info
        case (_, .notYet): ink.secondary
        }
    }
}

/// The step in work. A light ring goes out from it one time in a new view.
private struct ChatViewNowRing: View {
    @Environment(\.chatView) private var view

    var body: some View {
        let side = 10 * view.scale
        Circle().strokeBorder(lineWidth: 2 * view.scale)
            .frame(width: side, height: side)
            .background {
                Circle().fill(view.ink.info.color)
                    .scaleEffect(view.isGrown ? 2.4 : 1)
                    .opacity(view.isGrown ? 0 : 0.6)
                    .rafuAnimateOnce(ChatViewMotion.pulse, reduced: nil, value: view.isGrown)
            }
    }
}

/// A star for the row or the answer that the agent recommends.
struct ChatViewStar: View {
    @Environment(\.chatView) private var view

    var body: some View {
        Image(systemName: "star")
            .font(.chatView(9.5, weight: .bold))
            .foregroundStyle(view.ink.accent.color)
            .frame(width: 14 * view.scale, height: 14 * view.scale)
            .padding(.vertical, 1.75 * view.scale)
            .help("Recommended by \(view.agentName)")
            .accessibilityHidden(true)
    }
}

/// A short word in the head of a view.
struct ChatViewChip: View {
    enum Tone { case plain, good, bad, warning }

    let text: String
    var symbol: String?
    var tone = Tone.plain
    @Environment(\.chatView) private var view

    var body: some View {
        let ink = view.ink
        let color =
            switch tone {
            case .plain: ink.strongLine
            case .good: ink.good
            case .bad: ink.bad
            case .warning: ink.warning
            }
        let shape = Capsule(style: .circular)
        HStack(spacing: 3 * view.scale) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.chatView(8, weight: .bold))
                    .foregroundStyle(color.color)
            }
            Text(text)
                .font(.chatView(11, weight: .semibold).monospacedDigit())
                .foregroundStyle(ink.text.color)
        }
        .lineLimit(1)
        .padding(.horizontal, 6 * view.scale)
        .frame(height: 17 * view.scale)
        .background(shape.fill(ink.chipFill(color).color))
        .overlay(shape.strokeBorder(ink.chipBorder(color).color, lineWidth: ink.borderWidth))
        .fixedSize()
    }
}

/// A bar that grows from the left one time in a new view.
struct ChatViewBar: View {
    let part: Double
    let color: ChatTone
    let track: ChatTone
    let radius: CGFloat
    @Environment(\.chatView) private var view

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius * view.scale, style: .circular)
        shape.fill(track.color)
            .overlay {
                GeometryReader { proxy in
                    shape.fill(color.color)
                        .frame(width: view.isGrown ? proxy.size.width * part : 0)
                }
            }
            .clipShape(shape)
            .rafuAnimateOnce(ChatViewMotion.grow, reduced: nil, value: view.isGrown)
            .accessibilityHidden(true)
    }
}

/// Rows of cells below each other. The subviews come row after row.
struct ChatViewColumns: Layout {
    enum Column: Equatable {
        case fixed(CGFloat)
        /// As wide as its widest cell, up to a part (0 to 1) of the full width.
        case fit(min: CGFloat, part: CGFloat)
        /// Its part of what the other columns leave.
        case share(CGFloat)
    }

    let columns: [Column]
    var spacing: CGFloat = 0
    var rowSpacing: CGFloat = 0
    var alignment = VerticalAlignment.top

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(in: proposal.width, subviews: subviews)
        let heights = heights(widths: widths, subviews: subviews)
        return CGSize(
            width: widths.reduce(0, +) + spacing * CGFloat(columns.count - 1),
            height: heights.reduce(0, +) + rowSpacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let widths = widths(in: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in heights(widths: widths, subviews: subviews).enumerated() {
            var x = bounds.minX
            for (column, width) in widths.enumerated() {
                let isCentred = alignment == .center
                subviews[row * columns.count + column].place(
                    at: CGPoint(x: x, y: isCentred ? y + height / 2 : y),
                    anchor: isCentred ? .leading : .topLeading,
                    proposal: ProposedViewSize(width: width, height: height))
                x += width + spacing
            }
            y += height + rowSpacing
        }
    }

    private func ideal(_ column: Int, _ subviews: Subviews) -> CGFloat {
        stride(from: column, to: subviews.count, by: columns.count)
            .map { subviews[$0].sizeThatFits(.unspecified).width.rounded(.up) }.max() ?? 0
    }

    /// Whole points, so that the fills of two cells in a row have no gap.
    private func widths(in full: CGFloat?, subviews: Subviews) -> [CGFloat] {
        let full = full.flatMap { $0.isFinite ? $0 : nil }
        var widths = columns.indices.map { column -> CGFloat in
            switch columns[column] {
            case .fixed(let width): width
            case .fit(let least, let part):
                min(max(least, ideal(column, subviews)), full.map { $0 * part } ?? .infinity)
                    .rounded(.down)
            case .share: full == nil ? ideal(column, subviews) : 0
            }
        }
        guard let full else { return widths }
        var left = full - widths.reduce(0, +) - spacing * CGFloat(columns.count - 1)
        var parts = columns.reduce(0) { sum, column in
            if case .share(let part) = column { sum + part } else { sum }
        }
        for (index, column) in columns.enumerated() {
            guard case .share(let part) = column else { continue }
            widths[index] = max(0, (left * part / parts).rounded(.down))
            left -= widths[index]
            parts -= part
        }
        return widths
    }

    private func heights(widths: [CGFloat], subviews: Subviews) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: columns.count).map { start in
            columns.indices.map {
                subviews[start + $0]
                    .sizeThatFits(ProposedViewSize(width: widths[$0], height: nil)).height
            }.max() ?? 0
        }
    }
}

/// `wide` when at least `width` points are there, else `narrow`.
struct ChatViewWidthSwitch<Wide: View, Narrow: View>: View {
    let width: CGFloat
    @ViewBuilder let wide: Wide
    @ViewBuilder let narrow: Narrow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            wide.frame(minWidth: width, idealWidth: width, maxWidth: .infinity, alignment: .leading)
            narrow.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A row that the user can press: an answer, a link or a file.
struct ChatViewRowButtonStyle: ButtonStyle {
    /// Nil: no fill until the pointer is there.
    var fill: ChatTone?
    var border: ChatTone?
    var borderWidth: CGFloat = 1
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        Surface(style: self, isPressed: configuration.isPressed) { configuration.label }
    }

    struct Surface<Label: View>: View {
        let style: ChatViewRowButtonStyle
        var isPressed = false
        /// False for a row that is not a button.
        var isActive = true
        @ViewBuilder let label: Label
        @State private var isHovered = false
        @Environment(\.isFocused) private var isFocused
        @Environment(\.chatView) private var view
        @Environment(\.rafuTheme) private var theme
        @Environment(\.rafuReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(
                cornerRadius: style.radius * view.scale, style: .continuous)
            label
                .background {
                    let hover = isActive && (isHovered || isPressed)
                    if hover {
                        shape.fill(view.ink.hover.color)
                    } else if let fill = style.fill {
                        shape.fill(fill.color)
                    }
                }
                .overlay {
                    if isFocused, isActive {
                        shape.strokeBorder(theme.palette.focusRing, lineWidth: 2)
                            .allowsHitTesting(false)
                    } else if let border = style.border {
                        shape.strokeBorder(border.color, lineWidth: style.borderWidth)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(shape)
                .scaleEffect(isPressed && !reduceMotion ? 0.98 : 1)
                .rafuAnimateOnce(RafuMotion.pressRelease, reduced: nil, value: isPressed)
                .onHover { isHovered = $0 }
        }
    }
}
