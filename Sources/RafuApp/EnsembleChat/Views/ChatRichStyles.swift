import JSONRenderCharts
import JSONRenderCore
import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

extension View {
    /// The look of the standard components in a rich view, from the design of the
    /// chat. The components that have no style here use the theme below.
    func chatRichStyles() -> some View {
        jrStackStyle(ChatRichStackStyle())
            .jrGridStyle(ChatRichGridStyle())
            .jrCardStyle(ChatRichCardStyle())
            .jrHeadingStyle(ChatRichHeadingStyle())
            .jrTextStyle(ChatRichTextStyle())
            .jrBadgeStyle(ChatRichBadgeStyle())
            .jrAlertStyle(ChatRichAlertStyle())
            .jrProgressStyle(ChatRichProgressStyle())
            .jrTabsStyle(ChatRichTabsStyle())
            .jrButtonGroupStyle(ChatRichButtonGroupStyle())
            .jrTableStyle(ChatRichTableStyle())
            .jrButtonStyle(ChatRichButtonStyle())
            .jrLinkStyle(ChatRichLinkStyle())
            .jrRadioStyle(ChatRichRadioStyle())
            .jrSelectStyle(ChatRichSelectStyle())
            .jrSwitchStyle(ChatRichSwitchStyle())
            .jrCheckboxStyle(ChatRichCheckboxStyle())
            .jrInputStyle(ChatRichInputStyle())
            .jrTextareaStyle(ChatRichTextareaStyle())
            .jrToggleStyle(ChatRichToggleButtonStyle())
            .jrToggleGroupStyle(ChatRichToggleGroupStyle())
            .jrDropdownMenuStyle(ChatRichMenuStyle())
            .jrSliderStyle(ChatRichSliderStyle())
            .jrCollapsibleStyle(ChatRichCollapsibleStyle())
            .jrChartStyle(ChatRichChartStyle(), for: ChatRichChartStyle.kinds)
    }
}

/// The theme of the package for the parts with no style of the chat, for example
/// the charts.
@MainActor
enum ChatRichThemeCache {
    private struct Key: Hashable {
        let ink: ChatViewInk.Key
        let size: AppearanceReadingTextSize
    }
    private static var themes: [Key: JSONRenderTheme] = [:]

    static func theme(
        for rafuTheme: RafuTheme, ink key: ChatViewInk.Key, size: AppearanceReadingTextSize
    ) -> JSONRenderTheme {
        let key = Key(ink: key, size: size)
        if let theme = themes[key] { return theme }
        let palette = rafuTheme.palette
        let ink = ChatViewInkCache.ink(key.ink)
        func font(_ points: CGFloat, _ weight: Font.Weight? = nil, _ design: Font.Design? = nil)
            -> Font
        {
            RafuFont.chatView(points, weight: weight, design: design)
                .resolved(scale: 1, reading: size)
        }
        var theme = GeneratedViewThemeCache.theme(for: rafuTheme)
        theme.color.surface = ink.surface.color
        theme.color.surfaceRaised = ink.control.color
        theme.color.text = ink.text.color
        theme.color.textSecondary = ink.secondary.color
        theme.color.textMuted = ink.secondary.color
        theme.color.hairline = ink.line.color
        theme.color.good = ink.good.color
        theme.color.warning = ink.warning.color
        theme.color.critical = ink.bad.color
        theme.color.info = ink.info.color
        theme.type.caption = font(11.5)
        theme.type.footnote = font(11.5)
        theme.type.body = font(12.5)
        theme.type.bodyEmphasis = font(12.5, .semibold)
        theme.type.title = font(13.5, .semibold)
        theme.type.display = font(22, .semibold)
        theme.type.mono = font(11.5, nil, .monospaced)
        theme.space.s2 = 6
        let scale = size.size(1, body: ChatViewMetrics.replyText)
        theme.radius = RadiusScale(control: 6, field: 6 * scale, card: 8)
        theme.charts.axisFont = font(10).monospacedDigit()
        theme.charts.gridline = ink.line.color
        theme.charts.barCornerRadius = 2.5
        theme.charts.categorical =
            [palette.accent]
            + theme.charts.categorical.filter {
                !isNear($0, palette.accent, isDark: rafuTheme.isDark)
            }
        if themes.count >= 48 { themes.removeAll() }
        themes[key] = theme
        return theme
    }

    /// The accent of a theme can look the same as a colour of the package. Two
    /// series beside each other then look as one.
    private static func isNear(_ first: Color, _ second: Color, isDark: Bool) -> Bool {
        var parts: [[CGFloat]] = []
        NSAppearance(named: isDark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            parts = [first, second].compactMap { NSColor($0).usingColorSpace(.sRGB) }
                .map { [$0.redComponent, $0.greenComponent, $0.blueComponent] }
        }
        guard parts.count == 2 else { return false }
        return zip(parts[0], parts[1]).reduce(0) { $0 + pow($1.0 - $1.1, 2) } < 0.09
    }
}

// MARK: Layout

private struct ChatRichStackStyle: JRStackStyle {
    func makeBody(configuration: JRStackStyleConfiguration) -> some View {
        Stack(configuration: configuration)
    }

