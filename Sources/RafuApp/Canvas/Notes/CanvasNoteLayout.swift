import AppKit
import SwiftUI

/// The sizes of a note, from the prototype
/// (`docs/plans/look-and-feel/notes.html`): the side panel and the board card.
/// The third size, the small card of a board that is zoomed out, is
/// `CanvasNoteSummaryFace`. Read mode and Edit mode use the same values, so
/// the text does not jump between them.
nonisolated struct CanvasNoteLayout: Equatable, Sendable {
    enum Place: Equatable, Sendable { case panel, card }

    /// The points of body text.
    var body: CGFloat
    var lineHeight: CGFloat
    /// A heading 1 that starts the note.
    var title: CGFloat
    /// From the edge to the text. The block handle sits in `gutter`, left of it.
    var leading: CGFloat
    var trailing: CGFloat
    var gutter: CGFloat
    var top: CGFloat
    var bottom: CGFloat

    static let maximumWidth: CGFloat = 720

    /// The card on the board. It has no room for the tools of the panel.
    var isCard: Bool { gutter < 20 }

    init(_ place: Place, reading: AppearanceReadingTextSize = .standard) {
        switch place {
        case .panel:
            self.init(
                body: 14, lineHeight: 1.6, title: 22, leading: 32, trailing: 20, gutter: 26,
                top: 10, bottom: 60)
        case .card:
            self.init(
                body: 12.5, lineHeight: 1.5, title: 16, leading: 16, trailing: 12, gutter: 14,
                top: 4, bottom: 24)
        }
        // The option names the points of 14 pt text; the card keeps its share.
        body = reading.size(body)
        title = reading.size(title)
    }

    private init(
        body: CGFloat, lineHeight: CGFloat, title: CGFloat, leading: CGFloat, trailing: CGFloat,
        gutter: CGFloat, top: CGFloat, bottom: CGFloat
    ) {
        self.body = body
        self.lineHeight = lineHeight
        self.title = title
        self.leading = leading
        self.trailing = trailing
        self.gutter = gutter
        self.top = top
        self.bottom = bottom
    }

    // MARK: Text

    /// The width of the marker of a list item, with its space.
    var markerWidth: CGFloat { body * 1.5 }

    /// The space above a heading. Other blocks have 1 pt.
    func space(above level: Int) -> CGFloat { level == 1 ? 14 : (level == 2 ? 12 : 8) }

    func headingSize(_ level: Int, isTitle: Bool) -> CGFloat {
        switch level {
        case 1: isTitle ? title : min(title, body * 1.5)
        case 2: body * 1.25
        default: body * 1.06
        }
    }

    func headingLineHeight(_ level: Int, isTitle: Bool) -> CGFloat {
        switch level {
        case 1: isTitle ? 1.2 : 1.25
        case 2: 1.3
        default: lineHeight
        }
    }

    /// Headings 1 and 2 are New York; all other text is the system font.
    func headingFont(_ level: Int, isTitle: Bool) -> NSFont {
        let size = headingSize(level, isTitle: isTitle)
        return level <= 2
            ? Self.serif(size, weight: Self.heavy) : .systemFont(ofSize: size, weight: Self.heavy)
    }

    func font(isBold: Bool = false, isItalic: Bool = false, isSerif: Bool = false) -> NSFont {
        let weight = isBold ? Self.heavy : NSFont.Weight.regular
        let font =
            isSerif
            ? Self.serif(body, weight: weight) : NSFont.systemFont(ofSize: body, weight: weight)
        return isItalic ? Self.italic(font) : font
    }

    func mono(_ share: CGFloat = 0.9) -> NSFont {
        .rafuMonospaced(ofSize: body * share, weight: .regular)
    }

    /// The space that a line of `font` needs more to be `height` times its size.
    static func extraLine(_ font: NSFont, height: CGFloat) -> CGFloat {
        max(0, font.pointSize * height - (font.ascender - font.descender + font.leading))
    }

    /// 650, between semibold and bold, as in the prototype.
    static let heavy = NSFont.Weight(0.35)

    static func italic(_ font: NSFont) -> NSFont {
        let descriptor = font.fontDescriptor.withSymbolicTraits(
            font.fontDescriptor.symbolicTraits.union(.italic))
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    private static func serif(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = font.fontDescriptor.withDesign(.serif) else { return font }
        return NSFont(descriptor: descriptor, size: size) ?? font
    }
}

// MARK: - Colours

/// The colours that a note adds to the theme, as one value for each theme so
/// a test can check the contrast.
struct CanvasNoteColors {
    let palette: RafuThemePalette

    func callout(_ kind: CanvasNoteCallout) -> Color {
        let color =
            switch kind {
            case .note: palette.info
            case .tip: palette.accent
            case .warning: palette.warning
            }
        return readable(color, ratio: 3.4)
    }

    /// Two light themes have an information colour that is weak as text.
    var link: Color { readable(palette.info, ratio: 4.5) }

    /// The accent colour below the word of a button.
    var button: Color {
        Self.tone(palette.accent).readable(
            on: Self.tone(palette.onAccent), text: Self.tone(palette.textPrimary), minimum: 4.5
        ).color
    }

    /// A coloured word on the violet ground of an agent change.
    func agentWord(_ color: Color) -> Color {
        let ground = NSColor(palette.editorBackground).blended(
            withFraction: Self.agentShare, of: NSColor(palette.violet))
        return readable(color, ratio: 4.6, on: ground.map { Color(nsColor: $0) })
    }

    /// The colour, or as little of the text colour in it as `ratio` needs.
    private func readable(_ color: Color, ratio: Double, on ground: Color? = nil) -> Color {
        Self.tone(color).readable(
            on: Self.tone(ground ?? palette.editorBackground), text: Self.tone(palette.textPrimary),
            minimum: ratio
        ).color
    }

    private static func tone(_ color: Color) -> ChatTone {
        let color = NSColor(color).usingColorSpace(.sRGB) ?? .labelColor
        return ChatTone(
            red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }

    func calloutFill(_ kind: CanvasNoteCallout) -> Color {
        callout(kind).opacity(Self.calloutShare)
    }

    var highlight: Color { palette.accent.opacity(Self.highlightShare) }

    static let calloutShare = 0.10
    static let highlightShare = 0.26
    /// The strongest violet below the words of an agent change.
    static let agentShare = 0.12
}

// MARK: - Options

extension EnvironmentValues {
    /// Whether the format bar shows over a selection. The window root sets it.
    @Entry var canvasNoteFormatBar = true
    /// Covers and icons on notes.
    @Entry var canvasNoteCovers = true
    /// Live Markdown: Edit mode hides the signs away from the caret.
    @Entry var canvasNoteLiveMarkdown = false
    /// A drawn picture in place of each picture file. Only the live preview on
    /// the Customize page sets it, because the preview reads no file.
    @Entry var canvasNoteSamplePicture: NSImage?
    /// The note looks as in Edit mode, with no keys. Only the live preview on
    /// the Customize page sets it.
    @Entry var canvasNoteSampleEditing = false
    /// Words that a note draws as selected, with the format bar over them. Only
    /// the live preview on the Customize page sets it.
    @Entry var canvasNoteSampleSelection: String?
}

extension View {
    /// Reads the options of notes. Apply it one time at the window root.
    func canvasNoteOptionsScope() -> some View { modifier(CanvasNoteOptionsScope()) }
}

private struct CanvasNoteOptionsScope: ViewModifier {
    func body(content: Content) -> some View {
        let values = AppearanceSettings.shared.effective
        content.environment(\.canvasNoteFormatBar, values.notesFormatBar)
            .environment(\.canvasNoteCovers, values.notesCovers)
            .environment(\.canvasNoteLiveMarkdown, values.notesLiveMarkdown)
    }
}
