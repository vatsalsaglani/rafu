import AppKit

nonisolated extension NSFont {
    /// The monospaced system font. Use this and not
    /// `monospacedSystemFont(ofSize:weight:)`, which can return nil although its
    /// type says that it cannot (macOS 27.3); a nil font in text attributes ends
    /// the app. AppKit keeps a table of font faces that it does not retain. After
    /// a text is measured, a CoreText queue can release the last font of a face,
    /// and AppKit then finds a face that goes away. CoreText makes the same font
    /// without that table.
    static func rafuMonospaced(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor
        return CTFontCreateWithFontDescriptor(
            (plain.withDesign(.monospaced) ?? plain) as CTFontDescriptor, size, nil)
    }
}
