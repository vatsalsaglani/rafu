import Foundation

/// Why a block is not a view, and at which of its body lines (0 is the first
/// line, with the kind).
struct ChatViewBlockFailure: Error, Equatable, Sendable {
    let reason: ChatViewBlockError
    let line: Int?

    init(_ reason: ChatViewBlockError, line: Int? = nil) {
        self.reason = reason
        self.line = line
    }
}

/// What the rows of a kind can be.
struct ChatViewKindRules: Sendable {
    /// The marks with a meaning. A kind with none reads no mark.
    let marks: [ChatViewMark]
    var needsMark = false
    let rows: ClosedRange<Int>
    let cells: ClosedRange<Int>
    /// The first row is a head: counts or column names.
    var hasHeadRow = false
    /// The most bytes of the first cell.
    var firstCellBytes = ChatViewLimits.cellBytes
}

extension ChatViewKind {
    var rules: ChatViewKindRules {
        switch self {
        case .facts:
            .init(marks: [.good, .failed, .attention], rows: 2...12, cells: 2...2)
        case .tests:
            .init(marks: [.failed, .attention], rows: 1...13, cells: 1...3, hasHeadRow: true)
        case .steps:
            .init(
                marks: [.good, .now, .notYet, .failed, .attention], needsMark: true,
                rows: 2...12, cells: 1...2)
        case .files:
            .init(
                marks: [.good, .changed, .notYet], needsMark: true,
                rows: 1...ChatViewLimits.rowsPerBlock, cells: 1...3)
        case .compare:
            .init(marks: [.now], rows: 3...9, cells: 2...5, hasHeadRow: true)
        case .chart:
            .init(marks: [], rows: 2...12, cells: 2...2)
        case .timeline:
            .init(
                marks: [.good, .failed, .attention, .now, .notYet], rows: 2...16, cells: 2...3)
        case .choice:
            .init(marks: [.now], rows: 2...6, cells: 2...3)
        case .link:
            .init(marks: [], rows: 1...4, cells: 2...3)
        case .show:
            .init(
                marks: [.changed], rows: 1...12, cells: 1...2,
                firstCellBytes: ChatViewLimits.pathBytes)
        case .view:
            .init(marks: [], rows: 1...1, cells: 1...1)
        }
    }
}

/// The reader of the lines between the two fence lines of one block. It repairs
/// nothing and guesses nothing: the first broken rule ends it. It reads no file
/// and its cost is linear in the size of the block.
enum ChatViewParser {
    private struct Row {
        let mark: ChatViewMark?
        let cells: [String]
        /// The body line of this row.
        let line: Int

        func cell(_ index: Int) -> String? { index < cells.count ? cells[index] : nil }
    }

    /// - Parameter lines: The lines of the block, without the fence lines and
    ///   without line-break characters.
    static func parse(_ lines: [String]) throws(ChatViewBlockFailure) -> ChatViewBlock {
        let size = lines.reduce(max(lines.count - 1, 0)) { $0 + $1.utf8.count }
        guard size <= ChatViewLimits.blockBytes else { throw .init(.blockTooLarge) }
        guard let first = lines.first, !isBlank(first) else { throw .init(.noKind, line: 0) }
        let head = try head(first)
        let rules = head.kind.rules
        let rows = try rows(lines.dropFirst(), rules: rules)

        for row in rows.dropFirst(rules.hasHeadRow ? 1 : 0) {
            if let mark = row.mark, !rules.marks.contains(mark) {
                throw .init(.markNotPermitted(mark, head.kind), line: row.line)
            }
            if rules.needsMark, row.mark == nil {
                throw .init(.markMissing(head.kind), line: row.line)
            }
            if !rules.cells.contains(row.cells.count) {
                throw .init(.cellCount(head.kind, found: row.cells.count), line: row.line)
            }
        }
        if rules.hasHeadRow, rows[0].mark != nil {
            throw .init(.headRowHasMark(head.kind), line: rows[0].line)
        }

        let content: ChatViewBlock.Content =
            switch head.kind {
            case .facts: try facts(rows)
            case .tests: try tests(rows)
            case .steps: try steps(rows)
            case .files: try files(rows)
            case .compare: try comparison(rows)
            case .chart: try chart(rows)
            case .timeline: timeline(rows)
            case .choice: try choice(rows)
            case .link: try link(rows)
            case .show: try shown(rows)
            case .view: try view(rows)
            }
        return ChatViewBlock(look: head.look, title: head.title, content: content)
    }

