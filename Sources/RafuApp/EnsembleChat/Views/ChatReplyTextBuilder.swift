import AppKit
import RafuCore

/// The fonts and the colours of the text of a reply.
nonisolated struct ChatReplyTextStyle: Equatable {
    /// The size of a paragraph, after the reading size of the user.
    let size: CGFloat
    let text: NSColor
    let link: NSColor
    /// A line across the text (`***`).
    let rule: NSColor
}

/// The mark of a list item, which the layout fragment draws.
nonisolated final class ChatReplyMark: NSObject {
    enum Shape: Equatable {
        /// `1.` is text that shows.
        case number
        case disc, circle, square
        case box(isDone: Bool)
    }

    let shape: Shape
    /// The right edge of the mark, from the left edge of the text view.
    let edge: CGFloat
    let size: CGFloat
    let color: NSColor
    /// 1 for a list that is in no other list.
    let level: Int

    init(shape: Shape, edge: CGFloat, size: CGFloat, color: NSColor, level: Int) {
        self.shape = shape
        self.edge = edge
        self.size = size
        self.color = color
        self.level = level
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ChatReplyMark else { return false }
        return shape == other.shape && edge == other.edge && size == other.size
            && color == other.color && level == other.level
    }

    override var hash: Int { Int(edge) }
}

nonisolated extension NSAttributedString.Key {
    /// A `ChatReplyMark`, on the characters of the mark.
    static let chatReplyMark = Self("rafu.chatReplyMark")
    /// An `NSColor`: the paragraph is a line across the text.
    static let chatReplyRule = Self("rafu.chatReplyRule")
    /// The number of the block: a paragraph, an item or a whole piece of code.
    static let chatReplyBlock = Self("rafu.chatReplyBlock")
}

