import AppKit
import SwiftUI

/// The interface text size. The user names it by the size of the 13 pt text.
nonisolated enum RafuInterfaceTextSize: String, CaseIterable, Sendable {
    case standard, large, larger

    var scale: CGFloat {
        switch self {
        case .standard: 1
        case .large: 1.15
        case .larger: 1.31
        }
    }
}

/// The text size and the density of all windows. Each window root reads them
/// through `rafuTypeScope()`; nothing else reads them.
@MainActor
enum RafuInterfaceScale {
    static var textSize: RafuInterfaceTextSize {
        AppearanceSettings.shared.effective.interfaceTextSize
    }
    static var density: RafuDensity { AppearanceSettings.shared.effective.density }
}

/// A font that follows the interface text size. A `Font` value cannot read
/// the environment, thus this token stays unresolved until `View.font(_:)`
/// below reads `\.rafuTypeScale`.
///
///     Text("Files").font(.rafu(11, weight: .medium))
///     Text("Note").font(.rafu(.caption).weight(.semibold))
///
/// In the label of a `.borderlessButton` menu, name the scale:
/// `.font(.rafu(11), scale: typeScale)`. Such a menu keeps only the plain
/// `Text` and `Image` of its label and drops what a view modifier did.
nonisolated struct RafuFont: Hashable, Sendable {
    private enum Base: Hashable, Sendable {
        case size(CGFloat)
        case style(Font.TextStyle)
        /// Text of a chat or a note, with the size of the body text beside it.
        case reading(CGFloat, body: CGFloat)
    }

    private enum Trait: Hashable, Sendable {
        case weight(Font.Weight)
        case monospacedDigit, monospaced, bold, italic
    }

    private let base: Base
    private let weight: Font.Weight?
    private let design: Font.Design?
    private var traits: [Trait] = []

    static func rafu(
        _ size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil
    ) -> RafuFont {
        RafuFont(base: .size(size), weight: weight, design: design)
    }

    static func rafu(
        _ style: Font.TextStyle, design: Font.Design? = nil, weight: Font.Weight? = nil
    ) -> RafuFont {
        RafuFont(base: .style(style), weight: weight, design: design)
    }

    /// Text that the user reads in a chat or a note. It follows the size of
    /// `RafuTextSizes.reading` and not the interface text size.
    static func rafuReading(
        _ size: CGFloat, body: CGFloat = 14, weight: Font.Weight? = nil,
        design: Font.Design? = nil
    ) -> RafuFont {
        RafuFont(base: .reading(size, body: body), weight: weight, design: design)
    }

    func weight(_ weight: Font.Weight) -> RafuFont { adding(.weight(weight)) }
    func monospacedDigit() -> RafuFont { adding(.monospacedDigit) }
    func monospaced() -> RafuFont { adding(.monospaced) }
    func bold() -> RafuFont { adding(.bold) }
    func italic() -> RafuFont { adding(.italic) }

    private func adding(_ trait: Trait) -> RafuFont {
        var copy = self
        copy.traits.append(trait)
        return copy
    }

    /// At scale 1 this is exactly the system font that the call names, so
    /// Standard draws the same pixels as `.font(.system(size:))`.
    func resolved(scale: CGFloat, reading: AppearanceReadingTextSize = .standard) -> Font {
        var font: Font
        switch base {
        case .size(let size):
            font = .system(size: size * scale, weight: weight, design: design)
        case .reading(let size, let body):
            font = .system(
                size: reading.size(size, body: body), weight: weight, design: design)
        case .style(let style) where scale == 1:
            font = .system(style, design: design, weight: weight)
        case .style(let style):
            let native = Self.nativeStyle(style)
            font = .system(
                size: native.size * scale, weight: weight ?? native.weight, design: design)
        }
        for trait in traits {
            switch trait {
            case .weight(let weight): font = font.weight(weight)
            case .monospacedDigit: font = font.monospacedDigit()
            case .monospaced: font = font.monospaced()
            case .bold: font = font.bold()
            case .italic: font = font.italic()
            }
        }
        return font
    }

    /// The macOS size and weight of a text style. macOS has no Dynamic Type,
    /// so the table is fixed; `RafuTypeScaleTests` compares it with AppKit.
    static func nativeStyle(_ style: Font.TextStyle) -> (size: CGFloat, weight: Font.Weight) {
        switch style {
        case .largeTitle: (26, .regular)
        case .title: (22, .regular)
        case .title2: (17, .regular)
        case .title3: (15, .regular)
        case .headline: (13, .bold)
        case .callout: (12, .regular)
        case .subheadline: (11, .regular)
        case .footnote, .caption, .caption2: (10, .regular)
        default: (13, .regular)
        }
    }

    /// The height of one line of system text of `size` at `scale`.
    static func lineHeight(_ size: CGFloat, scale: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size * scale)
        return ceil(font.ascender) + ceil(-font.descender)
    }
}