    // MARK: - The first line

    /// `kind [SP look] [":" SP title]`
    private static func head(_ line: String) throws(ChatViewBlockFailure)
        -> (kind: ChatViewKind, look: ChatViewLook?, title: String?)
    {
        var rest = line.utf8[...]
        func word() -> String? {
            let word = rest.prefix { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
            guard !word.isEmpty else { return nil }
            rest = rest[word.endIndex...]
            return String(word)
        }
        let badLine = ChatViewBlockFailure(.badFirstLine, line: 0)
        guard let kindWord = word() else { throw badLine }
        var lookWord: String?
        if rest.first == UInt8(ascii: " ") {
            rest = rest.dropFirst()
            guard let second = word() else { throw badLine }
            lookWord = second
        }
        var title: String?
        if !rest.isEmpty {
            guard rest.starts(with: ": ".utf8), rest.count > 2 else { throw badLine }
            title = String(Substring(rest.dropFirst(2)))
        }

        guard let kind = ChatViewKind(rawValue: kindWord) else {
            throw .init(.unknownKind(kindWord), line: 0)
        }
        var look: ChatViewLook?
        if let lookWord {
            guard let known = ChatViewLook(rawValue: lookWord) else {
                throw .init(.unknownLook(lookWord), line: 0)
            }
            look = known
        }
        if let raw = title {
            if hasForbiddenCharacter(raw) { throw .init(.controlCharacter, line: 0) }
            let trimmed = trimmed(raw)
            if trimmed.utf8.count > ChatViewLimits.titleBytes {
                throw .init(.titleTooLarge, line: 0)
            }
            title = trimmed.isEmpty ? nil : trimmed
        }
        if kind == .choice, title == nil { throw .init(.choiceWithoutTitle, line: 0) }
        return (kind, look, title)
    }

    // MARK: - The rows

    private static func rows(_ lines: ArraySlice<String>, rules: ChatViewKindRules)
        throws(ChatViewBlockFailure) -> [Row]
    {
        // The indices of the slice are the body lines: the first row is line 1.
        if let empty = lines.indices.first(where: { isBlank(lines[$0]) }) {
            throw .init(.emptyLine, line: empty)
        }
        if lines.count < rules.rows.lowerBound {
            throw .init(.tooFewRows(minimum: rules.rows.lowerBound), line: lines.count)
        }
        if lines.count > rules.rows.upperBound {
            throw .init(
                .tooManyRows(maximum: rules.rows.upperBound), line: rules.rows.upperBound + 1)
        }
        var rows: [Row] = []
        rows.reserveCapacity(lines.count)
        for index in lines.indices {
            let line = lines[index]
            if hasForbiddenCharacter(line) { throw .init(.controlCharacter, line: index) }
            if line.unicodeScalars.first.map(isSpace) == true {
                throw .init(.rowNotAtLeftEdge, line: index)
            }
            var text = line.utf8[...]
            var mark: ChatViewMark?
            if !rules.marks.isEmpty, text.count >= 2, text.dropFirst().first == UInt8(ascii: " "),
                let byte = text.first,
                let found = ChatViewMark(rawValue: Character(UnicodeScalar(byte)))
            {
                mark = found
                text = text.dropFirst(2)
            }
            let cells = cells(of: text)
            if cells.contains(where: \.isEmpty) { throw .init(.emptyCell, line: index) }
            if cells.enumerated().contains(where: { index, cell in
                cell.utf8.count > (index == 0 ? rules.firstCellBytes : ChatViewLimits.cellBytes)
            }) {
                throw .init(.cellTooLarge, line: index)
            }
            rows.append(Row(mark: mark, cells: cells, line: index))
        }
        return rows
    }

    /// The pieces between each `space bar space`, without space at their ends.
    private static func cells(of text: Substring.UTF8View) -> [String] {
        let bytes = Array(text)
        var cells: [String] = []
        var start = 0
        var index = 0
        func append(to end: Int) {
            cells.append(trimmed(String(decoding: bytes[start..<end], as: UTF8.self)))
        }
        while index + 2 < bytes.count {
            if bytes[index] == UInt8(ascii: " "), bytes[index + 1] == UInt8(ascii: "|"),
                bytes[index + 2] == UInt8(ascii: " ")
            {
                append(to: index)
                index += 3
                start = index
            } else {
                index += 1
            }
        }
        append(to: bytes.count)
        return cells
    }

    // MARK: - The kinds

    private static func facts(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        var labels: Set<String> = []
        for row in rows where !labels.insert(row.cells[0]).inserted {
            throw .init(.repeatedLabel, line: row.line)
        }
        return .facts(rows.map { .init(mark: $0.mark, label: $0.cells[0], value: $0.cells[1]) })
    }

    private static func tests(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        let head = rows[0]
        let badCounts = ChatViewBlockFailure(.badTestCounts, line: head.line)
        var counts: [String: Int] = [:]
        var time: String?
        for cell in head.cells {
            let words = cell.utf8.split(
                separator: UInt8(ascii: " "), omittingEmptySubsequences: false)
            let unit = String(Substring(words[words.count - 1]))
            if words.count == 2, ["passed", "failed", "skipped"].contains(unit) {
                let number = words[0]
                guard counts[unit] == nil, hasDigitGroups(number),
                    let value = count(number.filter(isDigit))
                else { throw badCounts }
                counts[unit] = value
            } else {
                guard time == nil, ChatViewTime.isTime(cell) else { throw badCounts }
                time = cell
            }
        }
        if counts["passed"] == nil, counts["failed"] == nil {
            throw .init(.noPassedOrFailedCount, line: head.line)
        }
        var failures: [ChatViewBlock.TestFailure] = []
        for row in rows.dropFirst() {
            guard let mark = row.mark else { throw .init(.failureWithoutMark, line: row.line) }
            failures.append(
                .init(mark: mark, name: row.cells[0], message: row.cell(1), place: row.cell(2)))
        }
        if failures.count(where: { $0.mark == .failed }) > counts["failed"] ?? 0 {
            throw .init(.moreNamedFailuresThanCount, line: head.line)
        }
        return .tests(
            .init(
                passed: counts["passed"], failed: counts["failed"], skipped: counts["skipped"],
                time: time, failures: failures))
    }

    private static func steps(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        let inWork = rows.filter { $0.mark == .now }
        if inWork.count > 1 { throw .init(.secondMarkedRow(.steps), line: inWork[1].line) }
        return .steps(
            rows.compactMap { row in
                row.mark.map { .init(mark: $0, text: row.cells[0], note: row.cell(1)) }
            })
    }

    private static func files(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        var files: [ChatViewBlock.FileChange] = []
        for row in rows {
            guard let mark = row.mark else { continue }
            let path = row.cells[0]
            guard isPathInProject(path) else {
                throw .init(.pathOutsideProject, line: row.line)
            }
            var added: Int?
            var removed: Int?
            var note = row.cell(2)
            if let second = row.cell(1) {
                if let counts = lineCounts(second) {
                    // A number that is too large is not read as a note.
                    added = counts.added.flatMap { count($0.utf8) }
                    removed = counts.removed.flatMap { count($0.utf8) }
                    guard (added == nil) == (counts.added == nil),
                        (removed == nil) == (counts.removed == nil)
                    else { throw .init(.badFileCounts, line: row.line) }
                } else if note != nil {
                    throw .init(.badFileCounts, line: row.line)
                } else {
                    note = second
                }
            }
            files.append(
                .init(mark: mark, path: path, added: added, removed: removed, note: note))
        }
        return .files(files)
    }

    private static func comparison(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        let heads = rows[0].cells
        if let uneven = rows.first(where: { $0.cells.count != heads.count }) {
            throw .init(.unevenRows(cells: heads.count), line: uneven.line)
        }
        let marked = rows.filter { $0.mark != nil }
        if marked.count > 1 { throw .init(.secondMarkedRow(.compare), line: marked[1].line) }
        return .compare(
            .init(
                heads: heads,
                rows: rows.dropFirst().map {
                    .init(isRecommended: $0.mark != nil, cells: $0.cells)
                }))
    }

    private static func chart(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        var bars: [ChatViewBlock.Bar] = []
        var unit: String?
        for row in rows {
            guard let number = number(row.cells[1]) else {
                throw .init(.badNumber, line: row.line)
            }
            if let unit, !isSameUnit(unit, number.unit) {
                throw .init(.mixedUnits, line: row.line)
            }
            // The plural is the unit of the chart.
            if number.unit.count >= unit?.count ?? 0 { unit = number.unit }
            bars.append(.init(label: row.cells[0], value: number.value, text: row.cells[1]))
        }
        if let below = bars.firstIndex(where: { $0.value < 0 }) {
            throw .init(.numberBelowZero, line: rows[below].line)
        }
        return .chart(.init(unit: unit?.isEmpty == true ? nil : unit, bars: bars))
    }

    private static func timeline(_ rows: [Row]) -> ChatViewBlock.Content {
        .timeline(
            rows.map {
                .init(mark: $0.mark, time: $0.cells[0], title: $0.cells[1], note: $0.cell(2))
            })
    }

    private static func choice(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        for row in rows {
            let id = row.cells[0].utf8
            guard id.count <= ChatViewLimits.answerIDBytes,
                id.allSatisfy({
                    isDigit($0) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0 | 0x20)
                        || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_")
                })
            else { throw .init(.badAnswerID, line: row.line) }
        }
        var ids: Set<String> = []
        for row in rows where !ids.insert(row.cells[0].lowercased()).inserted {
            throw .init(.repeatedAnswerID, line: row.line)
        }
        let marked = rows.filter { $0.mark != nil }
        if marked.count > 1 { throw .init(.secondMarkedRow(.choice), line: marked[1].line) }
        return .choice(
            rows.map {
                .init(
                    id: $0.cells[0], label: $0.cells[1], note: $0.cell(2),
                    isRecommended: $0.mark != nil)
            })
    }

