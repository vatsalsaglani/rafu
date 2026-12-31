import Foundation

/// One row of a block: its mark and its cells. A cell between two others can be
/// empty, and the last one never is.
struct ChatViewRow {
    var mark: ChatViewMark?
    var cells: [String]
    /// The body line of this row.
    let line: Int
    /// The text of the cells, for a second look at its bars.
    fileprivate(set) var text = ""
    /// The row began with a bar and did not end with one: the first cell is empty.
    fileprivate(set) var startsWithEmptyCell = false

    /// Nil for an empty cell.
    func cell(_ index: Int) -> String? {
        index < cells.count && !cells[index].isEmpty ? cells[index] : nil
    }

    /// All cells from this one, in one text.
    func rest(from index: Int) -> String? { ChatViewText.joined(cells.dropFirst(index)) }

    /// The cells that the agent parted with bars that have no space beside them.
    var tightCells: [String] { Self.withoutEnd(Self.split(text, isTight: true)) }

    // MARK: - Reading

    static func rows(
        _ lines: ArraySlice<String>, of kind: ChatViewKind, repairs: inout Set<ChatViewRepair>
    ) throws(ChatViewBlockFailure) -> [ChatViewRow] {
        let rules = kind.rules
        var texts: [(text: String, line: Int)] = []
        // The indices of the slice are the body lines.
        for index in lines.indices {
            var line = lines[index]
            if line.utf8.contains(UInt8(ascii: "\t")) {
                line.replace("\t", with: " ")
                repairs.insert(.space)
            }
            guard !ChatViewText.hasForbiddenCharacter(line) else {
                throw .init(.controlCharacter, line: index)
            }
            let text = ChatViewText.trimmed(line)
            if text.isEmpty {
                repairs.insert(.emptyLine)
            } else if isDivider(text) {
                repairs.insert(.divider)
            } else {
                if line.unicodeScalars.first.map(ChatViewText.isSpace) == true {
                    repairs.insert(.space)
                }
                texts.append((text, index))
            }
        }
        // A list in Markdown. In the other kinds "-" is a mark with a meaning.
        if [.facts, .chart, .link, .show, .compare].contains(kind), !texts.isEmpty,
            texts.allSatisfy({ $0.text.hasPrefix("- ") })
        {
            texts = texts.map { (ChatViewText.trimmed(String($0.text.dropFirst(2))), $0.line) }
            repairs.insert(.bullet)
        }
        // The head row of a comparison and the counts of a test result are extra.
        let most = rules.rows.upperBound + (kind == .tests ? 1 : 0)
        if texts.count > most {
            throw .init(.tooManyRows(maximum: most), line: texts[most].line)
        }
        var rows: [ChatViewRow] = []
        rows.reserveCapacity(texts.count)
        for (text, line) in texts {
            let row = row(text, line: line, kind: kind, rules: rules, repairs: &repairs)
            guard row.cells.contains(where: { !$0.isEmpty }) else {
                repairs.insert(.emptyLine)
                continue
            }
            for (index, cell) in row.cells.enumerated() {
                let most =
                    index == 0
                    ? rules.firstCellBytes
                    : kind == .link ? ChatViewLimits.pathBytes : ChatViewLimits.longCellBytes
                guard cell.utf8.count <= most else { throw .init(.cellTooLarge, line: line) }
                if cell.utf8.count > ChatViewLimits.cellBytes { repairs.insert(.longCell) }
            }
            rows.append(row)
        }
        return rows
    }

    private static func row(
        _ whole: String, line: Int, kind: ChatViewKind, rules: ChatViewKindRules,
        repairs: inout Set<ChatViewRepair>
    ) -> ChatViewRow {
        let isTable = whole.hasPrefix("|") && whole.hasSuffix("|") && whole.utf8.count > 1
        var text = whole
        if isTable {
            text = ChatViewText.trimmed(String(whole.dropFirst().dropLast()))
            repairs.insert(.tableBars)
        }
        var row = cells(of: text, isTable: isTable, line: line, rules: rules)
        guard kind != .view, let (mark, rest, repair) = Self.mark(of: text, in: kind) else {
            if row.isTight { repairs.insert(.tightBars) }
            if row.hasEnd, !isTable { repairs.insert(.endBar) }
            return row.row
        }
        // "> | SQLite | fast |" is a row of a table with its mark before it. In
        // "x | 5" the "x" is a label.
        var inner = rest
        if rest.hasPrefix("|") {
            inner = ChatViewText.trimmed(String(rest.dropFirst()))
            let marked = cells(of: inner, isTable: isTable, line: line, rules: rules)
            guard marked.row.cells.count(where: { !$0.isEmpty }) >= rules.cells.lowerBound else {
                return row.row
            }
            repairs.insert(.tableBars)
        }
        row = cells(of: inner, isTable: isTable, line: line, rules: rules)
        row.row.mark = mark
        if let repair { repairs.insert(repair) }
        if row.isTight { repairs.insert(.tightBars) }
        if row.hasEnd, !isTable { repairs.insert(.endBar) }
        return row.row
    }

    // MARK: - Cells

