import Foundation

/// The blocks of a note: what the block handle takes, what Option-Up and
/// Option-Down move, and what Read mode draws as one row. Each list item is a
/// block of its own, with the items below it as its children.
///
/// A pure value from one snapshot of the source. All offsets are UTF-16.
nonisolated struct CanvasNoteOutline: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case heading(Int)
        case paragraph, bullet, ordered, quote, table, rule
        case task(isDone: Bool)
        /// `> [!NOTE]` on the first line; the name as it is written.
        case callout(String)
        /// A fence with no end takes the rest of the note.
        case code(isClosed: Bool)

        var isListItem: Bool {
            switch self {
            case .bullet, .ordered, .task: true
            default: false
            }
        }
    }

    struct Block: Equatable, Sendable {
        let kind: Kind
        /// Whole lines, with the indent and without the last line break. The
        /// children of a list item are in it.
        let range: NSRange
        let startLine: Int
        /// Exclusive.
        let endLine: Int
        /// The lines before the first child.
        let ownRange: NSRange
        /// The list item that holds this one.
        let parent: Int?
        let depth: Int
        /// Where the text of the first line starts, after its marker.
        let contentStart: Int
        /// The number of an ordered item, as it is written.
        var number: Int?
        /// The one character between the brackets of a task.
        var checkOffset: Int?
    }

    let blocks: [Block]

    init(_ source: String) {
        let text = Array(source.utf16)
        let lines = CanvasNoteMarkdown.lines(in: text)
        let roles = CanvasNoteMarkdown.fenceRoles(in: text, lines: lines)
        var result: [Block] = []
        for block in CanvasNoteMarkdown.blocks(in: source) {
            if case .list = block.kind {
                Self.appendItems(of: block, text, lines, roles, to: &result)
                continue
            }
            let first = lines[block.startLine]
            let kind: Kind
            var content = CanvasNoteLineMarker.indentEnd(text, first)
            switch block.kind {
            case .heading(let level):
                kind = .heading(level)
                while content < first.contentEnd, text[content] == 35 { content += 1 }
                while content < first.contentEnd, text[content] == 32 { content += 1 }
            case .quote:
                kind = Self.callout(text, first).map(Kind.callout) ?? .quote
                content = CanvasNoteLineMarker.quoteEnd(text, first)
            case .code:
                kind = .code(
                    isClosed: block.endLine > block.startLine + 1
                        && roles[block.endLine - 1] == .close)
            case .table: kind = .table
            case .rule: kind = .rule
            case .paragraph, .list: kind = .paragraph
            }
            result.append(
                Block(
                    kind: kind, range: block.range, startLine: block.startLine,
                    endLine: block.endLine, ownRange: block.range, parent: nil, depth: 0,
                    contentStart: content))
        }
        blocks = result
    }

    /// The innermost block at `offset`. A caret on a blank line has none.
    func index(at offset: Int) -> Int? {
        blocks.lastIndex { $0.range.location <= offset && offset <= NSMaxRange($0.range) }
    }

    /// The blocks that `index` can change places with, itself included.
    func siblings(of index: Int) -> [Int] {
        blocks.indices.filter { blocks[$0].parent == blocks[index].parent }
    }

    func topLevel(of index: Int) -> Int {
        var index = index
        while let parent = blocks[index].parent { index = parent }
        return index
    }

    /// NOTE, TIP and so on, when the whole line is `> [!NOTE]`.
    static func callout(_ text: [UInt16], _ line: CanvasNoteMarkdown.Line) -> String? {
        let start = CanvasNoteLineMarker.quoteEnd(text, line)
        let label = String(decoding: text[start..<line.contentEnd], as: UTF16.self)
            .trimmingCharacters(in: .whitespaces)
        guard label.hasPrefix("[!"), label.hasSuffix("]"), label.count > 3 else { return nil }
        let name = label.dropFirst(2).dropLast()
        return name.allSatisfy { $0.isASCII && $0.isLetter } ? String(name) : nil
    }

    private static func appendItems(
        of list: CanvasNoteMarkdown.Block, _ text: [UInt16], _ lines: [CanvasNoteMarkdown.Line],
        _ roles: [CanvasNoteMarkdown.FenceRole], to result: inout [Block]
    ) {
        struct Item {
            let line: Int
            let marker: CanvasNoteLineMarker
            let parent: Int?
            let depth: Int
        }
        var items: [Item] = []
        var open: [Int] = []
        for line in list.startLine..<list.endLine where roles[line] == .none {
            guard let marker = CanvasNoteLineMarker(text, lines[line]) else { continue }
            while let last = open.last, marker.indent < items[last].marker.contentIndent {
                open.removeLast()
            }
            items.append(
                Item(line: line, marker: marker, parent: open.last, depth: open.count))
            open.append(items.count - 1)
        }
        let base = result.count
        func range(_ first: Int, _ end: Int) -> NSRange {
            var last = end - 1
            while last > first, lines[last].start == lines[last].contentEnd { last -= 1 }
            return NSRange(
                location: lines[first].start,
                length: lines[last].contentEnd - lines[first].start)
        }
        for (index, item) in items.enumerated() {
            let following = items[(index + 1)...]
            let end = following.first { $0.depth <= item.depth }?.line ?? list.endLine
            let ownEnd = following.first?.line ?? list.endLine
            result.append(
                Block(
                    kind: item.marker.kind, range: range(item.line, end), startLine: item.line,
                    endLine: end, ownRange: range(item.line, ownEnd),
                    parent: item.parent.map { $0 + base }, depth: item.depth,
                    contentStart: item.marker.contentStart, number: item.marker.number,
                    checkOffset: item.marker.checkOffset))
        }
    }
}

