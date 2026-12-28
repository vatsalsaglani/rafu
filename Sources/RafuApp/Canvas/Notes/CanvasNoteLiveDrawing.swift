import AppKit

// The drawing of a note in Edit mode, in one TextKit 2 text view.
//
// The text storage holds the Markdown source and nothing else. TextKit asks
// this object for a display paragraph for each source line. A display
// paragraph must have the same UTF-16 length as its source line, so a hidden
// sign keeps its characters and gets a near-zero font, and a substitute
// (bullet, check box, tab) replaces exactly one character. Offsets in the
// layout and offsets in the storage are therefore always equal.
//
// With live Markdown off, only a picture is drawn, below its line, and a link
// to an agent or a card, which is one pill; the rest is the styled source.

/// How a source line is drawn, beyond its text attributes.
nonisolated enum CanvasNoteDecoration: Equatable {
    case none
    case rule
    case quote
    case callout(CanvasNoteCallout, CanvasNoteLiveContext.Edge, hasIcon: Bool)
    case code(CanvasNoteLiveContext.Edge, language: String?)
    case row(columns: [CGFloat], isHeader: Bool, isLast: Bool)
    case separator(columns: [CGFloat], isLast: Bool)
    case picture(NSImage?, NSSize, caption: String)
    /// `![]()`: the frame that asks for a picture.
    case emptyFrame

    /// The space at the bottom of the line that a picture or a frame needs.
    static let pictureGap: CGFloat = 6
    static let frameHeight: CGFloat = 46

    static func captionFont(_ body: CGFloat) -> NSFont { .systemFont(ofSize: body * 0.84) }

    /// The space below a picture for its caption, three lines at most.
    static func captionHeight(_ caption: String, width: CGFloat, body: CGFloat) -> CGFloat {
        guard !caption.isEmpty else { return 0 }
        let font = captionFont(body)
        let line = ceil(NSAttributedString(string: "x", attributes: [.font: font]).size().height)
        let words = NSAttributedString(string: caption, attributes: [.font: font]).boundingRect(
            with: NSSize(width: max(20, width - 4), height: 0),
            options: [.usesLineFragmentOrigin])
        return min(3 * line, ceil(words.height)) + 4 + ceil(body * 0.2)
    }
}

/// One drawn source line. Holds what was hidden when it was made.
nonisolated final class CanvasNoteLiveParagraph: NSTextParagraph {
    var key: [Bool] = []
    var decoration: CanvasNoteDecoration = .none
    /// Offset of `[` in the line, when a check box replaces it.
    var checkboxOffset: Int?
    /// The links to agents and cards that are drawn as pills.
    var mentions: [CanvasNoteSyntax.Mention] = []
    fileprivate var kind: CanvasNoteLiveContext.Kind = .text
}