extension EnvironmentValues {
    /// 1 in a root that sets nothing: the notch, the floating bar, the board.
    @Entry var rafuTypeScale: CGFloat = 1
    @Entry var rafuDensity: RafuDensity = .compact
}

extension View {
    /// The one place that turns the token into a `Font`.
    func font(_ font: RafuFont) -> some View { modifier(RafuFontModifier(font: font)) }

    /// For a view that must take a plain `Font`: a borderless menu label.
    func font(_ font: RafuFont, scale: CGFloat) -> some View {
        self.font(font.resolved(scale: scale))
    }

    /// Sets the interface text size, the density and the sizes of code, chat
    /// and notes. Apply it once at each
    /// window root, at each `NSHostingView` or `NSHostingController` that has
    /// its own content, and on a popover or a sheet from an Ensemble card.
    func rafuTypeScope() -> some View { modifier(RafuWindowTypeScope()) }

    /// Sets one text scale. The board uses 1: its zoom scales the card text.
    func rafuTypeScope(_ scale: CGFloat) -> some View { modifier(RafuTypeScope(scale: scale)) }
}

extension Text {
    /// For text that must stay a `Text`: a borderless menu label, `Text + Text`
    /// and a drawing.
    func font(_ font: RafuFont, scale: CGFloat) -> Text { self.font(font.resolved(scale: scale)) }
}

private struct RafuFontModifier: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes
    let font: RafuFont

    func body(content: Content) -> some View {
        content.font(font.resolved(scale: scale, reading: sizes.reading))
    }
}

private struct RafuWindowTypeScope: ViewModifier {
    func body(content: Content) -> some View {
        content
            .rafuTypeScope(RafuInterfaceScale.textSize.scale)
            .environment(\.rafuDensity, RafuInterfaceScale.density)
            .environment(\.rafuTextSizes, RafuTextSizes(AppearanceSettings.shared.effective))
            .environment(\.rafuFunMode, AppearanceSettings.shared.effective.funMode)
    }
}

/// Text and controls with no `.font` call follow the default font, so a new
/// scale sets that also. An equal scale leaves the font of the parent.
private struct RafuTypeScope: ViewModifier {
    @Environment(\.rafuTypeScale) private var outerScale
    @Environment(\.font) private var outerFont
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .environment(\.rafuTypeScale, scale)
            .environment(\.font, font)
    }

    private var font: Font? {
        if scale == outerScale { return outerFont }
        return scale == 1 ? nil : RafuFont.rafu(.body).resolved(scale: scale)
    }
}

extension View {
    /// `frame` for a box that holds text or an icon: it grows with the
    /// interface text size, so the text always fits. At Standard it is exactly
    /// `frame`. Use the plain `frame` for a hairline, a dot, a drawing and the
    /// size of a window or a pane.
    ///
    ///     Text("M").font(.rafu(10.5)).rafuFrame(width: 18, height: 18)
    func rafuFrame(
        width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center
    ) -> some View {
        modifier(RafuFixedFrame(width: width, height: height, alignment: alignment))
    }

    /// The same for the limits of a frame.
    func rafuFrame(
        minWidth: CGFloat? = nil, idealWidth: CGFloat? = nil, maxWidth: CGFloat? = nil,
        minHeight: CGFloat? = nil, idealHeight: CGFloat? = nil, maxHeight: CGFloat? = nil,
        alignment: Alignment = .center
    ) -> some View {
        modifier(
            RafuFlexibleFrame(
                minWidth: minWidth, idealWidth: idealWidth, maxWidth: maxWidth,
                minHeight: minHeight, idealHeight: idealHeight, maxHeight: maxHeight,
                alignment: alignment))
    }
}

nonisolated extension CGFloat {
    /// A length at the interface text size, on a whole point. Exactly the same
    /// length at Standard.
    func rafuScaled(_ scale: CGFloat) -> CGFloat {
        scale == 1 || !isFinite ? self : (self * scale).rounded()
    }
}

extension View {
    /// `lineLimit` for text that the user must read: larger text gets one more
    /// line, so it wraps where it had room on its line at Standard.
    func rafuLineLimit(_ limit: Int, larger: Int? = nil) -> some View {
        modifier(RafuGrownLineLimit(limit: limit, larger: larger ?? limit + 1))
    }

    /// Keeps the full width of a button or a short word when the text is
    /// larger, so the text beside it wraps and this one is never cut.
    func rafuKeepsWidth() -> some View { modifier(RafuKeepsWidth()) }

