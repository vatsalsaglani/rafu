import AppKit

/// The line at the top of an editor, so that a new text size keeps it there.
struct EditorTopLine {
    private(set) var character: Int
    /// The hidden part of that line, from 0 to 1.
    private let hiddenPart: CGFloat

    /// `nil` at the start of the text, which stays there without help.
    init?(of textView: NSTextView, in scrollView: NSScrollView) {
        let top = scrollView.contentView.bounds.minY - textView.textContainerOrigin.y
        guard top > 0, let layout = textView.layoutManager, let container = textView.textContainer,
            layout.numberOfGlyphs > 0
        else { return nil }
        let glyph = layout.glyphIndex(for: CGPoint(x: 0, y: top), in: container)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        character = layout.characterIndexForGlyph(at: glyph)
        hiddenPart = line.height > 0 ? min(max((top - line.minY) / line.height, 0), 1) : 0
    }

    /// The text changed before the view draws it again. A change above the line moves
    /// it, so that the same words stay at the top.
    mutating func follow(replaced range: NSRange, with length: Int) {
        guard range.location < character else { return }
        character =
            NSMaxRange(range) <= character
            ? character + length - range.length : range.location
    }

    func restore(in textView: NSTextView, _ scrollView: NSScrollView) {
        guard let layout = textView.layoutManager, let length = textView.textStorage?.length,
            character < length
        else { return }
        // One page more than the line, so that the text view is high enough.
        layout.ensureLayout(
            forCharacterRange: NSRange(
                location: 0, length: min(length, character + Self.page)))
        textView.sizeToFit()
        let line = layout.lineFragmentRect(
            forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil)
        let clip = scrollView.contentView
        let y = line.minY + hiddenPart * line.height + textView.textContainerOrigin.y
        let last = max(0, textView.frame.height - clip.bounds.height)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: min(y, last)))
        scrollView.reflectScrolledClipView(clip)
    }

    private static let page = 8_000
}