/// The marker at the start of a list line: `- `, `1. `, `- [ ] `.
nonisolated struct CanvasNoteLineMarker: Equatable, Sendable {
    let kind: CanvasNoteOutline.Kind
    /// Columns before the marker; a tab counts as four.
    let indent: Int
    /// The column where the text of the item starts: children sit at it or
    /// after it.
    let contentIndent: Int
    let markerStart: Int
    let contentStart: Int
    var number: Int?
    var checkOffset: Int?

    init?(_ text: [UInt16], _ line: CanvasNoteMarkdown.Line) {
        let end = line.contentEnd
        var position = line.start
        var column = 0
        while position < end, text[position] == 32 || text[position] == 9 {
            column += text[position] == 9 ? 4 : 1
            position += 1
        }
        guard position < end else { return nil }
        indent = column
        markerStart = position
        var isNumber = false
        if text[position] == 45 || text[position] == 42 || text[position] == 43 {
            position += 1
        } else {
            var value = 0
            while position < end, text[position] >= 48, text[position] <= 57,
                position - markerStart < 9
            {
                value = value * 10 + Int(text[position]) - 48
                position += 1
            }
            guard position > markerStart, position < end,
                text[position] == 46 || text[position] == 41
            else { return nil }
            position += 1
            number = value
            isNumber = true
        }
        guard position == end || text[position] == 32 || text[position] == 9 else { return nil }
        // `- - -` and `***` are rules.
        let rest = text[markerStart..<end].filter { $0 != 32 && $0 != 9 }
        if !isNumber, rest.count >= 3, rest.allSatisfy({ $0 == rest[0] }) { return nil }
        contentIndent = column + (position - markerStart) + 1
        while position < end, text[position] == 32 || text[position] == 9 { position += 1 }
        if position + 2 < end, text[position] == 91, text[position + 2] == 93,
            [32, 88, 120].contains(text[position + 1]),
            position + 3 == end || text[position + 3] == 32 || text[position + 3] == 9
        {
            kind = .task(isDone: text[position + 1] != 32)
            checkOffset = position + 1
            position += 3
            while position < end, text[position] == 32 || text[position] == 9 { position += 1 }
        } else {
            kind = isNumber ? .ordered : .bullet
        }
        contentStart = position
    }

    static func indentEnd(_ text: [UInt16], _ line: CanvasNoteMarkdown.Line) -> Int {
        var position = line.start
        while position < line.contentEnd, text[position] == 32 || text[position] == 9 {
            position += 1
        }
        return position
    }

    /// After `>` and one space; the start of the text on a line with no `>`.
    static func quoteEnd(_ text: [UInt16], _ line: CanvasNoteMarkdown.Line) -> Int {
        var position = indentEnd(text, line)
        guard position < line.contentEnd, text[position] == 62 else { return position }
        position += 1
        if position < line.contentEnd, text[position] == 32 { position += 1 }
        return position
    }
}
