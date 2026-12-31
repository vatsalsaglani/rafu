import AppKit

/// The text of one run of a reply: TextKit 2, read-only, with a selection across its
/// paragraphs. SwiftUI gives it its size, thus it has no scroll view of its own.
///
/// Never read `layoutManager` here: AppKit then goes back to TextKit 1 for good.
final class ChatReplyTextView: NSTextView {
    var openLink: ((URL) -> Void)?
    /// Where the text is in the chat. Nil: it has no bar and no marks.
    var quoting: ChatReplyQuoting? {
        didSet {
            guard let quoting, quoting != oldValue else { return }
            quoting.model.selection.add(self)
        }
    }
    /// The colours of the marks and of the selection.
    var ink = ChatQuoteInk.standard {
        didSet {
            guard ink != oldValue else { return }
            selectedTextAttributes = [.backgroundColor: ink.selection]
            paint()
        }
    }
    var marks: [ChatQuoteMark] = [] {
        didSet { if marks != oldValue { paint() } }
    }
    private var isShowing = false
    private var isPainted = false
    /// The link below the pointer when the menu opened.
    private var menuLink: (value: Any, index: Int)?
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
        view.selectedTextAttributes = [.backgroundColor: view.ink.selection]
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
        isShowing = true
        storage.setAttributedString(text)
        selectedRanges = isLonger ? kept : [NSValue(range: NSRange(location: 0, length: 0))]
        isShowing = false
        paint()
        guard !isLonger, let selection = quoting?.model.selection else { return }
        // In a later turn: SwiftUI updates its views now.
        Task { [weak self] in if let self { selection.lost(self) } }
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

    // MARK: Selection

    override func setSelectedRanges(
        _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !isShowing, let quoting else { return }
        paint()
        quoting.model.selection.changed(in: self, isDone: !stillSelecting)
    }

    func clearSelection() {
        guard selectedRange().length > 0 else { return }
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
    }

    /// Nil when no letter is selected.
    var selectedPlace: ChatQuotePlace? { place(of: selectedRange()) }

    func place(of range: NSRange) -> ChatQuotePlace? {
        guard let quoting, range.length > 0, NSMaxRange(range) <= (string as NSString).length
        else { return nil }
        let words = (string as NSString).substring(with: range)
        guard !words.allSatisfy(\.isWhitespace) else { return nil }
        return ChatQuotePlace(spot: quoting.spot, range: range, words: words)
    }

    /// The text there is still the same.
    func has(_ place: ChatQuotePlace) -> Bool {
        NSMaxRange(place.range) <= (string as NSString).length
            && (string as NSString).substring(with: place.range) == place.words
    }

    /// The paragraphs, the items and the pieces of code.
    var blocks: [NSRange] {
        guard let textStorage else { return [] }
        var blocks: [NSRange] = []
        let all = NSRange(location: 0, length: textStorage.length)
        var index = 0
        while index < all.length {
            var range = NSRange()
            let block = textStorage.attribute(
                .chatReplyBlock, at: index, longestEffectiveRange: &range, in: all)
            if block != nil, place(of: range) != nil { blocks.append(range) }
            index = NSMaxRange(range)
        }
        return blocks
    }

    // MARK: Marks

    /// The colours of the marks and the text colour in them and in the selection. They
    /// are attributes of the layout manager: the text and its height do not change.
    private func paint() {
        guard let manager = textLayoutManager, let storage = textStorage else { return }
        let marks = marks.filter { has($0.place) }
        let selection = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard isPainted || !marks.isEmpty || !selection.isEmpty else { return }
        for key in [NSAttributedString.Key.backgroundColor, .foregroundColor] {
            manager.removeRenderingAttribute(key, for: manager.documentRange)
        }
        isPainted = !marks.isEmpty || !selection.isEmpty
        let words = storage.string as NSString
        func paint(_ range: NSRange, _ key: NSAttributedString.Key, _ color: NSColor) {
            storage.enumerateAttributes(in: range) { values, part, _ in
                // The marks of a list are clear letters with a drawing over them.
                let mark = values[.chatReplyMark] as? ChatReplyMark
                guard mark == nil || mark?.shape == .number, values[.chatReplyRule] == nil
                else { return }
                // The room between a mark and its text has no colour.
                var part = part
                while mark == nil, part.length > 0, words.character(at: part.location) == 9,
                    part.location == 0
                        || storage.attribute(
                            .chatReplyMark, at: part.location - 1, effectiveRange: nil) != nil
                {
                    part = NSRange(location: part.location + 1, length: part.length - 1)
                }
                guard part.length > 0, let span = textRange(part) else { return }
                manager.addRenderingAttribute(key, value: color, for: span)
            }
        }
        for mark in marks.sorted(by: { !$0.isHot && $1.isHot }) {
            paint(mark.place.range, .backgroundColor, mark.isHot ? ink.hot : ink.mark)
            paint(mark.place.range, .foregroundColor, ink.text)
        }
        for range in selection { paint(range, .foregroundColor, ink.text) }
        needsDisplay = true
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
        guard let manager = textLayoutManager,
            let start = manager.location(
                manager.documentRange.location, offsetBy: range.location),
            let end = manager.location(start, offsetBy: range.length)
        else { return nil }
        return NSTextRange(location: start, end: end)
    }