    /// The text of a list row or a table cell with no `.font` call. A list
    /// gives its rows the system font, whatever the font of the parent.
    func rafuListText(_ font: RafuFont = .rafu(.body)) -> some View {
        modifier(RafuListText(font: font))
    }

    /// The title and the note of a section in a system form. A form with
    /// larger text gives them the size of its rows; at Standard the form has
    /// its own fonts.
    func rafuFormHeader() -> some View { rafuListText(.rafu(.headline)) }
    func rafuFormFooter() -> some View { rafuListText(.rafu(.subheadline)) }

    /// The row of a list with no height of its own: Comfortable adds 2 pt above
    /// and below. Compact changes nothing.
    func rafuListRow() -> some View { modifier(RafuListRow()) }

    /// Larger labels in the system buttons of a form or a pane, which keep
    /// 13 pt for each inherited font. At Standard it does nothing. Do not put
    /// it on a button with `.keyboardShortcut(.defaultAction)`: that one loses
    /// its accent. Use `RafuButtonText` there. A `Link` in the content needs
    /// `.buttonStyle(.link)`, or it looks like a push button.
    func rafuSystemButtons() -> some View { modifier(RafuSystemButtons()) }

    /// Keeps the full height of larger text that wraps, for a form that would
    /// make it shorter and cut it.
    func rafuKeepsHeight() -> some View { modifier(RafuKeepsHeight()) }

    /// For a drawing with its own fixed coordinates, for example the gear
    /// lever: it grows as a whole, with its text. `size` is its size at
    /// Standard. A pointer inside it still gives the fixed coordinates.
    func rafuScaledDrawing(_ size: CGSize) -> some View {
        modifier(RafuScaledDrawing(size: size))
    }
}

/// The label of one system button, for example in a sheet.
struct RafuButtonText: View {
    @Environment(\.rafuTypeScale) private var scale
    private let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        scale == 1 ? Text(title) : Text(title).font(.rafu(.body), scale: scale)
    }
}

/// A row with its name at the left and its state and buttons at the right.
/// Larger text that has no room on one line puts the right part below. The
/// parts are the same views on one line and on two, so a menu or a sheet of the
/// row stays open when the text size or the width changes.
struct RafuRowOrTwoLines<Leading: View, Trailing: View>: View {
    @Environment(\.rafuTypeScale) private var scale
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let line = AnyLayout(HStackLayout(spacing: RafuMetrics.space2))
        let layout = scale == 1 ? line : AnyLayout(RafuOneOrTwoLinesLayout(line: line))
        layout {
            leading
            Spacer(minLength: RafuMetrics.space1).layoutValue(key: RafuLineBreak.self, value: true)
            trailing
        }
    }
}

/// Marks the space between the two parts of a row.
private nonisolated struct RafuLineBreak: LayoutValueKey {
    static let defaultValue = false
}

/// One line when the row has its full width there, else two lines with the
/// right part at the right of the second.
private struct RafuOneOrTwoLinesLayout: Layout {
    /// The layout of one line. `HStackLayout` has no public layout functions.
    let line: AnyLayout
    var lineSpacing: CGFloat = 2

