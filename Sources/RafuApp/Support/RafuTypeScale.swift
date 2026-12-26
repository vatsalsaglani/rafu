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
/// through `rafuTypeScope()`; nothing else reads them. Standard and Compact
/// until both options are in `AppearanceBuiltOptions`.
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