    /// The frames of a piece of text in this view, one for each line, at `width`.
    func frames(of range: NSRange, width: CGFloat? = nil) -> [CGRect] {
        guard let manager = textLayoutManager, let span = textRange(range) else { return [] }
        if let width { _ = height(width: width) }
        manager.ensureLayout(for: manager.documentRange)
        var frames: [CGRect] = []
        manager.enumerateTextSegments(in: span, type: .standard, options: [.rangeNotRequired]) {
            _, frame, _, _ in
            if frame.width > 0.5 { frames.append(frame) }
            return true
        }
        return frames
    }

    /// The top in the coordinates of the window.
    var top: CGFloat { convert(CGPoint.zero, to: nil).y }

    /// - Parameter isSmall: Only as far as the place needs.
    /// - Returns: False when the text is not there any more.
    @discardableResult
    func scroll(to place: ChatQuotePlace, isSmall: Bool = false) -> Bool {
        guard has(place), let first = frames(of: place.range).first else { return false }
        let all = frames(of: place.range).reduce(first) { $0.union($1) }
        if isSmall {
            scrollToVisible(all.insetBy(dx: 0, dy: -44))
        } else if !visibleRect.insetBy(dx: 0, dy: 20).contains(first) {
            // The start of the text goes near the top.
            let height = enclosingScrollView?.contentView.bounds.height ?? 200
            scrollToVisible(
                CGRect(
                    x: 0, y: first.minY - 80, width: 1, height: max(first.height, height - 20)))
        }
        return true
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
        // The button is up again. A click on a mark, and not a drag, opens its card.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.clickCount == 1, flags.isEmpty, selectedRange().length == 0, let quoting,
            link(at: event) == nil, let index = index(at: event),
            let mark = marks.first(where: {
                NSLocationInRange(index, $0.place.range) && has($0.place)
            })
        else { return }
        quoting.model.openComment(of: mark.number)
    }

    private func link(at event: NSEvent) -> (value: Any, index: Int)? {
        guard let index = index(at: event),
            let value = textStorage?.attribute(.link, at: index, effectiveRange: nil)
        else { return nil }
        return (value, index)
    }

    /// The character below the pointer. Nil when no letter is there.
    private func index(at event: NSEvent) -> Int? {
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
        return index >= 0 && index < storage.length ? index : nil
    }

    // MARK: Menu

    /// The actions of the bar, and "Open Link" of AppKit with the link path of the
    /// chat: a file opens beside the chat, and not in Finder.
    override func menu(for event: NSEvent) -> NSMenu? {
        // This also selects the word at the pointer.
        guard let menu = super.menu(for: event) else { return nil }
        menuLink = link(at: event)
        if menuLink != nil {
            let item = NSMenuItem(
                title: "Open Link", action: #selector(openLinkOfMenu(_:)), keyEquivalent: "")
            item.target = self
            let open = menu.items.firstIndex {
                $0.action.map(NSStringFromSelector)?.hasPrefix("_openLink") == true
            }
            if let open { menu.removeItem(at: open) }
            menu.insertItem(item, at: open ?? 0)
        }
        guard quoting != nil, selectedPlace != nil else { return menu }
        for (index, action) in ChatQuoteAction.allCases.enumerated() {
            let item = NSMenuItem(
                title: action.title, action: #selector(quoteFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.insertItem(item, at: index)
        }
        menu.insertItem(.separator(), at: ChatQuoteAction.allCases.count)
        return menu
    }

    @objc private func openLinkOfMenu(_ sender: Any?) {
        if let menuLink { clicked(onLink: menuLink.value, at: menuLink.index) }
    }

    @objc private func quoteFromMenu(_ sender: NSMenuItem) {
        guard ChatQuoteAction.allCases.indices.contains(sender.tag) else { return }
        quoting?.model.perform(ChatQuoteAction.allCases[sender.tag])
    }

    // MARK: Focus

    /// A click gives it the keyboard, and Tab goes past it as past other text.
    override var canBecomeKeyView: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let selection = quoting?.model.selection else { return }
        if window == nil {
            Task { [weak self] in if let self { selection.lost(self) } }
        } else {
            selection.add(self)
        }
    }

    /// The bar and the card are over the text, and they have the arrow.
    override func mouseMoved(with event: NSEvent) {
        if isBelowAnotherView(event) { NSCursor.arrow.set() } else { super.mouseMoved(with: event) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isBelowAnotherView(event) {
            NSCursor.arrow.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    private func isBelowAnotherView(_ event: NSEvent) -> Bool {
        guard quoting?.model.selection.hasFloat == true, let content = window?.contentView
        else { return false }
        let point = content.superview?.convert(event.locationInWindow, from: nil)
        return content.hitTest(point ?? event.locationInWindow) !== self
    }

    // MARK: Keys

    /// The keys of the frame around a block, and Escape for each selection.
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        if flags.isEmpty, let quoting,
            quoting.model.pressInReply(event, isShift: event.modifierFlags.contains(.shift))
        {
            return
        }
        super.keyDown(with: event)
    }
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
