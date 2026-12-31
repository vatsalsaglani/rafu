import AppKit

/// The text of one run of a reply: TextKit 2, read-only, with a selection across its
/// paragraphs. SwiftUI gives it its size, thus it has no scroll view of its own.
///
/// Never read `layoutManager` here: AppKit then goes back to TextKit 1 for good.
final class ChatReplyTextView: NSTextView {
    var openLink: ((URL) -> Void)?
    private let fragments = ChatReplyFragments()

    static func make() -> ChatReplyTextView {
        let view = ChatReplyTextView(usingTextLayoutManager: true)
        view.textLayoutManager?.delegate = view.fragments
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.allowsUndo = false
        view.importsGraphics = false
        view.usesFontPanel = false
        view.usesFindBar = false
        view.drawsBackground = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.writingToolsBehavior = .none
        view.displaysLinkToolTips = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        // `layout()` keeps the width of the container.
        view.textContainer?.widthTracksTextView = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.autoresizingMask = []
        // The run has the colour and the line of its links.
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        // No text colour: AppKit would also show the clear letters below the marks of a
        // list, and the code would lose its colours.
        view.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        // A drag of a file goes to the chat below it.
        view.unregisterDraggedTypes()
        return view
    }

    // MARK: Text

    /// Shows `text`. When it only got longer, the selection stays.
    func show(_ text: NSAttributedString) {
        guard let storage = textStorage, !storage.isEqual(to: text) else { return }
        let kept = selectedRanges
        let isLonger =
            storage.length > 0 && text.length >= storage.length
            && (text.string as NSString).substring(to: storage.length) == storage.string
        storage.setAttributedString(text)
        selectedRanges = isLonger ? kept : [NSValue(range: NSRange(location: 0, length: 0))]
    }

    /// The height of the text at `width`. It lays out all of the text: the layout of
    /// the visible part alone gives a height that is not right.
    func height(width: CGFloat) -> CGFloat {
        guard let manager = textLayoutManager, let container = textContainer else { return 0 }
        if container.size.width != width {
            container.size = CGSize(width: width, height: 0)
            // For a width that the view does not get, `layout()` sets it back.
            needsLayout = true
        }
        manager.ensureLayout(for: manager.documentRange)
        return ceil(manager.usageBoundsForTextContainer.height)
    }

    override func layout() {
        if let container = textContainer, container.size.width != bounds.width, bounds.width > 0 {
            container.size = CGSize(width: bounds.width, height: 0)
        }
        super.layout()
    }

    // MARK: Copy

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(
        to pboard: NSPasteboard, type: NSPasteboard.PasteboardType
    ) -> Bool {
        guard type == .string else { return false }
        let texts = selectedRanges.map { plainText(in: $0.rangeValue) }
        return pboard.setString(texts.joined(separator: "\n"), forType: .string)
    }

    /// The text with its line breaks and the marks of its lists.
    func plainText(in range: NSRange) -> String {
        guard let storage = textStorage else { return "" }
        let part = storage.attributedSubstring(
            from: NSIntersectionRange(range, NSRange(location: 0, length: storage.length)))
        let result = NSMutableString(string: part.string)
        part.enumerateAttribute(
            .chatReplyMark, in: NSRange(location: 0, length: part.length), options: .reverse
        ) { value, place, _ in
            guard let mark = value as? ChatReplyMark else { return }
            let end = NSMaxRange(place)
            if end < result.length, result.character(at: end) == 9 {
                result.replaceCharacters(in: NSRange(location: end, length: 1), with: " ")
            }
            let isLineStart = place.location == 0 || result.character(at: place.location - 1) == 10
            if isLineStart, mark.level > 1 {
                result.insert(String(repeating: "   ", count: mark.level - 1), at: place.location)
            }
        }
        return (result as String).replacingOccurrences(
            of: ChatReplyTextBuilder.lineSeparator, with: "\n")
    }

    // MARK: Links

    override func clicked(onLink link: Any, at charIndex: Int) {
        let url = link as? URL ?? (link as? String).flatMap { URL(string: $0) }
        if let url { openLink?(url) }
    }