/// Makes the attributed text of one run of a reply (`ChatReplyTextRun`), so that the
/// user can select across its paragraphs. The numbers are those of the basic theme
/// of MarkdownUI, which draws the tables of a reply and the replies on the board.
/// The string never ends with a line break.
nonisolated struct ChatReplyTextBuilder {
    let style: ChatReplyTextStyle
    /// The colours of a code block: its text and the word after the fence. The text
    /// of the result must not change.
    var highlight: (String, String?) -> NSAttributedString? = { _, _ in nil }

    /// A line break inside a paragraph. The text that the user copies has `\n`.
    static let lineSeparator = "\u{2028}"
    /// The space between the mark of a list and its text.
    static let markGap: CGFloat = 8

    fileprivate struct Container: Equatable {
        enum Kind: Equatable {
            case list(isOrdered: Bool)
            case item(Int)
            case quote
        }
        let kind: Kind
        let id: Int
    }

    fileprivate struct Block {
        enum Kind: Equatable {
            case paragraph
            case code(String?)
            case rule
            case heading(Int)
        }
        let kind: Kind
        let id: Int?
        /// From the outside to the inside.
        let path: [Container]
        var pieces: [(text: String, run: AttributedString.Runs.Run)] = []
        /// The first line in the Markdown, from 1.
        var line: Int?

        var text: String { pieces.map(\.text).joined() }
    }

    func build(_ markdown: String) -> NSAttributedString {
        var options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        options.appliesSourcePositionAttributes = true
        let source = Self.markingEmptyItems(markdown)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return NSAttributedString(string: markdown, attributes: base(.paragraph))
        }
        let blocks = Self.blocks(of: parsed)
        let lists = Lists(blocks: blocks, source: markdown, style: style)
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            var space: CGFloat = 0
            if index > 0 {
                space =
                    gap(before: index, in: blocks, lists: lists)
                    + ChatReplyFonts.extra(belowLast: result)
                result.append(lineBreak(after: result, blocks[index - 1].kind))
            }
            let start = result.length
            result.append(paragraphs(of: block, at: index, in: blocks, lists: lists, gap: space))
            result.addAttribute(
                .chatReplyBlock, value: index,
                range: NSRange(location: start, length: result.length - start))
        }
        return result
    }

    /// A letter that does not show, for an item with no text: the parser of Foundation
    /// leaves such an item out. `inline` takes it away again.
    private static let emptyItem = "\u{2060}"

    /// `source` with `emptyItem` in each item with no text. The lines stay the same
    /// ones, because the lists read them.
    private static func markingEmptyItems(_ source: String) -> String {
        let item = /^([ >]*)(?:[-*+]|[0-9]{1,9}[.)])[ \t]*$/
        var lines = source.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        func isBlank(_ line: String) -> Bool { line.allSatisfy { $0.isWhitespace || $0 == ">" } }
        func indent(_ line: String) -> Int { line.prefix { $0 == " " || $0 == ">" }.count }
        func isItem(_ line: String) -> Bool {
            line.prefixMatch(of: /[ >]*(?:[-*+]|[0-9]{1,9}[.)])(?:\s|$)/) != nil
        }
        var isCode = false
        var changed = false
        for index in lines.indices {
            let line = lines[index]
            if line.prefixMatch(of: /[ >]*(?:```|~~~)/) != nil { isCode.toggle() }
            guard !isCode, let match = line.wholeMatch(of: item) else { continue }
            let edge = match.output.1.count
            // Below a paragraph that is in no list, `-` makes a heading of it.
            let above = lines[..<index].reversed().prefix { !isBlank($0) }
            guard above.isEmpty ? edge < 4 : above.contains(where: isItem) else { continue }
            // The text of the item can be in the next line.
            if index + 1 < lines.count, !isBlank(lines[index + 1]),
                indent(lines[index + 1]) > edge
            {
                continue
            }
            lines[index] = line + " " + emptyItem
            changed = true
        }
        return changed ? lines.joined(separator: "\n") : source
    }

    private func lineBreak(after text: NSAttributedString, _ kind: Block.Kind) -> NSAttributedString
    {
        var attributes = base(kind)
        if text.length > 0 {
            attributes[.paragraphStyle] = text.attribute(
                .paragraphStyle, at: text.length - 1, effectiveRange: nil)
        }
        return NSAttributedString(string: "\n", attributes: attributes)
    }

    // MARK: Blocks

    private static func blocks(of parsed: AttributedString) -> [Block] {
        var blocks: [Block] = []
        for run in parsed.runs {
            // The names of pictures are not in a run of text (`ChatReplyTextRun`).
            guard run.imageURL == nil else { continue }
            var kind = Block.Kind.paragraph
            var id: Int?
            var path: [Container] = []
            for part in run.presentationIntent?.components ?? [] {
                switch part.kind {
                case .header(let level): (kind, id) = (.heading(level), part.identity)
                case .codeBlock(let language): (kind, id) = (.code(language), part.identity)
                case .thematicBreak: (kind, id) = (.rule, part.identity)
                case .paragraph: id = part.identity
                case .orderedList:
                    path.append(.init(kind: .list(isOrdered: true), id: part.identity))
                case .unorderedList:
                    path.append(.init(kind: .list(isOrdered: false), id: part.identity))
                case .listItem(let number):
                    path.append(.init(kind: .item(number), id: part.identity))
                case .blockQuote: path.append(.init(kind: .quote, id: part.identity))
                default: break
                }
            }
            if blocks.isEmpty || id == nil || blocks[blocks.count - 1].id != id {
                blocks.append(Block(kind: kind, id: id, path: path.reversed()))
            }
            let place = run.markdownSourcePosition
            if blocks[blocks.count - 1].line == nil {
                blocks[blocks.count - 1].line = place?.startLine
            }
            blocks[blocks.count - 1].pieces.append((String(parsed[run.range].characters), run))
        }
        return blocks
    }

    /// What the parser does not tell about the lists.
    private struct Lists {
        /// The lists with an empty line between two of their parts.
        private(set) var loose: Set<Int> = []
        /// The lists with a `[ ]` or a `[x]`.
        private(set) var tasks: Set<Int> = []
        /// The width of the marks of a list.
        private(set) var widths: [Int: CGFloat] = [:]

        init(blocks: [Block], source: String, style: ChatReplyTextStyle) {
            guard blocks.contains(where: { !$0.path.isEmpty }) else { return }
            let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
            let font = ChatReplyFonts.number(style.size)
            for (index, block) in blocks.enumerated() {
                for (level, container) in block.path.enumerated() {
                    guard case .item(let number) = container.kind, level > 0 else { continue }
                    let list = block.path[level - 1]
                    var width = max(
                        widths[list.id] ?? 0, ChatReplyFonts.rounded(1.5 * style.size))
                    if list.kind == .list(isOrdered: true) {
                        width = max(width, ChatReplyFonts.width("\(number).", font))
                    }
                    widths[list.id] = width
                }
                if block.isTask, let list = block.innerList { tasks.insert(list) }
                guard index > 0, let line = block.line, lines.indices.contains(line - 2),
                    lines[line - 2].allSatisfy({ $0.isWhitespace || $0 == ">" })
                else { continue }
                // The empty line belongs to the inner list that has both parts.
                let shared = zip(blocks[index - 1].path, block.path).prefix { $0 == $1 }.map(\.0)
                if let list = shared.last(where: \.isList) { loose.insert(list.id) }
            }
        }
    }

    /// The space above a block. As in MarkdownUI, a list, an item and a quote have the
    /// largest margin of their parts, and a tight list has no space below a part.
    private func gap(before index: Int, in blocks: [Block], lists: Lists) -> CGFloat {
        let (above, below) = (blocks[index - 1].path, blocks[index].path)
        let level = zip(above, below).prefix { $0 == $1 }.count
        func margins(_ indices: some Sequence<Int>, in part: ArraySlice<Container>, isTop: Bool)
            -> CGFloat
        {
            var largest: CGFloat = 0
            for index in indices {
                // The part itself is a block, or all blocks with the same path.
                guard blocks[index].path.starts(with: part) else { break }
                largest = max(largest, isTop ? top(blocks[index].kind) : bottom(blocks[index].kind))
                if part.count == level { break }
            }
            return largest
        }
        let space = margins(
            index..<blocks.count, in: below.prefix(level + 1), isTop: true)
        let inner = below.prefix(level).last(where: \.isList)
        if let inner, !lists.loose.contains(inner.id) { return space }
        return max(
            space,
            margins(
                stride(from: index - 1, through: 0, by: -1), in: above.prefix(level + 1),
                isTop: false))
    }

    private func top(_ kind: Block.Kind) -> CGFloat {
        switch kind {
        case .paragraph, .code: 0
        case .heading: ChatReplyFonts.rounded(1.5 * style.size)
        case .rule: ChatReplyFonts.rounded(2 * style.size)
        }
    }

    private func bottom(_ kind: Block.Kind) -> CGFloat {
        ChatReplyFonts.rounded((kind == .rule ? 2 : 1) * style.size)
    }

    // MARK: Text

    private func paragraphs(
        of block: Block, at index: Int, in blocks: [Block], lists: Lists, gap: CGFloat
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        // As SwiftUI's `Text`.
        paragraph.lineBreakStrategy = .standard
        var edge: CGFloat = 0
        var tabs: [NSTextTab] = []
        var level = 0
        var list: Int?
        for (depth, container) in block.path.enumerated() {
            switch container.kind {
            case .list:
                level += 1
                list = container.id
            case .quote:
                edge += ChatReplyFonts.rounded(2 * style.size)
                paragraph.tailIndent -= ChatReplyFonts.rounded(style.size)
            case .item(let number):
                let markEdge = edge + (list.flatMap { lists.widths[$0] } ?? 0)
                edge = markEdge + Self.markGap
                // The first block of the item has its mark.
                guard index == 0 || !blocks[index - 1].path.starts(with: block.path[...depth])
                else { continue }
                let isOrdered =
                    depth > 0 && block.path[depth - 1].kind == .list(isOrdered: true)
                let isInner = !block.path[(depth + 1)...].contains(where: \.isList)
                var shape = ChatReplyMark.Shape.number
                if let list, lists.tasks.contains(list) {
                    shape = .box(isDone: isInner && block.isDoneTask)
                } else if !isOrdered {
                    shape = [.disc, .circle, .square][min(level, 3) - 1]
                }
                let mark = mark(shape, number: number, edge: markEdge, level: level)
                let start = markEdge - ceil(mark.size().width)
                if result.length == 0 {
                    paragraph.firstLineHeadIndent = start
                } else {
                    tabs.append(NSTextTab(textAlignment: .left, location: start))
                    result.append(NSAttributedString(string: "\t"))
                }
                result.append(mark)
            }
        }
        if case .code = block.kind { edge += ChatReplyFonts.rounded(style.size) }
        if result.length > 0 {
            tabs.append(NSTextTab(textAlignment: .left, location: edge))
            result.append(NSAttributedString(string: "\t"))
            paragraph.tabStops = tabs
        } else {
            paragraph.firstLineHeadIndent = edge
            paragraph.tabStops = []
        }
        paragraph.headIndent = edge
        paragraph.defaultTabInterval = 4 * ChatReplyFonts.width(" ", font(block.kind, []))

        Self.setSpacing(lineSpacing(block.kind, font(block.kind, [])), above: gap, in: paragraph)
        let mark = NSRange(location: 0, length: result.length)
        result.addAttributes([.font: font(block.kind, [])], range: mark)
        for (place, run) in marks(in: result) {
            result.addAttribute(.font, value: markFont(run.shape), range: place)
        }

        switch block.kind {
        case .rule:
            result.append(
                NSAttributedString(
                    string: "---",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 1), .foregroundColor: NSColor.clear,
                        .chatReplyRule: style.rule,
                    ]))
            result.addAttribute(
                .paragraphStyle, value: paragraph,
                range: NSRange(location: 0, length: result.length))
        case .code(let language):
            appendCode(block.text, language: language, to: result, paragraph, gap: gap)
        case .paragraph, .heading:
            result.append(inline(block))
            result.addAttribute(
                .paragraphStyle, value: paragraph,
                range: NSRange(location: 0, length: result.length))
        }
        return result
    }

    private func marks(in text: NSAttributedString) -> [(NSRange, ChatReplyMark)] {
        var found: [(NSRange, ChatReplyMark)] = []
        text.enumerateAttribute(
            .chatReplyMark, in: NSRange(location: 0, length: text.length)
        ) { value, range, _ in
            if let mark = value as? ChatReplyMark { found.append((range, mark)) }
        }
        return found
    }

    private func markFont(_ shape: ChatReplyMark.Shape) -> NSFont {
        shape == .number ? ChatReplyFonts.number(style.size) : .systemFont(ofSize: style.size / 2)
    }

    /// The characters of a mark, for a copy of the text. Only a number shows; the
    /// layout fragment draws the others.
    private func mark(_ shape: ChatReplyMark.Shape, number: Int, edge: CGFloat, level: Int)
        -> NSAttributedString
    {
        let text =
            switch shape {
            case .number: "\(number)."
            case .disc, .circle, .square: "•"
            case .box(let isDone): isDone ? "[x]" : "[ ]"
            }
        return NSAttributedString(
            string: text,
            attributes: [
                .font: markFont(shape),
                .foregroundColor: shape == .number ? style.text : .clear,
                .chatReplyMark: ChatReplyMark(
                    shape: shape, edge: edge, size: style.size, color: style.text, level: level),
            ])
    }

    /// Each line of the code is a paragraph, so a long line that wraps keeps its edge.
    private func appendCode(
        _ code: String, language: String?, to result: NSMutableAttributedString,
        _ paragraph: NSMutableParagraphStyle, gap: CGFloat
    ) {
        var code = code
        if code.hasSuffix("\n") { code.removeLast() }
        let start = result.length
        let text = NSMutableAttributedString(string: code, attributes: base(.code(nil)))
        let language = language.flatMap { $0 == "<none>" || $0.isEmpty ? nil : $0 }
        if let colors = highlight(code, language), colors.string == code {
            colors.enumerateAttributes(in: NSRange(location: 0, length: colors.length)) {
                values, range, _ in
                // The font too: the colours come in the code font of the theme.
                for key in [
                    NSAttributedString.Key.font, .foregroundColor, .backgroundColor,
                    .underlineStyle,
                ] {
                    if let value = values[key] {
                        text.addAttribute(key, value: value, range: range)
                    }
                }
            }
        }
        if text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        {
            Self.setSpacing(lineSpacing(.code(nil), font), above: gap, in: paragraph)
        }
        result.append(text)
        result.addAttribute(
            .paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
        let next = NSMutableParagraphStyle()
        next.setParagraphStyle(paragraph)
        next.firstLineHeadIndent = paragraph.headIndent
        Self.setSpacing(paragraph.lineSpacing, above: paragraph.lineSpacing, in: next)
        let first = (code as NSString).range(of: "\n")
        guard first.location != NSNotFound else { return }
        let rest = start + NSMaxRange(first)
        result.addAttribute(
            .paragraphStyle, value: next,
            range: NSRange(location: rest, length: result.length - rest))
    }

    private func inline(_ block: Block) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let isQuote = block.path.contains { $0.kind == .quote }
        var skipsSpace = false
        for (index, piece) in block.pieces.enumerated() {
            let intent = piece.run.inlinePresentationIntent ?? []
            var text = piece.text == Self.emptyItem ? "" : piece.text
            if index == 0, block.isTask { text = String(text.dropFirst(4)) }
            if intent.contains(.inlineHTML), text.wholeMatch(of: /<br\s*\/?>/.ignoresCase()) != nil
            {
                text = Self.lineSeparator
                skipsSpace = true
            } else if intent.contains(.lineBreak) {
                text = Self.lineSeparator
            } else if skipsSpace {
                text = String(text.drop(while: \.isWhitespace))
                skipsSpace = text.isEmpty
            }
            if text.hasSuffix("\n"), index == block.pieces.count - 1 { text.removeLast() }
            // A block of HTML has its lines.
            text = text.replacingOccurrences(of: "\n", with: Self.lineSeparator)
            guard !text.isEmpty else { continue }
            var attributes = base(block.kind)
            attributes[.font] = font(
                block.kind, isQuote ? intent.union(.emphasized) : intent)
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = piece.run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = style.link
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            result.append(NSAttributedString(string: text, attributes: attributes))
        }
        return result
    }

    private func base(_ kind: Block.Kind) -> [NSAttributedString.Key: Any] {
        [.font: font(kind, []), .foregroundColor: style.text]
    }

    private func font(_ kind: Block.Kind, _ intent: InlinePresentationIntent) -> NSFont {
        var size = style.size
        var isStrong = intent.contains(.stronglyEmphasized)
        var isCode = intent.contains(.code)
        switch kind {
        case .paragraph, .rule: break
        case .heading(let level):
            size *= [2, 1.5, 1.17, 1, 0.83, 0.67][min(max(level, 1), 6) - 1]
            isStrong = true
        case .code: isCode = true
        }
        if isCode { size *= 0.94 }
        return ChatReplyFonts.font(
            ChatReplyFonts.rounded(size), isStrong: isStrong, isCode: isCode,
            isItalic: intent.contains(.emphasized))
    }

    /// With the point that SwiftUI gives to a line of `font` and TextKit does not.
    private func lineSpacing(_ kind: Block.Kind, _ font: NSFont) -> CGFloat {
        let space: CGFloat =
            switch kind {
            case .heading, .rule: 0
            case .paragraph, .code:
                ChatReplyFonts.rounded(0.15 * self.font(kind, []).pointSize)
            }
        return space + ChatReplyFonts.extra(font)
    }

    /// TextKit 2 adds the line spacing also above the first line of a paragraph that
    /// is not the first one, so the space above can be less than zero.
    private static func setSpacing(
        _ lines: CGFloat, above: CGFloat, in paragraph: NSMutableParagraphStyle
    ) {
        paragraph.lineSpacing = lines
        paragraph.paragraphSpacingBefore = above - lines
    }
}

nonisolated extension ChatReplyTextBuilder.Container {
    fileprivate var isList: Bool {
        if case .list = kind { true } else { false }
    }
}

nonisolated extension ChatReplyTextBuilder.Block {
    fileprivate var innerList: Int? { path.last(where: \.isList)?.id }

    /// The first paragraph of an item that starts with `[ ]` or `[x]`. The parser of
    /// Foundation leaves this as text.
    fileprivate var isTask: Bool {
        guard kind == .paragraph, case .item = path.last?.kind, let text = pieces.first?.text else {
            return false
        }
        return text.hasPrefix("[ ] ") || isDoneTask
    }

    fileprivate var isDoneTask: Bool {
        let text = pieces.first?.text ?? ""
        return text.hasPrefix("[x] ") || text.hasPrefix("[X] ")
    }
}

/// The fonts that MarkdownUI gets from SwiftUI, for AppKit.
nonisolated enum ChatReplyFonts {
    /// MarkdownUI rounds each size.
    static func rounded(_ value: CGFloat) -> CGFloat { value.rounded() }

    static func font(_ size: CGFloat, isStrong: Bool, isCode: Bool, isItalic: Bool) -> NSFont {
        let weight = isStrong ? NSFont.Weight.semibold : .regular
        let font =
            isCode
            ? NSFont.rafuMonospaced(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        guard isItalic else { return font }
        let traits = font.fontDescriptor.symbolicTraits.union(.italic)
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: size)
            ?? font
    }

    static func number(_ size: CGFloat) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }

    /// SwiftUI's line of the system font is one point higher than the line of TextKit
    /// at some sizes: 19 and 18 points at 15 points. The point is below the letters.
    static func extra(_ font: NSFont) -> CGFloat { extra([font]) }

    /// For a line with letters of all `fonts`: code in a larger text has no more points.
    private static func extra(_ fonts: [NSFont]) -> CGFloat {
        let sample = NSMutableAttributedString()
        for font in fonts {
            sample.append(NSAttributedString(string: "x", attributes: [.font: font]))
        }
        let ascent = fonts.map { $0.ascender.rounded() }.max() ?? 0
        let descent = fonts.map { (-$0.descender).rounded() }.max() ?? 0
        return max(0, sample.size().height - ascent - descent)
    }

    /// The point below the last paragraph of `text`.
    static func extra(belowLast text: NSAttributedString) -> CGFloat {
        guard text.length > 0,
            text.attribute(.chatReplyRule, at: text.length - 1, effectiveRange: nil) == nil
        else { return 0 }
        let last = (text.string as NSString).paragraphRange(
            for: NSRange(location: text.length - 1, length: 1))
        var fonts: [NSFont] = []
        text.enumerateAttributes(in: last) { values, _, _ in
            guard values[.chatReplyMark] == nil, let font = values[.font] as? NSFont,
                !fonts.contains(font)
            else { return }
            fonts.append(font)
        }
        return extra(fonts)
    }
}