    private static func cells(
        of text: String, isTable: Bool, line: Int, rules: ChatViewKindRules
    ) -> (row: ChatViewRow, isTight: Bool, hasEnd: Bool) {
        var all = split(text, isTight: false)
        var cells = withoutEnd(all)
        var isTight = false
        // "a|b" is one cell. In a kind that needs two, it has only one reading.
        if cells.count(where: { !$0.isEmpty }) < rules.cells.lowerBound || isTable && all.count == 1
        {
            let tight = split(text, isTight: true)
            let found = withoutEnd(tight)
            if found.count(where: { !$0.isEmpty }) >= rules.cells.lowerBound, found.count > 1 {
                (all, cells, isTight) = (tight, found, found != cells)
            }
        }
        var row = ChatViewRow(mark: nil, cells: cells, line: line, text: text)
        row.startsWithEmptyCell = cells.first?.isEmpty == true
        return (row, isTight, cells.count < all.count)
    }

    /// The pieces between the bars, without space at their ends. A bar with a sign
    /// directly beside it is text, but not when `isTight`.
    private static func split(_ text: String, isTight: Bool) -> [String] {
        let bytes = Array(text.utf8)
        let space = UInt8(ascii: " ")
        var cells: [String] = []
        var start = 0
        for index in bytes.indices where bytes[index] == UInt8(ascii: "|") {
            let isApart =
                (index == 0 || bytes[index - 1] == space)
                && (index == bytes.count - 1 || bytes[index + 1] == space)
            guard isTight || isApart else { continue }
            cells.append(
                ChatViewText.trimmed(String(decoding: bytes[start..<index], as: UTF8.self)))
            start = index + 1
        }
        cells.append(ChatViewText.trimmed(String(decoding: bytes[start...], as: UTF8.self)))
        return cells
    }

    private static func withoutEnd(_ cells: [String]) -> [String] {
        var cells = cells
        while cells.last?.isEmpty == true { cells.removeLast() }
        return cells
    }

    /// `---` and `|---|:--:|`: the line below the head of a table in Markdown.
    private static func isDivider(_ text: String) -> Bool {
        text.contains("---") && text.utf8.allSatisfy { "-|: ".utf8.contains($0) }
    }

    // MARK: - Marks

    private static let signs: [Unicode.Scalar: ChatViewMark] = [
        "✓": .good, "✔": .good, "✅": .good, "☑": .good,
        "✗": .failed, "✘": .failed, "✖": .failed, "❌": .failed,
        "⚠": .attention, "▶": .now, "►": .now, "→": .now,
        "☐": .notYet, "⬜": .notYet, "○": .notYet,
    ]

    /// The mark at the start of a row, the text after it and what was wrong with it.
    /// The mark is nil for the point of a list, which means nothing.
    ///
    /// Nil: the row has none, or the view has no sign for it, so it stays text.
    private static func mark(of text: String, in kind: ChatViewKind) -> (
        mark: ChatViewMark?, rest: String, repair: ChatViewRepair?
    )? {
        // The first cell of a choice goes to the agent as the answer.
        guard kind != .choice, text.hasPrefix("* ") || text.hasPrefix("• ") else {
            return sign(of: text, in: kind)
        }
        let rest = ChatViewText.trimmed(String(text.dropFirst(2)))
        guard let inner = sign(of: rest, in: kind), let mark = inner.mark else {
            return (nil, rest, .bullet)
        }
        return (mark, inner.rest, .markForm)
    }

    private static func sign(of text: String, in kind: ChatViewKind) -> (
        mark: ChatViewMark?, rest: String, repair: ChatViewRepair?
    )? {
        func rest(after count: Int) -> String {
            ChatViewText.trimmed(String(text.unicodeScalars.dropFirst(count)))
        }
        let marks = kind.rules.marks
        let scalars = text.unicodeScalars
        guard let first = scalars.first else { return nil }
        if scalars.dropFirst().first == " ", first.isASCII {
            let after = rest(after: 2)
            if let mark = ChatViewMark(rawValue: Character(first)) {
                // "- [x] Build" has two marks, and the second one has the state.
                if mark == .notYet, kind != .choice, let box = box(after, in: kind),
                    marks.contains(box.mark)
                {
                    return (box.mark, box.rest, .markForm)
                }
                if marks.contains(mark) { return (mark, after, nil) }
                // The file of a row with another mark still shows.
                return kind == .show ? (nil, after, .droppedMark) : nil
            }
            if first == "X", [.steps, .tests].contains(kind) { return (.failed, after, .markForm) }
        }
        guard kind != .choice else { return nil }
        if let box = box(text, in: kind), marks.contains(box.mark) {
            return (box.mark, box.rest, .markForm)
        }
        if let mark = signs[first], marks.contains(mark) {
            // The second scalar can ask for the picture form of the first one.
            let count = scalars.dropFirst().first?.value == 0xFE0F ? 2 : 1
            let after = rest(after: count)
            return after.isEmpty ? nil : (mark, after, .markForm)
        }
        return nil
    }

    /// `[x]` and `[ ]` of a task list in Markdown. Below the counts of a test result,
    /// an `[x]` could also mean "failed".
    private static func box(_ text: String, in kind: ChatViewKind) -> (
        mark: ChatViewMark, rest: String
    )? {
        guard text.hasPrefix("["), text.dropFirst(2).hasPrefix("] ") else { return nil }
        let sign = text.dropFirst().first
        let rest = ChatViewText.trimmed(String(text.dropFirst(4)))
        guard !rest.isEmpty else { return nil }
        switch sign {
        case "x", "X": return kind == .tests ? nil : (.good, rest)
        case " ": return (.notYet, rest)
        case let sign?: return ChatViewMark(rawValue: sign).map { ($0, rest) }
        case nil: return nil
        }
    }
}