    /// With Shift, AppKit makes the selection larger. On a link, Shift opens the
    /// address in the browser, as in the other text of the chat.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.shift), event.clickCount == 1, let link = link(at: event) {
            clicked(onLink: link.value, at: link.index)
            return
        }
        super.mouseDown(with: event)
    }

    private func link(at event: NSEvent) -> (value: Any, index: Int)? {
        let point = convert(event.locationInWindow, from: nil)
        guard let manager = textLayoutManager, let storage = textStorage,
            let fragment = manager.textLayoutFragment(for: point)
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        let inner = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        guard
            let line = fragment.textLineFragments.first(where: {
                $0.typographicBounds.contains(inner)
            })
        else { return nil }
        let index =
            manager.offset(
                from: manager.documentRange.location, to: fragment.rangeInElement.location)
            + line.characterIndex(
                for: CGPoint(
                    x: inner.x - line.typographicBounds.minX,
                    y: inner.y - line.typographicBounds.minY))
        guard index >= 0, index < storage.length,
            let value = storage.attribute(.link, at: index, effectiveRange: nil)
        else { return nil }
        return (value, index)
    }

    // MARK: Focus

    /// A click gives it the keyboard, and Tab goes past it as past other text.
    override var canBecomeKeyView: Bool { false }
}

/// Gives a paragraph with a mark or a rule the fragment that draws it.
private final class ChatReplyFragments: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else {
            return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        }
        var marks: [ChatReplyMark] = []
        var index = 0
        var range = NSRange()
        // The marks are at the start, with a tab after each one.
        while index < text.length {
            if let mark = text.attribute(.chatReplyMark, at: index, effectiveRange: &range)
                as? ChatReplyMark
            {
                marks.append(mark)
                index = NSMaxRange(range)
            } else if (text.string as NSString).character(at: index) == 9 {
                index += 1
            } else {
                break
            }
        }
        let rule =
            index < text.length
            ? text.attribute(.chatReplyRule, at: index, effectiveRange: nil) as? NSColor : nil
        marks.removeAll { $0.shape == .number }
        guard !marks.isEmpty || rule != nil else {
            return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        }
        let fragment = ChatReplyFragment(textElement: textElement, range: textElement.elementRange)
        fragment.marks = marks
        fragment.rule = rule
        return fragment
    }
}

/// Draws the marks of a list, and a line across the text.
private nonisolated final class ChatReplyFragment: NSTextLayoutFragment {
    var marks: [ChatReplyMark] = []
    var rule: NSColor?

    override var renderingSurfaceBounds: CGRect {
        let width = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
        return super.renderingSurfaceBounds.union(
            CGRect(
                x: -layoutFragmentFrame.minX, y: 0, width: width,
                height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let line = textLineFragments.first else { return }
        let left = point.x - layoutFragmentFrame.minX
        let top = point.y + line.typographicBounds.minY
        if let rule {
            let width = textLayoutManager?.textContainer?.size.width ?? 0
            context.setFillColor(rule.cgColor)
            context.fill(CGRect(x: left, y: top, width: width, height: 1))
        }
        for mark in marks {
            draw(mark, right: left + mark.edge, baseline: top + line.glyphOrigin.y, in: context)
        }
    }

    /// The sizes are those of the symbols in MarkdownUI.
    private func draw(
        _ mark: ChatReplyMark, right: CGFloat, baseline: CGFloat, in context: CGContext
    ) {
        let middle = baseline - NSFont.systemFont(ofSize: mark.size).capHeight / 2
        let side = (mark.size / 3).rounded()
        let box = CGRect(x: right - side - 0.5, y: middle - side / 2, width: side, height: side)
        context.setFillColor(mark.color.cgColor)
        context.setStrokeColor(mark.color.cgColor)
        switch mark.shape {
        case .number: break
        case .disc: context.fillEllipse(in: box)
        case .circle:
            let width = side / 9
            context.setLineWidth(width)
            context.strokeEllipse(in: box.insetBy(dx: width / 2, dy: width / 2))
        case .square: context.fill(box)
        case .box(let isDone):
            let side = (mark.size * 0.72).rounded()
            let box = CGRect(
                x: right - side - 1, y: middle - side / 2, width: side, height: side)
            let path = CGPath(
                roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 2, cornerHeight: 2,
                transform: nil)
            context.addPath(path)
            guard isDone else {
                context.setLineWidth(1)
                context.strokePath()
                return
            }
            context.setFillColor(mark.color.withAlphaComponent(0.3).cgColor)
            context.fillPath()
            context.setLineWidth(1.4)
            context.move(to: CGPoint(x: box.minX + side * 0.25, y: box.midY))
            context.addLine(to: CGPoint(x: box.minX + side * 0.43, y: box.maxY - side * 0.28))
            context.addLine(to: CGPoint(x: box.maxX - side * 0.24, y: box.minY + side * 0.28))
            context.strokePath()
        }
    }
}
