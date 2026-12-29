import AppKit
import RafuCore

nonisolated extension NSAttributedString.Key {
    /// The `ChatAttachmentToken` of a part of the text in the message field.
    fileprivate static let chatTag = NSAttributedString.Key("RafuChatTag")
}

/// The fonts and colours of the text in the message field.
nonisolated struct ChatTagLook: Equatable {
    let font: NSFont
    var text: NSColor = .textColor
    var fill: NSColor = .clear
    var border: NSColor = .clear

    var tagFont: NSFont {
        .rafuMonospaced(ofSize: (font.pointSize * 12.5 / 14).rounded(), weight: .medium)
    }
}

/// A text with tags, laid out as in the field. The field editor, the field
/// without the keyboard and the height of the field all use it, so that the text
/// does not move when the field gets the keyboard.
@MainActor
final class ChatTagText {
    let storage = NSTextStorage()
    let layout = ChatTagLayoutManager()
    let container: NSTextContainer

    init(width: CGFloat = 0) {
        container = NSTextContainer(
            size: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        // As the cell of a text field.
        container.lineFragmentPadding = 2
        layout.delegate = layout
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
    }

    convenience init(
        _ text: String, tags: [ChatAttachmentToken.Place], look: ChatTagLook, width: CGFloat,
        lineLimit: Int
    ) {
        self.init(width: width)
        container.maximumNumberOfLines = lineLimit
        storage.setAttributedString(
            NSAttributedString(
                string: text, attributes: [.font: look.font, .foregroundColor: look.text]))
        Self.style(storage, tags: tags, look: look)
    }

    /// Only the look changes, so there is no undo step.
    static func style(
        _ storage: NSTextStorage, tags: [ChatAttachmentToken.Place], look: ChatTagLook
    ) {
        let all = NSRange(location: 0, length: storage.length)
        (storage.layoutManagers.first as? ChatTagLayoutManager)?.look = look
        storage.beginEditing()
        storage.removeAttribute(.chatTag, range: all)
        storage.removeAttribute(.kern, range: all)
        storage.addAttribute(.font, value: look.font, range: all)
        if storage.length > 0 {
            // Room between the boxes of two lines.
            let old = storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            let new =
                (old as? NSParagraphStyle ?? .default).mutableCopy() as? NSMutableParagraphStyle
            new?.lineSpacing = tags.isEmpty ? 0 : 3
            if let new { storage.addAttribute(.paragraphStyle, value: new, range: all) }
        }
        for tag in tags {
            storage.addAttributes([.chatTag: tag.token, .font: look.tagFont], range: tag.range)
            // Room for the sides of the box.
            let side = ChatTagLayoutManager.side + 1
            storage.addAttribute(
                .kern, value: side,
                range: NSRange(location: NSMaxRange(tag.range) - 1, length: 1))
            if tag.range.location > 0 {
                let before = (storage.string as NSString).rangeOfComposedCharacterSequence(
                    at: tag.range.location - 1)
                storage.addAttribute(.kern, value: side, range: before)
            }
        }
        storage.endEditing()
    }

    var height: CGFloat {
        layout.ensureLayout(for: container)
        return layout.usedRect(for: container).maxY.rounded(.up)
    }

    func draw(at origin: CGPoint) {
        let glyphs = layout.glyphRange(for: container)
        layout.drawBackground(forGlyphRange: glyphs, at: origin)
        layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }
}

/// Draws a box behind each tag, and keeps a tag in one line.
nonisolated final class ChatTagLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    static let side: CGFloat = 2.5
    var look: ChatTagLook?

    /// The boxes of the tag in `range`. There are two for a tag that is
    /// longer than the line.
    func boxes(of range: NSRange) -> [CGRect] {
        guard let container = textContainers.first else { return [] }
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let lineHeight = look.map { defaultLineHeight(for: $0.font) } ?? .infinity
        var boxes: [CGRect] = []
        enumerateEnclosingRects(
            forGlyphRange: glyphs,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
        ) { rect, _ in
            var box = rect.insetBy(dx: -Self.side, dy: 0)
            // The kern after the last character is not a part of the box.
            box.size.width -= Self.side + 1
            box.size.height = min(box.height, lineHeight)
            boxes.append(box)
        }
        return boxes
    }

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        guard let look, let storage = textStorage else { return }
        let range = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        storage.enumerateAttribute(.chatTag, in: NSRange(location: 0, length: storage.length)) {
            tag, place, _ in
            guard tag != nil, NSIntersectionRange(place, range).length > 0 else { return }
            for box in boxes(of: place) {
                let shape = NSBezierPath(
                    roundedRect: box.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0.5, dy: 0.5),
                    xRadius: 5, yRadius: 5)
                look.fill.setFill()
                shape.fill()
                look.border.setStroke()
                shape.stroke()
            }
        }
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt index: Int
    ) -> Bool {
        guard let storage = textStorage, index > 0, index < storage.length else { return true }
        var tag = NSRange()
        guard
            storage.attribute(
                .chatTag, at: index, longestEffectiveRange: &tag,
                in: NSRange(location: 0, length: storage.length)) != nil
        else { return true }
        return tag.location == index
    }
}
