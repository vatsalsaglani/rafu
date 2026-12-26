import AppKit

/// What each line of a note is, for the drawing in Edit mode. Made one time
/// after each change of the text, from `CanvasNoteOutline`.
nonisolated struct CanvasNoteLiveContext: Equatable, Sendable {
    /// Where a line is in the box of its block.
    struct Edge: Equatable, Sendable {
        var isFirst = false
        var isLast = false
    }

    enum Kind: Equatable, Sendable {
        case text
        case heading(Int, isTitle: Bool)
        /// A list item. `check` is the offset of `[` in the line.
        case item(depth: Int, marker: Int, content: Int, check: Int?, isDone: Bool)
        case quote
        /// `> [!NOTE]`, and the lines below it.
        case label(CanvasNoteCallout, isLast: Bool)
        case callout(CanvasNoteCallout, isFirst: Bool, isLast: Bool)
        case fence(Edge)
        case code(Edge, language: String?)
        case row(Int, isLast: Bool, columns: [CGFloat])
        case separator(isLast: Bool, columns: [CGFloat])
        case rule
        case picture(CanvasNotePicture)
    }

    private(set) var starts: [Int] = []
    private(set) var kinds: [Kind] = []
    private(set) var length = 0
    /// The table that holds a line: its first line and the one after it.
    private(set) var tables: [Range<Int>] = []

    /// A bigger table, or a longer line, shows its source.
    static let maximumTableRows = 200
    static let maximumLineLength = 4_096

    init() {}

    /// `measure` gives the width of the text of a cell.
    init(_ source: String, measure: (String, _ isHeader: Bool) -> CGFloat) {
        let text = Array(source.utf16)
        let lines = CanvasNoteMarkdown.lines(in: text)
        length = text.count
        starts = lines.map(\.start)
        kinds = Array(repeating: .text, count: lines.count)
        func string(_ line: Int) -> String {
            String(decoding: text[lines[line].start..<lines[line].contentEnd], as: UTF16.self)
        }
        for (index, block) in CanvasNoteOutline(source).blocks.enumerated() {
            let first = block.startLine
            let last = block.endLine - 1
            switch block.kind {
            case .heading(let level):
                // A heading with a line of `===` below it stays as source.
                if first == last {
                    kinds[first] = .heading(level, isTitle: index == 0 && level == 1)
                }
            case .bullet, .ordered, .task:
                let start = lines[first].start
                guard let marker = CanvasNoteLineMarker(text, lines[first]) else { continue }
                kinds[first] = .item(
                    depth: block.depth, marker: marker.markerStart - start,
                    content: marker.contentStart - start,
                    check: marker.checkOffset.map { $0 - 1 - start },
                    isDone: block.kind == .task(isDone: true))
            case .quote: for line in first...last { kinds[line] = .quote }
            case .callout(let name):
                let kind = CanvasNoteCallout(name)
                kinds[first] = .label(kind, isLast: first == last)
                for line in first...last where line > first {
                    kinds[line] = .callout(kind, isFirst: line == first + 1, isLast: line == last)
                }
            case .code(let isClosed):
                let words = string(first).trimmingCharacters(in: .whitespaces)
                    .drop { $0 == "`" || $0 == "~" }.split(separator: " ")
                let language = words.first.map(String.init) ?? "text"
                for line in first...last {
                    let edge = Edge(isFirst: line == first, isLast: line == last)
                    kinds[line] =
                        line == first
                        ? .fence(edge)
                        : line == last && isClosed
                            ? .fence(edge)
                            : .code(edge, language: line == first + 1 ? language : nil)
                }
            case .rule: if first == last { kinds[first] = .rule }
            case .paragraph:
                if first == last, let picture = CanvasNotePicture(line: string(first)),
                    !picture.isVector
                {
                    kinds[first] = .picture(picture)
                }
            case .table:
                guard last - first <= Self.maximumTableRows, last > first,
                    (first...last).allSatisfy({
                        lines[$0].contentEnd - lines[$0].start <= Self.maximumLineLength
                            && lines[$0].start < lines[$0].contentEnd
                            && text[lines[$0].start] == 124
                    })
                else { continue }
                var widths: [CGFloat] = []
                for line in first...last where line != first + 1 {
                    for (column, cell) in Self.cells(string(line)).enumerated() {
                        let width = measure(cell, line == first)
                        if column < widths.count {
                            widths[column] = max(widths[column], width)
                        } else {
                            widths.append(width)
                        }
                    }
                }
                var edges: [CGFloat] = [0]
                for width in widths { edges.append((edges.last ?? 0) + width) }
                for line in first...last {
                    kinds[line] =
                        line == first + 1
                        ? .separator(isLast: line == last, columns: edges)
                        : .row(line - first, isLast: line == last, columns: edges)
                }
                tables.append(first..<(last + 1))
            }
        }
    }

    /// The text of the cells of `| a | b |`.
    static func cells(_ line: String) -> [String] {
        var parts = line.trimmingCharacters(in: .whitespaces)
            .split(separator: "|", omittingEmptySubsequences: false)[...]
        if parts.first?.allSatisfy(\.isWhitespace) == true { parts.removeFirst() }
        if parts.last?.allSatisfy(\.isWhitespace) == true, line.contains("|") {
            parts.removeLast()
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func line(at offset: Int) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    func range(of line: Int) -> NSRange {
        let start = starts[line]
        let end = line + 1 < starts.count ? starts[line + 1] : length
        return NSRange(location: start, length: end - start)
    }

    /// The lines that open and close together with `line`.
    func group(of line: Int) -> Range<Int> {
        tables.first { $0.contains(line) } ?? line..<(line + 1)
    }
}