    static var layoutProperties: LayoutProperties {
        var properties = LayoutProperties()
        properties.stackOrientation = .horizontal
        return properties
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let parts = parts(of: subviews, width: proposal.width) else {
            return size(subviews, proposal)
        }
        let width = ProposedViewSize(width: proposal.width, height: nil)
        let first = size(parts.leading, width)
        let second = size(parts.trailing, width)
        return CGSize(
            width: max(proposal.width ?? 0, first.width, second.width),
            height: first.height + lineSpacing + second.height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        guard let parts = parts(of: subviews, width: proposal.width) else {
            place(subviews, in: bounds, ProposedViewSize(bounds.size))
            return
        }
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let first = size(parts.leading, width)
        let second = size(parts.trailing, width)
        place(parts.leading, in: CGRect(origin: bounds.origin, size: first), width)
        let origin = CGPoint(
            x: bounds.maxX - second.width, y: bounds.minY + first.height + lineSpacing)
        place(parts.trailing, in: CGRect(origin: origin, size: second), width)
        parts.space.place(at: bounds.origin, proposal: .zero)
    }

    /// Nil when the row is one line.
    private func parts(
        of subviews: Subviews, width: CGFloat?
    ) -> (leading: Subviews, space: LayoutSubview, trailing: Subviews)? {
        guard let width, size(subviews, .unspecified).width > width,
            let space = subviews.firstIndex(where: { $0[RafuLineBreak.self] })
        else { return nil }
        // `subviews[(space + 1)...]` is a trap: it takes the range as a list of
        // indices, and that list has no end.
        return (
            subviews[0..<space], subviews[space], subviews[(space + 1)..<subviews.endIndex]
        )
    }

    private func size(_ subviews: Subviews, _ proposal: ProposedViewSize) -> CGSize {
        var cache = line.makeCache(subviews: subviews)
        return line.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    private func place(_ subviews: Subviews, in bounds: CGRect, _ proposal: ProposedViewSize) {
        var cache = line.makeCache(subviews: subviews)
        line.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }
}

private struct RafuListRow: ViewModifier {
    @Environment(\.rafuDensity) private var density

    func body(content: Content) -> some View {
        content.padding(.vertical, density == .comfortable ? 2 : 0)
    }
}

private struct RafuListText: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    let font: RafuFont

    func body(content: Content) -> some View {
        content.transformEnvironment(\.font) { [scale, font] value in
            if scale != 1 { value = font.resolved(scale: scale) }
        }
    }
}

/// The style is there at each size. An `if` round the content would make the
/// content new when the size changes, and what the user typed would be lost.
private struct RafuSystemButtons: ViewModifier {
    func body(content: Content) -> some View {
        content.buttonStyle(RafuLargerButtonStyle())
    }
}

private struct RafuLargerButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration)
    }

    private struct StyleBody: View {
        let configuration: PrimitiveButtonStyleConfiguration
        @Environment(\.controlSize) private var controlSize
        @Environment(\.rafuTypeScale) private var scale

        var body: some View {
            if scale == 1 {
                // The system draws its button from the same configuration, so
                // a default button keeps its accent.
                DefaultButtonStyle().makeBody(configuration: configuration)
            } else {
                Button(role: configuration.role, action: configuration.trigger) {
                    configuration.label.font(.rafu(size))
                }
            }
        }

        private var size: CGFloat {
            switch controlSize {
            case .mini: 9
            case .small: 11
            default: 13
            }
        }
    }
}

private struct RafuGrownLineLimit: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    let limit: Int
    let larger: Int

    func body(content: Content) -> some View {
        content.lineLimit(scale > 1 ? larger : limit)
    }
}

private struct RafuKeepsHeight: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale

    func body(content: Content) -> some View {
        content.fixedSize(horizontal: false, vertical: scale > 1)
    }
}

private struct RafuKeepsWidth: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale

    func body(content: Content) -> some View {
        content.fixedSize(horizontal: scale > 1, vertical: false)
    }
}

private struct RafuScaledDrawing: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    let size: CGSize

    func body(content: Content) -> some View {
        content
            .rafuTypeScope(1)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(
                width: size.width.rafuScaled(scale), height: size.height.rafuScaled(scale),
                alignment: .topLeading)
    }
}

private struct RafuFixedFrame: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    let width: CGFloat?
    let height: CGFloat?
    let alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(
            width: width?.rafuScaled(scale), height: height?.rafuScaled(scale),
            alignment: alignment)
    }
}

private struct RafuFlexibleFrame: ViewModifier {
    @Environment(\.rafuTypeScale) private var scale
    let minWidth: CGFloat?
    let idealWidth: CGFloat?
    let maxWidth: CGFloat?
    let minHeight: CGFloat?
    let idealHeight: CGFloat?
    let maxHeight: CGFloat?
    let alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(
            minWidth: minWidth?.rafuScaled(scale), idealWidth: idealWidth?.rafuScaled(scale),
            maxWidth: maxWidth?.rafuScaled(scale), minHeight: minHeight?.rafuScaled(scale),
            idealHeight: idealHeight?.rafuScaled(scale), maxHeight: maxHeight?.rafuScaled(scale),
            alignment: alignment)
    }
}

/// A length that grows with the interface text, for a value that a view needs
/// outside a frame.
///
///     @RafuScaled(22) private var side
@propertyWrapper
struct RafuScaled: DynamicProperty {
    @Environment(\.rafuTypeScale) private var scale
    private let value: CGFloat

    init(_ value: CGFloat) { self.value = value }

    var wrappedValue: CGFloat { value.rafuScaled(scale) }
}

/// The height of one row for the density and the text size of the window.
///
///     @RafuRowHeight(.fileTree) private var rowHeight
@propertyWrapper
struct RafuRowHeight: DynamicProperty {
    @Environment(\.rafuDensity) private var density
    @Environment(\.rafuTypeScale) private var scale
    private let row: RafuDensity.Row

    init(_ row: RafuDensity.Row) { self.row = row }

    var wrappedValue: CGFloat { density.height(row, scale: scale) }
}