    private struct Stack: View {
        let configuration: JRStackStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            // The steps of the package are 0, 6, 10, 16 and 20 points.
            let spacing = (configuration.spacing == 16 ? 14 : configuration.spacing) * view.scale
            if configuration.axis == .vertical {
                VStack(alignment: alignment, spacing: spacing) { configuration.content }
                    .frame(
                        maxWidth: .infinity,
                        alignment: Alignment(horizontal: alignment, vertical: .top))
            } else {
                ChatRichRowLayout(
                    spacing: spacing, least: 110 * view.scale, align: configuration.align,
                    justify: configuration.justify, wraps: configuration.wrap
                ) { configuration.content }
            }
        }

        private var alignment: HorizontalAlignment {
            switch configuration.align {
            case .start, .stretch: .leading
            case .center: .center
            case .end: .trailing
            }
        }
    }
}

/// How a part stands in a row with centred parts.
nonisolated enum ChatRichRowPart: LayoutValueKey {
    /// `top` for a key figure: its label and its number share the lines of the
    /// others, also when only one of them has a change below it.
    case centred, top
    static let defaultValue = ChatRichRowPart.centred
}

/// Parts beside each other. A part that can grow, for example a card, gets an
/// equal part of the free width, and a badge or a button keeps its own size.
struct ChatRichRowLayout: Layout {
    let spacing: CGFloat
    /// The smallest width of a part that can grow.
    let least: CGFloat
    var align = JRStackAlign.start
    var justify = JRStackJustify.start
    var wraps = true

    private struct Line {
        var items: [(index: Int, width: CGFloat)] = []
        var height: CGFloat = 0
        var width: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(width: proposal.width, subviews: subviews)
        let used = lines.map(\.width).max() ?? 0
        let full = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(
            width: justify == .start ? used : max(used, full ?? 0),
            height: lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, lines.count - 1)))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for line in lines(width: bounds.width, subviews: subviews) {
            let free = max(0, bounds.width - line.width)
            var gap = spacing
            var x = bounds.minX
            switch justify {
            case .start: break
            case .center: x += free / 2
            case .end: x += free
            case .between:
                if line.items.count > 1 { gap += free / CGFloat(line.items.count - 1) }
            case .around:
                let part = free / CGFloat(line.items.count)
                x += part / 2
                gap += part
            }
            for item in line.items {
                let subview = subviews[item.index]
                let height = subview.sizeThatFits(.init(width: item.width, height: nil)).height
                let offset: CGFloat =
                    switch align {
                    case .start, .stretch: 0
                    case .center:
                        subview[ChatRichRowPart.self] == .top ? 0 : (line.height - height) / 2
                    case .end: line.height - height
                    }
                subview.place(
                    at: CGPoint(x: x, y: y + offset), anchor: .topLeading,
                    proposal: ProposedViewSize(
                        width: item.width, height: align == .stretch ? line.height : height))
                x += item.width + gap
            }
            y += line.height + spacing
        }
    }

    private func lines(width: CGFloat?, subviews: Subviews) -> [Line] {
        let full = width ?? .infinity
        var result: [Line] = []
        var open: [(index: Int, width: CGFloat, grows: Bool)] = []
        var used: CGFloat = 0
        func close() {
            guard !open.isEmpty else { return }
            let growing = open.count { $0.grows }
            let fixed = open.reduce(0) { $0 + ($1.grows ? 0 : $1.width) }
            let free = full - fixed - spacing * CGFloat(open.count - 1)
            var line = Line()
            for item in open {
                let width =
                    item.grows && full.isFinite
                    ? max(0, (free / CGFloat(growing)).rounded(.down)) : item.width
                line.items.append((item.index, width))
                line.height = max(
                    line.height,
                    subviews[item.index].sizeThatFits(.init(width: width, height: nil)).height)
                line.width += width
            }
            line.width += spacing * CGFloat(open.count - 1)
            result.append(line)
            open = []
            used = 0
        }
        for index in subviews.indices {
            let ideal = subviews[index].sizeThatFits(.unspecified).width.rounded(.up)
            let grows =
                full.isFinite
                && subviews[index].sizeThatFits(.init(width: full, height: nil)).width > ideal + 1
            let need = grows ? min(least, full) : min(ideal, full)
            if wraps, !open.isEmpty, used + spacing + need > full { close() }
            used += (open.isEmpty ? 0 : spacing) + need
            open.append((index, grows ? max(ideal, least) : need, grows))
        }
        close()
        return result
    }
}

private struct ChatRichGridStyle: JRGridStyle {
    func makeBody(configuration: JRGridStyleConfiguration) -> some View {
        Grid(configuration: configuration)
    }

    private struct Grid: View {
        let configuration: JRGridStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            let spacing = configuration.spacing == 16 ? 14 : configuration.spacing
            ChatRichGridLayout(
                columns: configuration.columns, spacing: spacing * view.scale, scale: view.scale
            ) { configuration.content }
        }
    }
}

/// Equal columns, and rows in which all parts have one height. A narrow place
/// gets two columns, and a very narrow one gets one.
struct ChatRichGridLayout: Layout {
    let columns: Int
    let spacing: CGFloat
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 470 * scale
        let heights = heights(width: width, subviews: subviews)
        return CGSize(
            width: width,
            height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let count = count(in: bounds.width)
        let column = cell(in: bounds.width)
        var y = bounds.minY
        for (row, height) in heights(width: bounds.width, subviews: subviews).enumerated() {
            for index in row * count..<min(subviews.count, (row + 1) * count) {
                subviews[index].place(
                    at: CGPoint(
                        x: bounds.minX + CGFloat(index - row * count) * (column + spacing), y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: column, height: height))
            }
            y += height + spacing
        }
    }