    private static func link(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        var links: [ChatViewBlock.Link] = []
        for row in rows {
            let target = row.cells[1]
            let hasSpace = target.unicodeScalars.contains(where: isSpace)
            let destination: ChatViewBlock.Destination
            if !hasSpace, target.utf8.starts(with: "https://".utf8), target.utf8.count > 8,
                !target.utf8.contains(where: { "<>\"".utf8.contains($0) })
            {
                destination = .web
            } else if !hasSpace, isPathInProject(target, schemeExtras: "0123456789+-.") {
                destination = .file
            } else {
                throw .init(.badLinkTarget, line: row.line)
            }
            links.append(
                .init(
                    title: row.cells[0], target: target, note: row.cell(2),
                    destination: destination))
        }
        return .link(links)
    }

    /// Web addresses are not files. Each other path has its place examined by the
    /// chat, immediately before a read.
    private static func shown(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        for row in rows where !ChatReplyPictures.isLocal(row.cells[0]) {
            throw .init(.badShownPath, line: row.line)
        }
        let pair = rows.filter { $0.mark != nil }
        if let first = pair.first {
            guard pair.count == 2,
                pair.allSatisfy({ ChatAttachmentRef.kind(ofPath: $0.cells[0]) == .image })
            else { throw .init(.badPair, line: pair.dropFirst(2).first?.line ?? first.line) }
        }
        return .show(
            rows.map {
                .init(path: $0.cells[0], caption: $0.cell(1), isInPair: $0.mark != nil)
            })
    }