final class CanvasNoteLiveDrawing: NSObject, NSTextContentStorageDelegate,
    NSTextLayoutManagerDelegate, NSTextStorageDelegate
{
    /// A part of a line that is hidden unless the selection touches `owner`.
    private struct Hideable {
        var ranges: [NSRange]
        var owner: NSRange
        var substitute: Character?
        var checkbox: Bool?
    }

    private struct Plan {
        var text: NSMutableAttributedString
        var hideables: [Hideable] = []
        /// Offsets in the line. They never show their source.
        var mentions: [CanvasNoteSyntax.Mention] = []
        var decoration: CanvasNoteDecoration = .none
        /// When the source of the line shows, there is no drawing around it.
        var decorationWhenOpen: CanvasNoteDecoration = .none
        /// Space at the end of the line, for a picture.
        var space: CGFloat = 0
        /// The least height of the line while its signs are hidden.
        var hiddenHeight: CGFloat?
        /// Where the text of a list item starts.
        var hanging: CGFloat?
        var content = 0
    }

    private unowned let textView: CanvasNoteTextView
    private var style: CanvasNoteEditStyle
    /// Nil: the picture is not there yet, or it cannot be read.
    var picture: (CanvasNotePicture) -> NSImage? = { _ in nil }
    /// What the board has for a link.
    var node: (UUID) -> CanvasNoteNode = { _ in .card }
    private(set) var hidesSigns: Bool
    /// The icon at the start of the title is drawn above the text.
    var hidesTitleIcon = false { didSet { if hidesTitleIcon != oldValue { drawAgain() } } }
    private var context = CanvasNoteLiveContext()
    private var contextIsStale = true
    private var active: NSRange?
    private var cellWidths: [String: CGFloat] = [:]
    /// True while the pointer is down: the layout must not move below it.
    var isFrozen = false
    /// Counts for tests.
    private(set) var paragraphsMade = 0
    private(set) var invalidations = 0

    init(textView: CanvasNoteTextView, style: CanvasNoteEditStyle, hidesSigns: Bool) {
        self.textView = textView
        self.style = style
        self.hidesSigns = hidesSigns
        super.init()
        textView.textStorage?.delegate = self
        textView.textContentStorage?.delegate = self
        textView.textLayoutManager?.delegate = self
        drawAgain()
    }

    /// Gives the text view back to TextKit.
    func stop() {
        textView.textContentStorage?.delegate = nil
        textView.textLayoutManager?.delegate = nil
        textView.textStorage?.delegate = nil
        invalidate(NSRange(location: 0, length: textView.textStorage?.length ?? 0))
    }

    func update(style: CanvasNoteEditStyle, hidesSigns: Bool) {
        guard style != self.style || hidesSigns != self.hidesSigns else { return }
        self.style = style
        self.hidesSigns = hidesSigns
        cellWidths = [:]
        drawAgain()
    }

    private func drawAgain() {
        contextIsStale = true
        rebuildContextIfNeeded()
        lastDrawnKinds = context.kinds
        active = wantedActive()
        invalidate(NSRange(location: 0, length: textView.textStorage?.length ?? 0))
    }

    // MARK: Selection and edits

    /// Source range whose signs show. Marked text counts as the caret. A
    /// selection over more than one line shows no signs, so Select All does
    /// not lay out the whole note again.
    private func wantedActive() -> NSRange? {
        var range = textView.selectedRange()
        if textView.hasMarkedText() { range = NSUnionRange(range, textView.markedRange()) }
        let source = textView.string as NSString
        guard NSMaxRange(range) <= source.length else { return nil }
        if range.length > 0,
            source.rangeOfCharacter(from: .newlines, options: [], range: range).location
                != NSNotFound
        {
            return nil
        }
        return range
    }

    /// Draws again only the lines whose hidden parts change.
    func refresh() {
        guard hidesSigns, !isFrozen, !textView.hasMarkedText(),
            let storage = textView.textStorage, storage.editedMask.isEmpty
        else { return }
        rebuildContextIfNeeded()
        let old = active
        active = wantedActive()
        for line in linesTouched(by: old).union(linesTouched(by: active)).sorted() {
            guard let shown = paragraph(atLine: line) else { continue }
            let range = context.range(of: line)
            if shown.key != key(for: plan(for: range).hideables) { invalidate(range) }
        }
        checkVisibleLines()
    }

    /// Last check: each visible line must show what it would show if it were
    /// made now. This finds a line that the bookkeeping above missed, for
    /// example a table that lost its first row while it was open.
    @discardableResult
    func checkVisibleLines() -> Bool {
        guard hidesSigns, !isFrozen, !textView.hasMarkedText(), !context.starts.isEmpty,
            !contextIsStale, textView.textStorage?.editedMask.isEmpty == true
        else { return false }
        let touched = linesTouched(by: active)
        var stale: [NSRange] = []
        forEachVisibleLine { paragraph, offset, _ in
            let line = context.line(at: offset)
            let range = context.range(of: line)
            if paragraph.kind != context.kinds[line] {
                stale.append(range)
            } else if touched.contains(line) || paragraph.key.contains(true),
                paragraph.key != key(for: plan(for: range).hideables)
            {
                stale.append(range)
            }
        }
        stale.forEach(invalidate)
        return !stale.isEmpty
    }

    private func forEachVisibleLine(
        _ body: (CanvasNoteLiveParagraph, Int, NSTextLayoutFragment) -> Void
    ) {
        guard let manager = textView.textLayoutManager, let content = textView.textContentStorage,
            let viewport = manager.textViewportLayoutController.viewportRange
        else { return }
        var fragments: [NSTextLayoutFragment] = []
        manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard
                fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedDescending
            else { return false }
            fragments.append(fragment)
            return true
        }
        for fragment in fragments {
            guard let paragraph = fragment.textElement as? CanvasNoteLiveParagraph else { continue }
            let offset = content.offset(
                from: content.documentRange.location, to: fragment.rangeInElement.location)
            guard offset != NSNotFound, offset < (textView.textStorage?.length ?? 0) else {
                continue
            }
            body(paragraph, offset, fragment)
        }
    }

    /// Call after each text change. A new fence, or a table cell that changes
    /// a column width, changes how other lines draw.
    func textDidChange() {
        let before = lastDrawnKinds
        rebuildContextIfNeeded()
        let after = context.kinds
        lastDrawnKinds = after
        defer { edited = nil }
        if let edited, !after.isEmpty {
            // TextKit makes the lines inside the edit again. The first and the
            // last line can keep their old drawing (an edit that ends with a
            // line break does not touch the next line), so ask what they show.
            // Each other line keeps its old drawing: compare its old kind.
            let first = context.line(at: edited.location)
            let last = context.line(at: NSMaxRange(edited))
            for line in after.indices {
                if line >= first, line <= last {
                    if line == first || line == last, let shown = paragraph(atLine: line),
                        shown.kind != after[line]
                    {
                        invalidate(context.range(of: line))
                    }
                    continue
                }
                let old = line < first ? line : line - after.count + before.count
                guard !before.indices.contains(old) || before[old] != after[line],
                    hidesSigns || isPicture(after[line]) || hasMention(context.range(of: line))
                        || before.indices.contains(old) && isPicture(before[old])
                else { continue }
                // Table source has no columns; it is drawn again at close.
                if case .row = after[line], let shown = paragraph(atLine: line),
                    case .row = shown.kind, shown.key.first == true
                {
                    continue
                }
                invalidate(context.range(of: line))
            }
        }
        refresh()
    }

    private var lastDrawnKinds: [CanvasNoteLiveContext.Kind] = []
    /// Text changed since the last `textDidChange`, in offsets of the new text.
    private var edited: NSRange?

    private func hasMention(_ range: NSRange) -> Bool {
        let source = textView.string as NSString
        return NSMaxRange(range) <= source.length
            && source.range(of: CanvasNoteSyntax.mentionStart, options: [], range: range).location
                != NSNotFound
    }

    /// An agent or a card of the board came, changed or went away.
    func drawMentionsAgain() {
        guard textView.textStorage?.editedMask.isEmpty == true else { return }
        rebuildContextIfNeeded()
        for line in context.kinds.indices where hasMention(context.range(of: line)) {
            invalidate(context.range(of: line))
        }
    }

    /// The links in the line at `offset`, in offsets of the text.
    func mentions(near offset: Int) -> [CanvasNoteSyntax.Mention] {
        rebuildContextIfNeeded()
        guard !context.starts.isEmpty else { return [] }
        let range = context.range(of: context.line(at: offset))
        guard hasMention(range) else { return [] }
        return plan(for: range).mentions.map { $0.moved(by: range.location) }
    }

    /// The space below the last line, when it has a picture and no line break.
    var endSpace: CGFloat {
        guard textView.textStorage?.editedMask.isEmpty == true else { return 0 }
        rebuildContextIfNeeded()
        guard let last = context.kinds.last, isPicture(last),
            textView.string.last?.isNewline == false
        else { return 0 }
        return plan(for: context.range(of: context.kinds.count - 1)).space
    }

    /// The empty frame of the line at `offset`: the range of `![]()`.
    func emptyFrame(at offset: Int) -> NSRange? {
        rebuildContextIfNeeded()
        guard !context.starts.isEmpty else { return nil }
        let line = context.line(at: offset)
        guard case .picture(let picture) = context.kinds[line], picture.path.isEmpty else {
            return nil
        }
        // The empty line after the last line break is not a line here.
        let range = context.range(of: line)
        let end = (textView.string as NSString).substring(with: range).last?.isNewline == true
        return end && offset >= NSMaxRange(range) ? nil : range
    }

    private func isPicture(_ kind: CanvasNoteLiveContext.Kind) -> Bool {
        if case .picture = kind { true } else { false }
    }

    /// Makes TextKit ask for new display paragraphs. It reports an attribute
    /// edit that changes no attribute: no undo step, no text change.
    /// `NSTextLayoutManager.invalidateLayout(for:)` is not enough, because it
    /// keeps the old `NSTextParagraph`.
    private func invalidate(_ range: NSRange) {
        guard range.length > 0, let storage = textView.textStorage else { return }
        invalidations += 1
        storage.beginEditing()
        storage.edited(.editedAttributes, range: range, changeInLength: 0)
        storage.endEditing()
    }

    /// The pictures get another size with another width of the text, and a new
    /// drawing when they are loaded.
    func drawPicturesAgain() {
        guard textView.textStorage?.editedMask.isEmpty == true else { return }
        rebuildContextIfNeeded()
        for line in context.kinds.indices where isPicture(context.kinds[line]) {
            invalidate(context.range(of: line))
        }
    }

    /// The pictures of the text, one for each path.
    var pictures: [CanvasNotePicture] {
        rebuildContextIfNeeded()
        return context.kinds.compactMap {
            if case .picture(let picture) = $0, !picture.path.isEmpty { picture } else { nil }
        }
    }

    func textStorage(
        _ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        contextIsStale = true
        if let old = edited {
            let end =
                NSMaxRange(old) >= editedRange.location ? NSMaxRange(old) + delta : NSMaxRange(old)
            let start = min(old.location, editedRange.location)
            edited = NSRange(
                location: start, length: max(end, NSMaxRange(editedRange)) - start)
        } else {
            edited = editedRange
        }
        // Keep the last active range on the same text while the view moves
        // its selection.
        if let range = active, range.location >= editedRange.location {
            active = NSRange(location: max(editedRange.location, range.location + delta), length: 0)
        }
    }

    // MARK: Lines

    private func linesTouched(by range: NSRange?) -> Set<Int> {
        guard let range, !context.starts.isEmpty else { return [] }
        return Set(context.group(of: context.line(at: range.location)))
    }

    func paragraph(atOffset offset: Int) -> CanvasNoteLiveParagraph? {
        rebuildContextIfNeeded()
        return context.starts.isEmpty ? nil : paragraph(atLine: context.line(at: offset))
    }

    private func paragraph(atLine index: Int) -> CanvasNoteLiveParagraph? {
        guard let content = textView.textContentStorage, let manager = textView.textLayoutManager,
            let location = content.location(
                content.documentRange.location, offsetBy: context.starts[index])
        else { return nil }
        return manager.textLayoutFragment(for: location)?.textElement as? CanvasNoteLiveParagraph
    }

    private func rebuildContextIfNeeded() {
        guard contextIsStale else { return }
        contextIsStale = false
        guard
            hidesSigns || textView.string.contains("![")
                || textView.string.contains(CanvasNoteSyntax.mentionStart)
        else {
            context = CanvasNoteLiveContext()
            return
        }
        context = CanvasNoteLiveContext(textView.string) { measure($0, isHeader: $1) }
        if lastDrawnKinds.isEmpty { lastDrawnKinds = context.kinds }
    }

    private func measure(_ cell: String, isHeader: Bool) -> CGFloat {
        let name = (isHeader ? "#" : "|") + cell
        if let known = cellWidths[name] { return known }
        if cellWidths.count > 4_096 { cellWidths.removeAll() }
        let width = (cell as NSString).size(withAttributes: [.font: tableFont(isHeader)]).width
        cellWidths[name] = max(64, ceil(width) + 19)
        return cellWidths[name] ?? 64
    }

    private func tableFont(_ isHeader: Bool) -> NSFont {
        .systemFont(
            ofSize: style.baseSize * 0.92, weight: isHeader ? CanvasNoteLayout.heavy : .regular)
    }

    // MARK: Display paragraph

    func textContentStorage(
        _ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange
    ) -> NSTextParagraph? {
        rebuildContextIfNeeded()
        guard !context.starts.isEmpty else { return nil }
        let kind = context.kinds[context.line(at: range.location)]
        guard hidesSigns || isPicture(kind) || hasMention(range) else { return nil }
        paragraphsMade += 1
        let plan = plan(for: range)
        let text = plan.text
        let key = key(for: plan.hideables)
        let isOpen = key.first == true
        var checkbox: Int?
        for (item, isShown) in zip(plan.hideables, key) where !isShown {
            for part in item.ranges {
                let local = NSRange(location: part.location - range.location, length: part.length)
                text.addAttributes(Self.hidden, range: local)
            }
            guard let first = item.ranges.first.map({ $0.location - range.location }) else {
                continue
            }
            let place = NSRange(location: first, length: 1)
            if let substitute = item.substitute {
                let style = text.attribute(.paragraphStyle, at: first, effectiveRange: nil)
                text.replaceCharacters(in: place, with: String(substitute))
                text.setAttributes(self.style.baseAttributes, range: place)
                text.addAttribute(.foregroundColor, value: self.style.secondary, range: place)
                if let style { text.addAttribute(.paragraphStyle, value: style, range: place) }
            }
            if let isDone = item.checkbox {
                checkbox = first
                text.replaceCharacters(in: place, with: "\u{FFFC}")
                text.setAttributes(
                    [.attachment: checkboxAttachment(isDone), .font: style.baseFont],
                    range: place)
            }
        }
        for mention in plan.mentions { draw(mention, in: text) }
        let whole = NSRange(location: 0, length: text.length)
        var isHiddenLine = false
        if let height = plan.hiddenHeight, !isOpen {
            isHiddenLine = true
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = height
            paragraph.maximumLineHeight = height
            text.addAttribute(.paragraphStyle, value: paragraph, range: whole)
        }
        if let hanging = plan.hanging, plan.content > 0, plan.content <= text.length {
            hang(text, at: hanging, content: plan.content)
        }
        if plan.space > 0 {
            // The picture has its own space after the line, so it stays in
            // place when the source line opens above it.
            let paragraph = NSMutableParagraphStyle()
            if isHiddenLine { paragraph.maximumLineHeight = 1 }
            paragraph.paragraphSpacing = plan.space
            text.addAttribute(.paragraphStyle, value: paragraph, range: whole)
        }
        assert(text.length == range.length)
        let result = CanvasNoteLiveParagraph(attributedString: text)
        result.key = key
        result.kind = kind
        result.checkboxOffset = checkbox
        result.mentions = plan.mentions
        result.decoration = isOpen ? plan.decorationWhenOpen : plan.decoration
        return result
    }

    static let hidden: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 0.01), .foregroundColor: NSColor.clear,
        .backgroundColor: NSColor.clear, .kern: 0,
    ]

    /// Puts the text of a list item at the same place as in Read mode. The
    /// signs before it keep their width.
    private func hang(_ text: NSMutableAttributedString, at place: CGFloat, content: Int) {
        let prefix = text.attributedSubstring(from: NSRange(location: 0, length: content))
        let width = prefix.size().width
        let old =
            text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let paragraph =
            (old ?? .default).mutableCopy() as? NSMutableParagraphStyle
            ?? NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = max(0, place - width)
        paragraph.headIndent = max(place, width)
        text.addAttribute(
            .paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
    }

    /// The pill takes the first character; the others are hidden.
    private func draw(_ mention: CanvasNoteSyntax.Mention, in text: NSMutableAttributedString) {
        guard mention.range.length > 1, NSMaxRange(mention.range) <= text.length else { return }
        let first = NSRange(location: mention.range.location, length: 1)
        let paragraph = text.attribute(.paragraphStyle, at: first.location, effectiveRange: nil)
        let node = node(mention.node)
        if case .missing = node {
            text.addAttributes(Self.hidden, range: mention.range)
            text.setAttributes(style.baseAttributes, range: mention.label)
            text.addAttribute(.foregroundColor, value: style.muted, range: mention.label)
            if let paragraph {
                text.addAttribute(.paragraphStyle, value: paragraph, range: mention.range)
            }
            return
        }
        text.replaceCharacters(in: first, with: "\u{FFFC}")
        text.addAttributes(Self.hidden, range: mention.range)
        text.setAttributes(
            [
                .attachment: CanvasNoteNodePill.attachment(
                    mention.name, node, style,
                    maximumWidth: (textView.textContainer?.size.width ?? 400) - 60),
                .font: style.baseFont,
            ], range: first)
        if let paragraph {
            text.addAttribute(.paragraphStyle, value: paragraph, range: mention.range)
        }
    }

    private func checkboxAttachment(_ isDone: Bool) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        let side = style.baseSize * 1.05
        let style = style
        attachment.image = NSImage(size: NSSize(width: side, height: side), flipped: true) {
            let box = NSBezierPath(
                roundedRect: $0.insetBy(dx: 0.75, dy: 0.75), xRadius: 3.25, yRadius: 3.25)
            box.lineWidth = 1.5
            (isDone ? style.accent : style.borderStrong).setStroke()
            if isDone {
                style.accent.setFill()
                box.fill()
            }
            box.stroke()
            guard isDone else { return true }
            let unit = side * 0.8 / 1.05 / 12
            let inset = (side - 12 * unit) / 2
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: inset + 2.6 * unit, y: inset + 6.3 * unit))
            mark.line(to: NSPoint(x: inset + 4.9 * unit, y: inset + 8.6 * unit))
            mark.line(to: NSPoint(x: inset + 9.4 * unit, y: inset + 3.6 * unit))
            mark.lineWidth = side / 9
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            style.onAccent.setStroke()
            mark.stroke()
            return true
        }
        attachment.bounds = CGRect(x: 0, y: -side * 0.16, width: side, height: side)
        return attachment
    }

    private func key(for hideables: [Hideable]) -> [Bool] {
        guard let active else { return hideables.map { _ in false } }
        return hideables.map {
            active.location <= NSMaxRange($0.owner) && NSMaxRange(active) >= $0.owner.location
        }
    }

    // MARK: Plans

    /// The styled source of the storage, and what is hidden or drawn on it.
    private func plan(for range: NSRange) -> Plan {
        guard let storage = textView.textStorage, NSMaxRange(range) <= storage.length else {
            return Plan(text: NSMutableAttributedString())
        }
        var plan = Plan(
            text: NSMutableAttributedString(
                attributedString: storage.attributedSubstring(from: range)))
        guard !context.starts.isEmpty else { return plan }
        let source = plan.text.string as NSString
        let end = source.rangeOfCharacter(from: .newlines).location
        let length = end == NSNotFound ? range.length : end
        let line = NSRange(location: range.location, length: length)
        guard length > 0, length <= CanvasNoteLiveContext.maximumLineLength else { return plan }
        let whole = NSRange(location: 0, length: plan.text.length)
        let kind = context.kinds[context.line(at: range.location)]
        switch kind {
        case .fence, .code, .rule, .picture, .label: break
        case .row, .separator: if !hidesSigns { fallthrough }
        default: plan.mentions = CanvasNoteSyntax.mentions(in: source.substring(to: length))
        }
        guard hidesSigns || isPicture(kind) else { return plan }
        switch kind {
        case .text: inline(&plan, source, line, from: 0)
        case .heading(let level, let isTitle):
            var hashes = 0
            while hashes < length, source.character(at: hashes) == 32 { hashes += 1 }
            hashes += level
            while hashes < length, source.character(at: hashes) == 32 { hashes += 1 }
            plan.hideables.append(
                Hideable(
                    ranges: [NSRange(location: range.location, length: hashes)], owner: line))
            if isTitle, hidesTitleIcon,
                let icon = CanvasNoteTitleIcon.find(in: source.substring(to: length))
            {
                plan.hideables[0].ranges = [
                    NSRange(location: range.location, length: NSMaxRange(icon.range))
                ]
            }
            inline(&plan, source, line, from: hashes)
        case .item(let depth, let marker, let content, let check, let isDone):
            item(&plan, line, depth: depth, marker, content, check, isDone)
            inline(&plan, source, line, from: content)
        case .quote:
            let width = quoteWidth(source, length)
            let sign = NSRange(location: range.location, length: width)
            plan.hideables = [Hideable(ranges: [sign], owner: sign)]
            plan.decoration = .quote
            plan.decorationWhenOpen = .quote
            indent(&plan, by: 14.5)
            inline(&plan, source, line, from: width)
        case .label(let kind, let isLast):
            plan.hideables = [Hideable(ranges: [line], owner: line)]
            let edge = CanvasNoteLiveContext.Edge(isFirst: true, isLast: isLast)
            plan.decoration = .callout(kind, edge, hasIcon: isLast)
            plan.decorationWhenOpen = .callout(kind, edge, hasIcon: isLast)
            plan.hiddenHeight = isLast ? 38 : 13
            indent(&plan, by: 41, top: 13, bottom: isLast ? 13 : 2)
        case .callout(let kind, let isFirst, let isLast):
            let width = quoteWidth(source, length)
            let sign = NSRange(location: range.location, length: width)
            plan.hideables = [Hideable(ranges: [sign], owner: sign)]
            plan.decoration = .callout(
                kind, .init(isFirst: false, isLast: isLast), hasIcon: isFirst)
            plan.decorationWhenOpen = plan.decoration
            indent(&plan, by: 41, bottom: isLast ? 13 : 2)
            inline(&plan, source, line, from: width)
        case .fence(let edge):
            plan.hideables = [Hideable(ranges: [line], owner: line)]
            plan.decoration = .code(edge, language: nil)
            plan.decorationWhenOpen = plan.decoration
            plan.hiddenHeight = 13
            indent(&plan, by: 12, top: edge.isFirst ? 13 : 0, bottom: edge.isLast ? 13 : 2)
        case .code(let edge, let language):
            plan.decoration = .code(edge, language: language)
            indent(&plan, by: 12, bottom: edge.isLast ? 13 : 2)
        case .row(let row, let isLast, let columns):
            tableRow(&plan, source, line, row: row, isLast: isLast, columns: columns)
        case .separator(let isLast, let columns):
            plan.hideables = [Hideable(ranges: [line], owner: tableOwner(range.location))]
            plan.decoration = .separator(columns: columns, isLast: isLast)
            plan.hiddenHeight = 1
        case .rule:
            plan.hideables = [Hideable(ranges: [line], owner: line)]
            plan.decoration = .rule
            plan.hiddenHeight = 22
        case .picture(let picture):
            self.picture(&plan, picture, line)
        }
        if plan.text.length != whole.length { plan.text = NSMutableAttributedString() }
        return plan
    }

    private func quoteWidth(_ source: NSString, _ length: Int) -> Int {
        var width = 0
        while width < length, source.character(at: width) == 32 { width += 1 }
        if width < length, source.character(at: width) == 62 { width += 1 }
        if width < length, source.character(at: width) == 32 { width += 1 }
        return width
    }

    /// Both edges of the text, and the space of the box above and below it.
    private func indent(
        _ plan: inout Plan, by space: CGFloat, top: CGFloat = 0, bottom: CGFloat = 2
    ) {
        let whole = NSRange(location: 0, length: plan.text.length)
        let old =
            plan.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        guard let paragraph = (old ?? .default).mutableCopy() as? NSMutableParagraphStyle else {
            return
        }
        paragraph.firstLineHeadIndent = space
        paragraph.headIndent = space
        paragraph.tailIndent = -11
        paragraph.paragraphSpacingBefore = top
        paragraph.paragraphSpacing = bottom
        plan.text.addAttribute(.paragraphStyle, value: paragraph, range: whole)
    }

    private func item(
        _ plan: inout Plan, _ line: NSRange, depth: Int, _ marker: Int, _ content: Int,
        _ check: Int?, _ isDone: Bool
    ) {
        let base = style.baseSize
        let start = line.location
        plan.content = content
        let sign = NSRange(location: start + marker, length: content - marker)
        let left = CGFloat(depth) * style.layout.markerWidth
        if marker > 0 {
            plan.hideables.append(
                Hideable(
                    ranges: [NSRange(location: start, length: marker)],
                    owner: NSRange(location: start, length: content)))
        }
        if let check {
            plan.hanging = left + base * 1.7
            // `[` is the box; the rest of the marker is hidden.
            plan.hideables.append(
                Hideable(
                    ranges: [
                        NSRange(location: start + check, length: 3),
                        NSRange(location: start + marker, length: check - marker),
                    ], owner: sign, checkbox: isDone))
            space(&plan, after: content, base * 0.22)
        } else {
            plan.hanging = left + style.layout.markerWidth
            space(&plan, after: content, base * 0.3)
            let first = (plan.text.string as NSString).character(at: marker)
            if first == 45 || first == 42 || first == 43 {
                plan.hideables.append(
                    Hideable(
                        ranges: [NSRange(location: start + marker, length: 1)],
                        owner: NSRange(location: start + marker, length: 1), substitute: "•"))
            }
        }
    }

    /// More space after the last character of the marker.
    private func space(_ plan: inout Plan, after content: Int, _ width: CGFloat) {
        guard content > 0, content <= plan.text.length else { return }
        plan.text.addAttribute(
            .kern, value: width, range: NSRange(location: content - 1, length: 1))
    }

    /// The signs of bold, italic, code, strikethrough, highlight and links.
    private func inline(_ plan: inout Plan, _ source: NSString, _ line: NSRange, from start: Int) {
        guard start < line.length else { return }
        let part = source.substring(
            with: NSRange(location: start, length: line.length - start))
        let base = line.location + start
        func global(_ range: NSRange) -> NSRange {
            NSRange(location: base + range.location, length: range.length)
        }
        for sign in CanvasNoteSyntax.inlineSigns(in: part)
        where !plan.mentions.contains(where: {
            $0.range.location + line.location == global(sign.whole).location
        }) {
            plan.hideables.append(
                Hideable(ranges: sign.signs.map(global), owner: global(sign.whole)))
        }
    }

    /// The caret after the last line break of a table is not in it.
    private func tableOwner(_ offset: Int) -> NSRange {
        let group = context.group(of: context.line(at: offset))
        let start = context.starts[group.lowerBound]
        let last = context.range(of: group.upperBound - 1)
        let hasBreak = NSMaxRange(last) < context.length || group.upperBound < context.starts.count
        return NSRange(
            location: start, length: max(0, NSMaxRange(last) - start - (hasBreak ? 1 : 0)))
    }

    /// Each pipe becomes one tab with a tab stop at the edge of the column, so
    /// cell text is real laid-out text. A cell cannot wrap.
    private func tableRow(
        _ plan: inout Plan, _ source: NSString, _ line: NSRange, row: Int, isLast: Bool,
        columns: [CGFloat]
    ) {
        let owner = tableOwner(line.location)
        let hideable = Hideable(ranges: [], owner: owner)
        plan.hideables = [hideable]
        plan.decoration = .row(columns: columns, isHeader: row == 0, isLast: isLast)
        guard key(for: [hideable]) != [true] else { return }
        let whole = NSRange(location: 0, length: plan.text.length)
        plan.text.addAttributes(
            [.font: tableFont(row == 0), .foregroundColor: style.text], range: whole)
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = columns.map { NSTextTab(textAlignment: .left, location: $0 + 9) }
        paragraph.paragraphSpacingBefore = row == 0 ? 12 : 6
        paragraph.paragraphSpacing = isLast ? 12 : 6
        paragraph.lineBreakMode = .byClipping
        plan.text.addAttribute(.paragraphStyle, value: paragraph, range: whole)
        for index in 0..<line.length {
            let unit = source.character(at: index)
            let part = NSRange(location: index, length: 1)
            if unit == 124 {
                plan.text.replaceCharacters(in: part, with: "\t")
            } else if unit == 32,
                index == 0 || source.character(at: index - 1) == 124
                    || index + 1 == line.length || source.character(at: index + 1) == 124
            {
                plan.text.addAttributes(Self.hidden, range: part)
            }
        }
    }

    private func picture(_ plan: inout Plan, _ picture: CanvasNotePicture, _ line: NSRange) {
        if hidesSigns { plan.hideables = [Hideable(ranges: [line], owner: line)] }
        let gap = CanvasNoteDecoration.pictureGap
        guard !picture.path.isEmpty else {
            plan.decoration = .emptyFrame
            plan.decorationWhenOpen = .emptyFrame
            if hidesSigns { plan.hiddenHeight = 1 }
            // The box is what the user works with, not its source.
            plan.text.addAttribute(
                .foregroundColor, value: style.muted,
                range: NSRange(location: 0, length: plan.text.length))
            plan.space = CanvasNoteDecoration.frameHeight + 2 * gap
            return
        }
        let image = self.picture(picture)
        let size = pictureSize(picture, image?.size)
        let caption = hidesSigns ? picture.caption : ""
        plan.decoration = .picture(image, size, caption: caption)
        plan.decorationWhenOpen = plan.decoration
        if hidesSigns { plan.hiddenHeight = 1 }
        plan.space =
            size.height + 2 * gap
            + CanvasNoteDecoration.captionHeight(
                caption, width: size.width, body: style.baseSize)
    }

    /// The card shows each picture in the full width, not higher than 92.
    private func pictureSize(_ picture: CanvasNotePicture, _ image: NSSize?) -> NSSize {
        let isCard = style.layout.isCard
        let width = max(
            40,
            (textView.textContainer?.size.width ?? 400) * (isCard ? 1 : picture.width.share))
        guard let image, image.width > 0, image.height > 0 else {
            return NSSize(width: width, height: 44)
        }
        let height = width * image.height / image.width
        return NSSize(width: width, height: isCard ? min(92, height) : min(1_200, height))
    }

    // MARK: Fragments

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        guard let paragraph = textElement as? CanvasNoteLiveParagraph,
            paragraph.decoration != .none
        else {
            return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        }
        let fragment = CanvasNoteLiveFragment(
            textElement: textElement, range: textElement.elementRange)
        fragment.decoration = paragraph.decoration
        fragment.style = style
        let text = paragraph.attributedString
        if text.length > 0 {
            let spacing = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            fragment.space = (spacing as? NSParagraphStyle)?.paragraphSpacing ?? 0
            fragment.isUnterminated = text.string.last?.isNewline == false
        }
        fragment.icons = Dictionary(
            uniqueKeysWithValues: [CanvasNoteIcon.note, .tip, .warning, .image].map {
                ($0, $0.image)
            })
        return fragment
    }

    // MARK: Things to click

    struct Widget {
        enum Kind: Equatable {
            case picture(CanvasNotePicture)
            case checkbox(isDone: Bool, label: String)
            /// The icon of a callout.
            case callout(CanvasNoteCallout)
            case emptyFrame
            /// A link to an agent or a card of the board.
            case mention(CanvasNoteSyntax.Mention, CanvasNoteNode)
        }
        let kind: Kind
        /// The start of the line, or the `[` of a box.
        let offset: Int
        /// Text view coordinates.
        let frame: CGRect
    }

    /// Pictures, check boxes and callout icons in the lines that are laid out.
    func visibleWidgets() -> [Widget] {
        let origin = textView.textContainerOrigin
        let text = textView.string as NSString
        var result: [Widget] = []
        forEachVisibleLine { element, offset, fragment in
            var frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            if let own = fragment as? CanvasNoteLiveFragment { frame.size.height = own.ownHeight }
            for mention in element.mentions {
                let node = self.node(mention.node)
                let part = if case .missing = node { mention.label } else { mention.range }
                guard let place = self.frame(of: part, in: fragment) else { continue }
                result.append(
                    Widget(
                        kind: .mention(mention, node), offset: offset + mention.range.location,
                        frame: place.offsetBy(dx: origin.x, dy: origin.y)))
            }
            if let box = element.checkboxOffset,
                let place = self.frame(
                    of: NSRange(location: box, length: 1), in: fragment)
            {
                let range = NSRange(location: offset, length: element.attributedString.length)
                let source = text.substring(with: range)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(
                    Widget(
                        kind: .checkbox(
                            isDone: text.character(at: offset + box + 1) != 32,
                            label: source.components(separatedBy: "] ").dropFirst()
                                .joined(separator: "] ")),
                        offset: offset + box, frame: place.offsetBy(dx: origin.x, dy: origin.y)))
            }
            switch element.decoration {
            case .picture(_, let size, let caption):
                guard case .picture(let picture) = element.kind else { return }
                let below = CanvasNoteDecoration.captionHeight(
                    caption, width: size.width, body: self.style.baseSize)
                result.append(
                    Widget(
                        kind: .picture(picture), offset: offset,
                        frame: CGRect(
                            x: origin.x,
                            y: frame.maxY - size.height - CanvasNoteDecoration.pictureGap - below,
                            width: size.width, height: size.height)))
            case .emptyFrame:
                result.append(
                    Widget(
                        kind: .emptyFrame, offset: offset,
                        frame: CGRect(
                            x: origin.x,
                            y: frame.maxY - CanvasNoteDecoration.frameHeight
                                - CanvasNoteDecoration.pictureGap,
                            width: self.textView.textContainer?.size.width ?? frame.width,
                            height: CanvasNoteDecoration.frameHeight)))
            case .callout(let kind, let edge, hasIcon: true):
                result.append(
                    Widget(
                        kind: .callout(kind), offset: offset,
                        frame: CanvasNoteLiveFragment.iconFrame(isFirst: edge.isFirst)
                            .offsetBy(dx: origin.x, dy: frame.minY)))
            default: break
            }
        }
        return result
    }

    /// The part of `range` that is in its first text line.
    private func frame(of range: NSRange, in fragment: NSTextLayoutFragment) -> CGRect? {
        guard
            let line = fragment.textLineFragments.first(where: {
                NSLocationInRange(range.location, $0.characterRange)
            })
        else { return nil }
        let start = line.locationForCharacter(at: range.location)
        let end = line.locationForCharacter(
            at: min(NSMaxRange(range), NSMaxRange(line.characterRange) - 1))
        return CGRect(
            x: fragment.layoutFragmentFrame.minX + line.typographicBounds.minX + start.x,
            y: fragment.layoutFragmentFrame.minY + line.typographicBounds.minY,
            width: end.x - start.x, height: line.typographicBounds.height)
    }

    func widget(at point: CGPoint) -> Widget? {
        visibleWidgets().first {
            let isBox = if case .checkbox = $0.kind { true } else { false }
            return $0.frame.insetBy(dx: isBox ? -3 : 0, dy: isBox ? -3 : 0).contains(point)
        }
    }

    // MARK: VoiceOver

    /// The sign for a hidden character in the text for VoiceOver. It has no
    /// sound, and each range stays valid. It must never get into the note:
    /// `restored` puts the source back when a client writes the text again.
    static let silent = "\u{2060}"
    static let silentUnit: UInt16 = 0x2060

    /// Some part of the text does not show.
    var hidesText: Bool {
        hidesSigns || textView.string.contains(CanvasNoteSyntax.mentionStart)
    }

    /// The parts of `range` that are hidden now.
    private func hiddenRanges(in range: NSRange) -> [NSRange] {
        guard hidesSigns || hasMention(range), range.length > 0 else { return [] }
        rebuildContextIfNeeded()
        guard !context.starts.isEmpty else { return [] }
        var result: [NSRange] = []
        for index in context.line(at: range.location)...context.line(at: NSMaxRange(range) - 1) {
            let plan = plan(for: context.range(of: index))
            if case .picture = plan.decoration { continue }
            for mention in plan.mentions {
                let place = mention.moved(by: context.range(of: index).location)
                for part in place.signs {
                    let common = NSIntersectionRange(part, range)
                    if common.length > 0 { result.append(common) }
                }
            }
            for (item, isShown) in zip(plan.hideables, key(for: plan.hideables)) where !isShown {
                for part in item.ranges {
                    let common = NSIntersectionRange(part, range)
                    if common.length > 0 { result.append(common) }
                }
            }
        }
        return result.sorted { $0.location < $1.location }
    }

    /// Source text for VoiceOver with each hidden character silent.
    func spokenText(in range: NSRange) -> String {
        let source = textView.string as NSString
        guard NSMaxRange(range) <= source.length else { return "" }
        let result = NSMutableString(string: source.substring(with: range))
        for part in hiddenRanges(in: range) {
            result.replaceCharacters(
                in: NSRange(location: part.location - range.location, length: part.length),
                with: String(repeating: Self.silent, count: part.length))
        }
        return result as String
    }

    /// The text that an accessibility client writes in place of `range`, with
    /// the source in place of the silent signs that it read. When some of them
    /// are missing, no sign can be matched, and all go away.
    func restored(_ text: String, in range: NSRange) -> String {
        guard text.utf16.contains(Self.silentUnit) else { return text }
        let source = textView.string as NSString
        guard NSMaxRange(range) <= source.length else {
            return String(decoding: text.utf16.filter { $0 != Self.silentUnit }, as: UTF16.self)
        }
        let hidden = hiddenRanges(in: range).map { source.substring(with: $0) }.joined()
        var units = Array(text.utf16)
        let places = units.indices.filter { units[$0] == Self.silentUnit }
        let signs = Array(hidden.utf16)
        if places.count == signs.count {
            for (place, sign) in zip(places, signs) { units[place] = sign }
        } else {
            units.removeAll { $0 == Self.silentUnit }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