    func count(in width: CGFloat) -> Int {
        width <= 230 * scale ? 1 : min(columns, width <= 470 * scale ? 2 : 6)
    }

    private func cell(in width: CGFloat) -> CGFloat {
        let count = CGFloat(count(in: width))
        return max(0, (width - spacing * (count - 1)) / count)
    }

    private func heights(width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let count = count(in: width)
        let proposal = ProposedViewSize(width: cell(in: width), height: nil)
        return stride(from: 0, to: subviews.count, by: count).map { start in
            subviews[start..<min(subviews.count, start + count)]
                .map { $0.sizeThatFits(proposal).height }.max() ?? 0
        }
    }
}

private struct ChatRichCardStyle: JRCardStyle {
    func makeBody(configuration: JRCardStyleConfiguration) -> some View {
        Card(configuration: configuration)
    }

    private struct Card: View {
        let configuration: JRCardStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            let ink = view.ink
            let s = view.scale
            let shape = RoundedRectangle(cornerRadius: 8 * s, style: .continuous)
            let isPlain = configuration.variant == .plain
            VStack(alignment: .leading, spacing: 10 * s) {
                if configuration.title != nil || configuration.description != nil {
                    VStack(alignment: .leading, spacing: 2 * s) {
                        if let title = configuration.title {
                            title.chatViewText(weight: .semibold)
                                .foregroundStyle(ink.text.color)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if let description = configuration.description {
                            description.chatViewText(11.5).foregroundStyle(ink.secondary.color)
                        }
                    }
                }
                if let header = configuration.header { header }
                if configuration.hasContent { configuration.content }
                if let footer = configuration.footer {
                    HStack(spacing: 6 * s) { footer }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.vertical, isPlain ? 0 : 8 * s)
            .padding(.horizontal, isPlain ? 0 : 10 * s)
            .frame(
                maxWidth: configuration.maxWidth.points.map { $0 * s } ?? .infinity,
                maxHeight: .infinity, alignment: .topLeading
            )
            .background {
                switch configuration.variant {
                case .plain: EmptyView()
                case .outlined: shape.fill(ink.cardFill)
                case .elevated: shape.fill(ink.control.color)
                }
            }
            .overlay {
                if !isPlain {
                    shape.strokeBorder(ink.line.color, lineWidth: ink.borderWidth)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: configuration.centered ? .center : .leading)
        }
    }
}

// MARK: Words

private struct ChatRichHeadingStyle: JRHeadingStyle {
    func makeBody(configuration: JRHeadingStyleConfiguration) -> some View {
        let size: CGFloat =
            switch configuration.level {
            case .h1: 17
            case .h2: 15
            case .h3: 13.5
            case .h4: 12.5
            }
        Text(configuration.text)
            .chatViewText(size, weight: .semibold)
            .foregroundStyle(configuration.theme.color.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChatRichTextStyle: JRTextStyle {
    func makeBody(configuration: JRTextStyleConfiguration) -> some View {
        let color = configuration.theme.color
        let text = Text(configuration.text)
        Group {
            switch configuration.variant {
            case .body: text.chatViewText().foregroundStyle(color.text)
            case .caption, .muted: text.chatViewText(11.5).foregroundStyle(color.textSecondary)
            case .lead: text.chatViewText(14).foregroundStyle(color.text)
            case .code: text.chatViewCode(spacing: 0.3).foregroundStyle(color.text)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ChatRichBadgeStyle: JRBadgeStyle {
    func makeBody(configuration: JRBadgeStyleConfiguration) -> some View {
        switch configuration.variant {
        case .good: ChatViewChip(text: configuration.text, symbol: "checkmark", tone: .good)
        case .warning:
            ChatViewChip(
                text: configuration.text, symbol: "exclamationmark.triangle", tone: .warning)
        case .critical, .destructive:
            ChatViewChip(text: configuration.text, symbol: "xmark", tone: .bad)
        case .default, .secondary, .outline: ChatViewChip(text: configuration.text)
        }
    }
}

private struct ChatRichAlertStyle: JRAlertStyle {
    func makeBody(configuration: JRAlertStyleConfiguration) -> some View {
        Alert(configuration: configuration)
    }

    private struct Alert: View {
        let configuration: JRAlertStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            let ink = view.ink
            let s = view.scale
            let (symbol, tone) =
                switch configuration.type {
                case .info: ("info.circle", ink.info)
                case .success: ("checkmark", ink.good)
                case .warning: ("exclamationmark.triangle", ink.warning)
                case .error: ("xmark", ink.bad)
                }
            let shape = RoundedRectangle(cornerRadius: 8 * s, style: .continuous)
            HStack(alignment: .top, spacing: 8 * s) {
                Image(systemName: symbol)
                    .font(.chatView(11.5, weight: .medium))
                    .foregroundStyle(tone.color)
                    .frame(width: 13 * s, height: 13 * s)
                    .padding(.top, 2 * s)
                VStack(alignment: .leading, spacing: 0) {
                    Text(configuration.title)
                        .chatViewText(weight: .semibold).foregroundStyle(ink.text.color)
                    if let message = configuration.message, !message.isEmpty {
                        Text(message).chatViewText().foregroundStyle(ink.secondary.color)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 7 * s)
            .padding(.horizontal, 10 * s)
            .background(shape.fill(ink.isFlat ? .clear : tone.color.opacity(0.09)))
            .overlay {
                shape.strokeBorder(
                    ink.surface.mixed(with: tone, ink.isFlat ? 1 : 0.45).color,
                    lineWidth: ink.borderWidth
                )
                .allowsHitTesting(false)
            }
        }
    }
}

private struct ChatRichProgressStyle: JRProgressStyle {
    func makeBody(configuration: JRProgressStyleConfiguration) -> some View {
        Progress(configuration: configuration)
    }

    private struct Progress: View {
        let configuration: JRProgressStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            let part = configuration.total > 0 ? configuration.value / configuration.total : 0
            VStack(alignment: .leading, spacing: 4 * view.scale) {
                HStack(spacing: 8 * view.scale) {
                    Text(configuration.label ?? "")
                    Spacer(minLength: 0)
                    Text("\(Int((part * 100).rounded()))%").fixedSize()
                }
                .chatViewText(11.5)
                .monospacedDigit()
                .foregroundStyle(view.ink.secondary.color)
                ChatViewBar(
                    part: part, color: view.ink.accent, track: view.ink.track, radius: 3
                )
                .frame(height: 5 * view.scale)
                .rafuAnimateOnce(ChatViewMotion.grow, reduced: nil, value: part)
            }
        }
    }
}

private struct ChatRichLinkStyle: JRLinkStyle {
    func makeBody(configuration: JRLinkStyleConfiguration) -> some View {
        Button(action: configuration.press) {
            Text(configuration.label)
                .underline()
                .chatViewText()
                .foregroundStyle(configuration.theme.color.info)
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(.plain)
        // The full address, so that a label cannot hide where it goes.
        .help(configuration.href)
    }
}

// MARK: Tabs and buttons

private struct ChatRichTabsStyle: JRTabsStyle {
    func makeBody(configuration: JRTabsStyleConfiguration) -> some View {
        Tabs(configuration: configuration)
    }

    private struct Tabs: View {
        let configuration: JRTabsStyleConfiguration
        @Environment(\.chatView) private var view

        var body: some View {
            let s = view.scale
            VStack(alignment: .leading, spacing: 10 * s) {
                if configuration.variant == .segmented {
                    ChatRichSegments(
                        items: configuration.tabs, name: "Tabs", fills: true,
                        isSelected: { configuration.selection.wrappedValue == $0 },
                        select: { configuration.selection.wrappedValue = $0 })
                } else {
                    ViewThatFits(in: .horizontal) {
                        bar
                        ScrollView(.horizontal, showsIndicators: false) { bar }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) {
                        view.ink.line.color.frame(height: 1).allowsHitTesting(false)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Tabs")
                }
                if configuration.hasContent { configuration.content }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var bar: some View {
            HStack(spacing: 2 * view.scale) {
                ForEach(configuration.tabs) { tab in
                    ChatRichTab(
                        label: tab.label,
                        isSelected: configuration.selection.wrappedValue == tab.value
                    ) { configuration.selection.wrappedValue = tab.value }
                }
            }
            // The first word starts at the left edge of the view.
            .padding(.horizontal, -ChatRichTab.inset * view.scale)
        }
    }
}

private struct ChatRichTab: View {
    let label: String
    let isSelected: Bool
    let press: () -> Void
    @State private var isHovered = false
    @Environment(\.chatView) private var view
    @Environment(\.rafuTheme) private var theme

    /// Beside the word, for the pointer and the focus ring.
    static let inset: CGFloat = 8

    var body: some View {
        let s = view.scale
        let ink = view.ink
        Button(action: press) {
            // The bold width stays reserved, so the tabs do not move at a press.
            Text(label).chatViewText(weight: .semibold).hidden()
                .overlay {
                    Text(label)
                        .chatViewText(weight: isSelected ? .semibold : nil)
                        .foregroundStyle((isSelected || isHovered ? ink.text : ink.secondary).color)
                        .fixedSize()
                }
                .lineLimit(1)
                .padding(
                    EdgeInsets(
                        top: 4 * s, leading: Self.inset * s, bottom: 6 * s,
                        trailing: Self.inset * s)
                )
                .overlay(alignment: .bottom) {
                    if isSelected {
                        UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                            .fill(theme.palette.accent)
                            .frame(height: 2)
                            .padding(.horizontal, Self.inset * s)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(ChatRichFocusStyle(radius: 5))
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A plain button with the focus ring of the chat.
struct ChatRichFocusStyle: ButtonStyle {
    var radius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        Ring(radius: radius) { configuration.label }
    }

    private struct Ring<Label: View>: View {
        let radius: CGFloat
        @ViewBuilder let label: Label
        @Environment(\.isFocused) private var isFocused
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            label.overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(theme.palette.focusRing, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct ChatRichButtonGroupStyle: JRButtonGroupStyle {
    func makeBody(configuration: JRButtonGroupStyleConfiguration) -> some View {
        ChatRichSegments(
            items: configuration.buttons, name: "Options",
            isSelected: { configuration.selection.wrappedValue == $0 },
            select: { configuration.selection.wrappedValue = $0 })
    }
}

private struct ChatRichToggleGroupStyle: JRToggleGroupStyle {
    func makeBody(configuration: JRToggleGroupStyleConfiguration) -> some View {
        ChatRichSegments(
            items: configuration.items, name: "Options",
            isSelected: { configuration.selection.wrappedValue.contains($0) },
            select: { value in
                switch configuration.type {
                case .single: configuration.selection.wrappedValue = [value]
                case .multiple:
                    configuration.selection.wrappedValue.formSymmetricDifference([value])
                }
            })
    }
}

/// Buttons in one box, of which one is on.
private struct ChatRichSegments: View {
    let items: [JRTabItem]
    let name: String
    /// The box ends at the right edge of the view.
    var fills = false
    let isSelected: (String) -> Bool
    let select: (String) -> Void
    @Environment(\.chatView) private var view

    var body: some View {
        let s = view.scale
        let ink = view.ink
        let shape = RoundedRectangle(cornerRadius: 7 * s, style: .continuous)
        ChatRichSegmentLayout(spacing: 2 * s, fills: fills) {
            ForEach(items) { item in
                let isOn = isSelected(item.value)
                let part = RoundedRectangle(cornerRadius: 5 * s, style: .continuous)
                Button {
                    select(item.value)
                } label: {
                    // The bold width stays reserved, so the parts do not move at a press.
                    Text(item.label).font(.chatView(12, weight: .semibold)).hidden()
                        .overlay {
                            Text(item.label)
                                .font(.chatView(12, weight: isOn ? .semibold : nil))
                                .foregroundStyle((isOn ? ink.text : ink.secondary).color)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10 * s)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22 * s)
                        .background {
                            if isOn { part.fill(ink.controlOn.color) }
                        }
                        .overlay {
                            if isOn, ink.isFlat { part.strokeBorder(ink.strongLine.color) }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(ChatRichFocusStyle(radius: 5 * s))
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2 * s)
        .background(shape.fill(ink.control.color))
        .overlay {
            shape.strokeBorder(ink.controlLine.color, lineWidth: ink.borderWidth)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Parts beside each other, on more lines when they do not fit. With `fills`, the
/// free width of a line goes to its parts in equal shares.
struct ChatRichSegmentLayout: Layout {
    let spacing: CGFloat
    let fills: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let full = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let lines = lines(in: full, subviews: subviews)
        let used = lines.map { width(of: $0) }.max() ?? 0
        let height = height(subviews)
        return CGSize(
            width: used,
            height: CGFloat(lines.count) * (height + spacing) - spacing)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let height = height(subviews)
        var y = bounds.minY
        var index = 0
        // The width of the size above can be a small part of a point too narrow.
        for line in lines(in: bounds.width + 0.5, subviews: subviews) {
            var x = bounds.minX
            for width in line {
                subviews[index].place(
                    at: CGPoint(x: x, y: y), proposal: .init(width: width, height: height))
                x += width + spacing
                index += 1
            }
            y += height + spacing
        }
    }

    private func height(_ subviews: Subviews) -> CGFloat {
        subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    }

    private func width(of line: [CGFloat]) -> CGFloat {
        line.reduce(0, +) + spacing * CGFloat(max(0, line.count - 1))
    }

    private func lines(in full: CGFloat?, subviews: Subviews) -> [[CGFloat]] {
        let full = full ?? .infinity
        var lines: [[CGFloat]] = [[]]
        for subview in subviews {
            let width = min(subview.sizeThatFits(.unspecified).width.rounded(.up), full)
            if let line = lines.last, !line.isEmpty,
                self.width(of: line) + spacing + width > full
            {
                lines.append([])
            }
            lines[lines.count - 1].append(width)
        }
        guard fills, full.isFinite else { return lines }
        return lines.map { line in
            let share = (full - width(of: line)) / CGFloat(max(1, line.count))
            return line.map { $0 + share }
        }
    }
}

private struct ChatRichButtonStyle: JRButtonStyle {
    func makeBody(configuration: JRButtonStyleConfiguration) -> some View {
        ChatRichButton(configuration: configuration)
    }
}

/// Never the default button of the window: Return stays with the message field.
private struct ChatRichButton: View {
    let configuration: JRButtonStyleConfiguration
    @State private var isHovered = false
    @Environment(\.chatView) private var view
    @Environment(\.chatRich) private var rich
    @Environment(\.controlSize) private var controlSize
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let s = view.scale
        let ink = view.ink
        let isDraft =
            rich.model?.view.spec.original.elements[rich.element]
            .map(ChatRichSpec.makesDraft) ?? false
        let isMissing = isDraft && !rich.canDraft && !rich.isLocked
        let isDisabled = configuration.isDisabled || isMissing || isDraft && rich.isLocked
        let isSmall = controlSize == .small || controlSize == .mini
        let shape = RoundedRectangle(cornerRadius: 7 * s, style: .continuous)
        let isPrimary = configuration.variant == .primary
        Button(action: configuration.press) {
            HStack(spacing: 6 * s) {
                if isDraft {
                    ChatViewIconImage(icon: .toField, size: 12 * s, lineWidth: 1.8)
                } else if let icon = configuration.icon {
                    Image(systemName: icon).font(.chatView(11, weight: .medium))
                }
                Text(configuration.label)
                    .font(.chatView(isSmall ? 11.5 : 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(color(isDisabled: isDisabled, isPrimary: isPrimary))
            .padding(
                .horizontal, configuration.variant == .plain ? 6 * s : isSmall ? 8 * s : 12 * s
            )
            .frame(height: (isSmall ? 21 : 26) * s)
            .background {
                if isDisabled {
                    shape.fill(ink.hover.color)
                } else if isPrimary {
                    shape.fill(theme.palette.accent).brightness(isHovered ? 0.05 : 0)
                } else if isHovered {
                    shape.fill(ink.hover.color)
                }
            }
            .overlay {
                if !isDisabled, !isPrimary, configuration.variant != .plain {
                    shape.strokeBorder(ink.strongLine.color, lineWidth: ink.borderWidth)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(ChatRichFocusStyle(radius: 7))
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(isMissing ? "Not available yet" : "")
        .accessibilityHint(isMissing ? "Not available yet" : "")
    }

    private func color(isDisabled: Bool, isPrimary: Bool) -> Color {
        if isDisabled { return view.ink.secondary.color }
        if isPrimary { return theme.palette.onAccent }
        return configuration.variant == .danger || configuration.variant == .destructive
            ? view.ink.bad.color : view.ink.text.color
    }
}

// MARK: Form

/// The label above a control and the message of a check below it.
private struct ChatRichField<Control: View>: View {
    let label: String
    let message: JRFieldMessage?
    let theme: JSONRenderTheme
    @ViewBuilder let control: Control
    @Environment(\.chatView) private var view

    var body: some View {
        VStack(alignment: .leading, spacing: 4 * view.scale) {
            if !label.isEmpty {
                Text(label)
                    .chatViewText(11.5, weight: .semibold)
                    .foregroundStyle(view.ink.secondary.color)
                    .accessibilityHidden(true)
            }
            control
            if let message { JRFieldMessageView(message: message, theme: theme) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatRichRadioStyle: JRRadioStyle {
    func makeBody(configuration: JRRadioStyleConfiguration) -> some View {
        Radio(configuration: configuration)
    }

    private struct Radio: View {
        let configuration: JRRadioStyleConfiguration
        @Environment(\.chatView) private var view
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            let s = view.scale
            ChatRichField(
                label: configuration.label, message: configuration.message,
                theme: configuration.theme
            ) {
                // All on one line, or one on each line: an option alone on a second
                // line looks like an error.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14 * s) { options }
                    VStack(alignment: .leading, spacing: 4 * s) { options }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(configuration.label)
            }
        }

        private var options: some View {
            ForEach(configuration.options, id: \.self) { option in
                let isOn = configuration.selection.wrappedValue == option
                Button {
                    configuration.selection.wrappedValue = option
                } label: {
                    HStack(alignment: .top, spacing: 6 * view.scale) {
                        circle(isOn: isOn).padding(.top, 2 * view.scale)
                        Text(option).chatViewText().foregroundStyle(
                            (isEnabled ? view.ink.text : view.ink.secondary).color)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(ChatRichFocusStyle(radius: 4))
                .accessibilityLabel(option)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }

        private func circle(isOn: Bool) -> some View {
            let accent = isEnabled ? theme.palette.accent : view.ink.secondary.color
            return Circle()
                .strokeBorder(isOn ? accent : view.ink.strongLine.color, lineWidth: 1.5)
                .overlay {
                    if isOn { Circle().fill(accent).padding(4 * view.scale) }
                }
                .frame(width: 14 * view.scale, height: 14 * view.scale)
        }
    }
}

private struct ChatRichSelectStyle: JRSelectStyle {
    func makeBody(configuration: JRSelectStyleConfiguration) -> some View {
        Select(configuration: configuration)
    }

    private struct Select: View {
        let configuration: JRSelectStyleConfiguration
        @Environment(\.chatView) private var view
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let s = view.scale
            let value = configuration.selection.wrappedValue
            ChatRichField(
                label: configuration.label, message: configuration.message,
                theme: configuration.theme
            ) {
                Menu {
                    Picker(configuration.label, selection: configuration.selection) {
                        ForEach(configuration.options, id: \.self) { option in
                            Text(option).tag(String?.some(option))
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 6 * s) {
                        Text(value ?? configuration.placeholder ?? "Choose…")
                            .chatViewText()
                            .lineLimit(1)
                            .foregroundStyle(
                                (isEnabled && value != nil ? view.ink.text : view.ink.secondary)
                                    .color)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(.chatView(8.5, weight: .bold))
                            .foregroundStyle(view.ink.secondary.color)
                    }
                    .modifier(ChatRichFieldBox())
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(ChatRichFocusStyle(radius: 6))
                .menuIndicator(.hidden)
                .accessibilityLabel(configuration.label)
                .accessibilityValue(value ?? "No choice")
            }
        }
    }
}

/// A field with one line: the fill, the line, the corner, the padding and the
/// height that all fields have. The Textarea of the package draws its own box with
/// the same values from the theme.
private struct ChatRichFieldBox: ViewModifier {
    var isFocused = false
    @Environment(\.chatView) private var view
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6 * view.scale, style: .continuous)
        content
            // 9 is the inner edge of the text in a text editor.
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 26 * view.scale, alignment: .leading)
            .background(shape.fill(view.ink.control.color))
            .overlay { ChatRichFieldLine() }
            .overlay {
                if isFocused {
                    shape.strokeBorder(theme.palette.focusRing, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct ChatRichFieldLine: View {
    @Environment(\.chatView) private var view

    var body: some View {
        RoundedRectangle(cornerRadius: 6 * view.scale, style: .continuous)
            .strokeBorder(view.ink.controlLine.color, lineWidth: view.ink.borderWidth)
            .allowsHitTesting(false)
    }
}

private struct ChatRichSwitchStyle: JRSwitchStyle {
    func makeBody(configuration: JRSwitchStyleConfiguration) -> some View {
        ChatRichField(
            label: "", message: configuration.message, theme: configuration.theme
        ) {
            Toggle(configuration.label, isOn: configuration.isOn)
                .toggleStyle(ChatRichToggle(isSwitch: true))
        }
    }
}

private struct ChatRichCheckboxStyle: JRCheckboxStyle {
    func makeBody(configuration: JRCheckboxStyleConfiguration) -> some View {
        ChatRichField(
            label: "", message: configuration.message, theme: configuration.theme
        ) {
            Toggle(configuration.label, isOn: configuration.isOn)
                .toggleStyle(ChatRichToggle(isSwitch: false))
        }
    }
}

private struct ChatRichToggle: ToggleStyle {
    let isSwitch: Bool

    func makeBody(configuration: Configuration) -> some View {
        Control(configuration: configuration, isSwitch: isSwitch)
    }

    private struct Control: View {
        let configuration: Configuration
        let isSwitch: Bool
        @Environment(\.chatView) private var view
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            let s = view.scale
            Button {
                configuration.isOn.toggle()
            } label: {
                HStack(spacing: (isSwitch ? 8 : 6) * s) {
                    if !isSwitch { box }
                    configuration.label
                        .chatViewText()
                        .foregroundStyle((isEnabled ? view.ink.text : view.ink.secondary).color)
                    if isSwitch {
                        Spacer(minLength: 0)
                        Text(configuration.isOn ? "On" : "Off")
                            .chatViewText(11.5)
                            .foregroundStyle(view.ink.secondary.color)
                        track
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(ChatRichFocusStyle(radius: 4))
            .accessibilityElement(children: .ignore)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }

        private var accent: Color {
            isEnabled ? theme.palette.accent : view.ink.secondary.color
        }

        private var track: some View {
            let s = view.scale
            return Capsule()
                .fill(configuration.isOn ? accent : view.ink.strongLine.color)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(theme.palette.editorBackground).padding(2 * s)
                }
                .frame(width: 28 * s, height: 16 * s)
        }

        private var box: some View {
            let s = view.scale
            let shape = RoundedRectangle(cornerRadius: 4 * s, style: .continuous)
            return ZStack {
                if configuration.isOn {
                    shape.fill(accent)
                    Image(systemName: "checkmark")
                        .font(.chatView(8.5, weight: .bold))
                        .foregroundStyle(theme.palette.onAccent)
                } else {
                    shape.strokeBorder(view.ink.strongLine.color, lineWidth: 1.5)
                }
            }
            .frame(width: 14 * s, height: 14 * s)
        }
    }
}

private struct ChatRichInputStyle: JRInputStyle {
    func makeBody(configuration: JRInputStyleConfiguration) -> some View {
        ChatRichInput(configuration: configuration)
    }
}

/// One line of text. The field of the package has the border of the system, which a
/// style cannot remove, so this one draws its own. The package still gives the checks
/// of the field to the form.
private struct ChatRichInput: View {
    let configuration: JRInputStyleConfiguration
    /// The value of a field with no place in the state.
    @State private var typed: String?
    @State private var message: JRFieldMessage?
    @State private var seen: ValidationResult?
    @FocusState private var isFocused: Bool
    @Environment(\.chatView) private var view
    @Environment(\.chatRich) private var rich
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.jrWriteBinding) private var writeBinding
    @Environment(\.jrRenderModel) private var model

    var body: some View {
        let ink = view.ink
        ChatRichField(
            label: configuration.label, message: message, theme: configuration.theme
        ) {
            TextField(
                configuration.label, text: text,
                prompt: rich.input?.prop("placeholder")?.stringValue.map {
                    Text($0).foregroundStyle(ink.secondary.color)
                }
            )
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(
                configuration.type == .number ? .chatView().monospacedDigit() : .chatView()
            )
            .foregroundStyle((isEnabled ? ink.text : ink.secondary).color)
            .focused($isFocused)
            .onSubmit { rich.input?.emit("submit", [:]) }
            .accessibilityLabel(configuration.label)
            .modifier(ChatRichFieldBox(isFocused: isFocused))
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
        }
        .onChange(of: isFocused) { _, isFocused in
            rich.input?.emit(isFocused ? "focus" : "blur", [:])
            if !isFocused, validateOn != "submit" { check() }
        }
        .onChange(of: value) { if validateOn == "change" { check() } }
        // The form can check the field without it.
        .onChange(of: model?.stateSnapshot.version) {
            guard let place, let model else { return }
            Task { show(await model.formValidator.lastResult(path: place)) }
        }
    }

    private var place: JSONPointer? { rich.input?.bindings["value"] }
    private var validateOn: String? { rich.input?.prop("validateOn")?.stringValue }

    private var value: String {
        let given = rich.input?.prop("value")
        return (place == nil ? typed : nil) ?? (given == .null ? nil : given?.jsString) ?? ""
    }

    private var text: Binding<String> {
        Binding(
            get: { value },
            set: { new in
                guard let place else {
                    typed = new
                    return
                }
                writeBinding(place, .string(new))
            })
    }

    private func check() {
        guard let place, let model else { return }
        let state = model.stateSnapshot.state
        Task { show(await model.formValidator.validate(path: place, state: state)) }
    }

    private func show(_ result: ValidationResult?) {
        guard result != seen else { return }
        seen = result
        message = JRFieldMessage(result)
    }
}

private struct ChatRichTextareaStyle: JRTextareaStyle {
    func makeBody(configuration: JRTextareaStyleConfiguration) -> some View {
        ChatRichField(
            label: configuration.label, message: configuration.message, theme: configuration.theme
        ) {
            configuration.field
                // A text editor takes all the height that it can get.
                .fixedSize(horizontal: false, vertical: true)
                .overlay { ChatRichFieldLine() }
        }
    }
}

private struct ChatRichSliderStyle: JRSliderStyle {
    func makeBody(configuration: JRSliderStyleConfiguration) -> some View {
        Field(configuration: configuration)
    }

    private struct Field: View {
        let configuration: JRSliderStyleConfiguration
        @Environment(\.chatView) private var view
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            VStack(alignment: .leading, spacing: 4 * view.scale) {
                HStack(spacing: 8 * view.scale) {
                    Text(configuration.label ?? "").chatViewText(11.5, weight: .semibold)
                    Spacer(minLength: 0)
                    Text(configuration.valueText).chatViewText(11.5).monospacedDigit()
                }
                .foregroundStyle(view.ink.secondary.color)
                .accessibilityHidden(true)
                Slider(value: configuration.value, in: configuration.range)
                    .labelsHidden()
                    .tint(theme.palette.accent)
                    .accessibilityLabel(configuration.label ?? "Slider")
                    .accessibilityValue(configuration.valueText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A button that stays on.
private struct ChatRichToggleButtonStyle: JRToggleStyle {
    func makeBody(configuration: JRToggleStyleConfiguration) -> some View {
        let isOn = configuration.isPressed.wrappedValue
        Button {
            configuration.isPressed.wrappedValue.toggle()
        } label: {
            ChatRichPressLabel(isOn: isOn) { Text(configuration.label) }
        }
        .buttonStyle(ChatRichFocusStyle(radius: 7))
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

private struct ChatRichMenuStyle: JRDropdownMenuStyle {
    func makeBody(configuration: JRDropdownMenuStyleConfiguration) -> some View {
        Menu {
            ForEach(configuration.items) { item in
                Toggle(
                    item.label,
                    isOn: Binding(
                        get: { configuration.selection.wrappedValue == item.value },
                        set: { _ in configuration.selection.wrappedValue = item.value }))
            }
        } label: {
            ChatRichPressLabel(isOn: false) {
                Text(configuration.label)
                Image(systemName: "chevron.down").font(.chatView(8.5, weight: .bold))
            }
        }
        .menuStyle(.button)
        .buttonStyle(ChatRichFocusStyle(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(configuration.label)
        .accessibilityValue(
            configuration.items.first { $0.value == configuration.selection.wrappedValue }?.label
                ?? "")
    }
}

/// A button with the fill and the line of a field and the height of a button.
private struct ChatRichPressLabel<Content: View>: View {
    let isOn: Bool
    @ViewBuilder let content: Content
    @Environment(\.chatView) private var view
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let ink = view.ink
        let shape = RoundedRectangle(cornerRadius: 7 * view.scale, style: .continuous)
        HStack(spacing: 6 * view.scale) { content }
            .font(.chatView(weight: isOn ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle((isEnabled ? ink.text : ink.secondary).color)
            .padding(.horizontal, 12 * view.scale)
            .frame(height: 26 * view.scale)
            .background(shape.fill((isOn ? ink.controlOn : ink.control).color))
            .overlay {
                shape.strokeBorder(
                    (isOn ? ink.strongLine : ink.controlLine).color, lineWidth: ink.borderWidth
                )
                .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}

// MARK: Other parts

/// As a row of the Accordion, so that the title starts at the left edge.
private struct ChatRichCollapsibleStyle: JRCollapsibleStyle {
    func makeBody(configuration: JRCollapsibleStyleConfiguration) -> some View {
        let theme = configuration.theme
        let isOpen = configuration.isOpen.wrappedValue
        VStack(alignment: .leading, spacing: 6) {
            Button {
                configuration.isOpen.wrappedValue.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(configuration.title)
                        .font(theme.type.bodyEmphasis).foregroundStyle(theme.color.text)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.chatView(10, weight: .semibold))
                        .foregroundStyle(theme.color.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(ChatRichFocusStyle(radius: 4))
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            if isOpen { configuration.content }
        }
    }
}

/// The highest number of the axis stands half above the plot and needs a place
/// below the title.
private struct ChatRichChartStyle: ChartStyle, Equatable {
    static let kinds: [ChartKind] = [
        .bar, .line, .area, .combo, .scatter, .histogram, .waterfall, .boxPlot, .candlestick,
    ]

    func makeBody(configuration: ChartStyleConfiguration) -> some View {
        let isHorizontal = configuration.data.options.orientation == .horizontal
        configuration.marks.padding(.top, isHorizontal ? 0 : 4)
    }
}