    /// The reader does not know if Rafu made this name. The store decides.
    private static func view(_ rows: [Row]) throws(ChatViewBlockFailure)
        -> ChatViewBlock.Content
    {
        guard let name = ChatViewName(rawValue: rows[0].cells[0]) else {
            throw .init(.badViewName, line: rows[0].line)
        }
        return .view(name: name)
    }

    // MARK: - Small rules

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar == "\u{FEFF}"
    }

    private static func isBlank(_ line: String) -> Bool {
        line.unicodeScalars.allSatisfy(isSpace)
    }

    static func trimmed(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while let first = scalars.first, isSpace(first) { scalars.removeFirst() }
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        return String(Substring(scalars))
    }

    /// Control characters, line and paragraph separators, and the characters
    /// that override or isolate the direction of text. The direction marks
    /// stay, because right-to-left text can need them.
    static func hasForbiddenCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x2028...0x202E, 0x2066...0x2069: true
            default: false
            }
        }
    }

    /// Relative, with no `..` part and no scheme at the start. It works on
    /// bytes, as the file system does. A scheme is a name and a colon: for a
    /// file row the name is letters only, so `a.md:12` passes; for a link
    /// target it can also hold digits, `+`, `-` and `.`.
    private static func isPathInProject(_ path: String, schemeExtras: String = "") -> Bool {
        let bytes = path.utf8
        guard let first = bytes.first, first != UInt8(ascii: "/"), first != UInt8(ascii: "~")
        else { return false }
        if isLetter(first),
            let end = bytes.first(where: { !isLetter($0) && !schemeExtras.utf8.contains($0) }),
            end == UInt8(ascii: ":")
        {
            return false
        }
        return !bytes.split(separator: UInt8(ascii: "/")).contains { $0.elementsEqual("..".utf8) }
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
    }

    /// Digits, or digits in groups: `1,204` and `1,20,000`. The last group has 3
    /// digits, so a decimal comma (`1,5`) is no number and never reads as 15.
    private static func hasDigitGroups(_ text: some Collection<UInt8>) -> Bool {
        let groups = text.split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false)
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isDigit) }) else { return false }
        guard groups.count > 1 else { return true }
        return groups[0].count <= 3 && groups.last?.count == 3
            && groups.dropFirst().allSatisfy { (2...3).contains($0.count) }
    }

    private static func count(_ digits: some Collection<UInt8>) -> Int? {
        guard let value = Int(String(decoding: digits, as: UTF8.self)),
            value <= ChatViewLimits.largestCount
        else { return nil }
        return value
    }

    /// The digits of `+42`, `-7` or `+42 -7`. Nil when the text does not have
    /// that form.
    private static func lineCounts(_ text: String) -> (added: String?, removed: String?)? {
        var rest = text.utf8[...]
        func number(after sign: Unicode.Scalar) -> String? {
            guard rest.first == UInt8(ascii: sign) else { return nil }
            let digits = rest.dropFirst().prefix(while: isDigit)
            guard !digits.isEmpty else { return nil }
            rest = rest[digits.endIndex...]
            return String(Substring(digits))
        }
        let added = number(after: "+")
        if added != nil, rest.starts(with: " -".utf8) { rest = rest.dropFirst() }
        let removed = number(after: "-")
        guard rest.isEmpty, added != nil || removed != nil else { return nil }
        return (added, removed)
    }

    /// `107 s`, `-3`, `1,204.5ms`: a number, then a unit after at most one space:
    /// `81 worktrees`, `3 new tests`. The unit is empty when there is none. A
    /// second number is not a unit: `12 345`, `3 of 7`.
    private static func number(_ text: String) -> (value: Double, unit: String)? {
        let bytes = Array(text.utf8)
        let start = bytes.first == UInt8(ascii: "-") ? 1 : 0
        var index = start
        guard index < bytes.count, isDigit(bytes[index]) else { return nil }
        while index < bytes.count, isDigit(bytes[index]) || bytes[index] == UInt8(ascii: ",") {
            index += 1
        }
        guard hasDigitGroups(bytes[start..<index]) else { return nil }
        if index + 1 < bytes.count, bytes[index] == UInt8(ascii: "."), isDigit(bytes[index + 1]) {
            index += 2
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        let digits = bytes[..<index].filter { $0 != UInt8(ascii: ",") }
        guard let value = Double(String(decoding: digits, as: UTF8.self)), value.isFinite else {
            return nil
        }
        if index == bytes.count { return (value, "") }
        if bytes[index] == UInt8(ascii: " ") { index += 1 }
        let unit = String(decoding: bytes[index...], as: UTF8.self)
        guard let first = unit.unicodeScalars.first, !isSpace(first),
            !(first.isASCII && isDigit(UInt8(first.value))),
            unit.unicodeScalars.count <= ChatViewLimits.unitCharacters,
            !unit.split(separator: " ").contains(where: { $0.utf8.first.map(isDigit) == true })
        else { return nil }
        return (value, unit)
    }

    /// `1 worktree` and `9 worktrees` have one unit. `m` and `ms` do not.
    private static func isSameUnit(_ one: String, _ other: String) -> Bool {
        guard one != other else { return true }
        let (short, long) = one.count < other.count ? (one, other) : (other, one)
        return short.count >= 3 && long == short + "s"
    }
}
