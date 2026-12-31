import Foundation

/// Makes the content of one kind from its rows.
struct ChatViewKindReader {
    typealias Content = ChatViewBlock.Content

    let kind: ChatViewKind
    var title: String?
    let rows: [ChatViewRow]
    /// The body line with the kind.
    let firstLine: Int
    var repairs: Set<ChatViewRepair>

    private var rules: ChatViewKindRules { kind.rules }

    mutating func content() throws(ChatViewBlockFailure) -> Content {
        // The counts of a test result can be in the title.
        guard rows.count >= max(rules.rows.lowerBound, kind == .tests && title == nil ? 1 : 0)
        else {
            throw .init(
                .tooFewRows(minimum: max(rules.rows.lowerBound, 1)),
                line: rows.last?.line ?? firstLine)
        }
        return switch kind {
        case .facts: try facts()
        case .tests: try testsOrFacts()
        case .steps: steps()
        case .files: try files()
        case .compare: try comparison()
        case .chart: try chart()
        case .timeline: timeline()
        case .choice: try choice()
        case .link: try link()
        case .show: try shown()
        case .view: try view()
        }
    }

    /// The text after the first cell, for a view with one place for it.
    private mutating func rest(of row: ChatViewRow, from index: Int) -> String? {
        if row.cells.dropFirst(index).count(where: { !$0.isEmpty }) > 1 {
            repairs.insert(.extraCells)
        }
        return row.rest(from: index)
    }

    // MARK: - Facts

    private mutating func facts() throws(ChatViewBlockFailure) -> Content {
        var facts: [ChatViewBlock.Fact] = []
        /// The first row that is only a text.
        var single: ChatViewRow?
        for row in rows {
            if let label = row.cell(0), row.cells.count > 1 {
                facts.append(
                    .init(
                        mark: row.mark, label: label,
                        value: rest(of: row, from: 1) ?? ChatViewText.empty))
            } else if row.text.hasSuffix("|"), let label = row.cell(0) {
                repairs.insert(.emptyCell)
                facts.append(.init(mark: row.mark, label: label, value: ChatViewText.empty))
            } else {
                let text = row.rest(from: 0) ?? ""
                if let colon = text.range(of: ": "), colon.lowerBound > text.startIndex {
                    repairs.insert(.colonRow)
                    facts.append(
                        .init(
                            mark: row.mark, label: String(text[..<colon.lowerBound]),
                            value: ChatViewText.trimmed(String(text[colon.upperBound...]))))
                } else {
                    single = single ?? row
                    repairs.insert(.missingCells)
                    facts.append(.init(mark: row.mark, label: text, value: ""))
                }
            }
        }
        // A text between labels and values is a note. Texts alone are no facts.
        if let single, facts.allSatisfy(\.value.isEmpty) {
            throw .init(.cellCount(kind, found: 1), line: single.line)
        }
        return .facts(facts)
    }

    /// For rows with a label and a value that are not what their kind needs.
    private mutating func asFacts(or failure: ChatViewBlockFailure) throws(ChatViewBlockFailure)
        -> Content
    {
        guard !rows.isEmpty, rows.allSatisfy({ $0.cell(0) != nil && $0.cell(1) != nil }) else {
            throw failure
        }
        repairs.insert(.drawnAsFacts)
        return try facts()
    }

    // MARK: - Tests

    private mutating func testsOrFacts() throws(ChatViewBlockFailure) -> Content {
        let before = repairs
        do throws(ChatViewBlockFailure) {
            return try tests()
        } catch {
            // One row that gives a count two times is no label with a value.
            guard rows.count > 1 else { throw error }
            repairs = before
            return try asFacts(or: error)
        }
    }

    private mutating func tests() throws(ChatViewBlockFailure) -> Content {
        var counts = ChatViewTestCounts()
        var words: [String] = []
        var failures: [ChatViewBlock.TestFailure] = []
        let bad = ChatViewBlockFailure(.badTestCounts, line: rows.first?.line ?? firstLine)
        for (index, row) in rows.enumerated() {
            let found = ChatViewTestCounts(cells: row.cells)
            // "x Voice | 2 failed" names a problem.
            let isHead = row.mark == nil || index == 0 && found.words.isEmpty
            // "Voice | 2 failed" below the counts of the run is a row of its own.
            let isApart = index > 0 && words.isEmpty && !found.words.isEmpty
            if isHead, !isApart, found.hasCount || found.time != nil && found.words.isEmpty {
                // "Core | 412 passed", then "App | 300 passed": one result for each
                // part, and not the counts of the run.
                guard index == 0 || found.words.isEmpty, counts.add(found) else { throw bad }
                words += found.words
                if index > 0 || !found.isExact { repairs.insert(.countsForm) }
                if row.mark != nil { repairs.insert(.droppedMark) }
                continue
            }
            guard let name = row.cell(0) ?? row.rest(from: 0) else { continue }
            if row.mark == nil { repairs.insert(.missingMark) }
            // The place is the last cell, and only the third one has it.
            failures.append(
                .init(
                    mark: row.mark, name: name, message: row.cell(1),
                    place: rest(of: row, from: 2)))
        }
        if !counts.hasResult, let title {
            let found = ChatViewTestCounts(cells: ChatViewTestCounts.cells(ofTitle: title))
            if found.hasResult {
                guard counts.add(found) else { throw bad }
                self.title = ChatViewText.joined(found.words)
                repairs.insert(.countsInTitle)
            }
        }
        if !words.isEmpty {
            title = ChatViewText.joined([title].compactMap(\.self) + words)
            repairs.insert(.countsForm)
        }
        if !counts.hasResult {
            // Rows with no mark and no count are no result.
            guard failures.contains(where: { $0.mark != nil }) else {
                throw counts.hasCount || counts.time != nil
                    ? .init(.noPassedOrFailedCount, line: bad.line) : bad
            }
            repairs.insert(.noCounts)
        }
        return .tests(
            .init(
                passed: counts.passed, failed: counts.failed, skipped: counts.skipped,
                time: counts.time, failures: failures))
    }

    // MARK: - Steps and files

    private mutating func steps() -> Content {
        var steps: [ChatViewBlock.Step] = []
        for row in rows {
            if row.mark == nil { repairs.insert(.missingMark) }
            let cells = row.cells.filter { !$0.isEmpty }
            if cells.count > 2 { repairs.insert(.extraCells) }
            steps.append(
                .init(
                    mark: row.mark, text: cells[0],
                    note: ChatViewText.joined(cells.dropFirst())))
        }
        return .steps(steps)
    }

    private mutating func files() throws(ChatViewBlockFailure) -> Content {
        var files: [ChatViewBlock.FileChange] = []
        for row in rows {
            if row.mark == nil { repairs.insert(.missingMark) }
            let path = path(row.cells[0])
            guard ChatViewPath.isFile(path) else { throw .init(.badFilePath, line: row.line) }
            var lines: (added: Int?, removed: Int?)?
            var notes: [String] = []
            for (index, cell) in row.cells.enumerated().dropFirst() where !cell.isEmpty {
                if lines == nil, let found = ChatViewPath.lineCounts(cell) {
                    lines = found
                    if index > 1 { repairs.insert(.swappedCells) }
                } else {
                    notes.append(cell)
                }
            }
            if notes.count > 1 { repairs.insert(.extraCells) }
            files.append(
                .init(
                    mark: row.mark, path: path, added: lines?.added, removed: lines?.removed,
                    note: ChatViewText.joined(notes)))
        }
        return .files(files)
    }

    /// Without its backticks.
    private mutating func path(_ cell: String) -> String {
        let path = ChatViewText.withoutCodeMarks(cell)
        if path != cell { repairs.insert(.linkForm) }
        return path
    }

    // MARK: - Comparison and chart

    private mutating func comparison() throws(ChatViewBlockFailure) -> Content {
        var cells = rows.map(\.cells)
        // Bars at the start of each row, and none at the end.
        if rows.allSatisfy(\.startsWithEmptyCell) {
            cells = cells.map { Array($0.dropFirst()) }
            repairs.insert(.tableBars)
        }
        let heads = cells[0]
        guard rules.cells.contains(heads.count) else {
            throw .init(.cellCount(.compare, found: heads.count), line: rows[0].line)
        }
        if rows[0].mark != nil { repairs.insert(.droppedMark) }
        for index in cells.indices where cells[index].count != heads.count {
            let tight = rows[index].tightCells
            guard tight.count == heads.count else { continue }
            cells[index] = tight
            repairs.insert(.tightBars)
        }
        // The head has no cell for the first column, or for the last one.
        if cells.dropFirst().allSatisfy({ $0.count > heads.count }) {
            throw .init(.unevenRows(cells: heads.count), line: rows[1].line)
        }
        for index in cells.indices.dropFirst() {
            if cells[index].count > heads.count {
                repairs.insert(.extraCells)
                let last = ChatViewText.joined(cells[index][(heads.count - 1)...]) ?? ""
                cells[index] = cells[index].prefix(heads.count - 1) + [last]
            }
            if cells[index].count < heads.count || cells[index].contains("") {
                repairs.insert(.emptyCell)
                cells[index] += Array(repeating: "", count: heads.count - cells[index].count)
                cells[index] = cells[index].map { $0.isEmpty ? ChatViewText.empty : $0 }
            }
        }
        return .compare(
            .init(
                heads: heads,
                rows: zip(rows, cells).dropFirst().map { row, cells in
                    .init(isRecommended: row.mark != nil, cells: cells)
                }))
    }

    private mutating func chart() throws(ChatViewBlockFailure) -> Content {
        var bars: [ChatViewBlock.Bar] = []
        var unit: String?
        for row in rows {
            guard let label = row.cell(0), let text = row.cell(1) else {
                throw .init(.cellCount(.chart, found: row.cells.count), line: row.line)
            }
            guard row.cells.count == 2, let number = ChatViewPath.number(text) else {
                return try asFacts(or: .init(.badNumber, line: row.line))
            }
            if let unit, !ChatViewPath.isSameUnit(unit, number.unit) {
                return try asFacts(or: .init(.mixedUnits, line: row.line))
            }
            if number.value < 0 {
                return try asFacts(or: .init(.numberBelowZero, line: row.line))
            }
            // The plural is the unit of the chart.
            if number.unit.count >= unit?.count ?? 0 { unit = number.unit }
            bars.append(.init(label: label, value: number.value, text: text))
        }
        // One bar compares nothing.
        if bars.count == 1 {
            return try asFacts(or: .init(.tooFewRows(minimum: 2), line: rows[0].line))
        }
        return .chart(.init(unit: unit?.isEmpty == true ? nil : unit, bars: bars))
    }

    // MARK: - Timeline

    private mutating func timeline() -> Content {
        var events: [ChatViewBlock.Event] = []
        for row in rows {
            var time = row.cells[0]
            var title = row.cell(1)
            var note = rest(of: row, from: 2)
            if title == nil {
                (title, note) = (note, nil)
                if title == nil {
                    // "09:10 Build started", or only a text.
                    repairs.insert(.missingCells)
                    if let match = time.wholeMatch(of: /([0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?) +(.+)/)
                    {
                        (time, title) = (String(match.1), String(match.2))
                    } else {
                        (time, title) = ("", time)
                    }
                }
            }
            if time.isEmpty { repairs.insert(.emptyCell) }
            events.append(.init(mark: row.mark, time: time, title: title ?? "", note: note))
        }
        return .timeline(events)
    }

    // MARK: - Choice

    private mutating func choice() throws(ChatViewBlockFailure) -> Content {
        var ids: Set<String> = []
        var recommended = 0
        var answers: [ChatViewBlock.Answer] = []
        for row in rows {
            let start = Array(row.text.unicodeScalars.prefix(3))
            // "x | Beta" has the id "x", and "x a | Beta" has a mark.
            if row.mark == nil, start.count == 3, start[1] == " ", start[2] != "|",
                let mark = ChatViewMark(rawValue: Character(start[0]))
            {
                throw .init(.markNotPermitted(mark, .choice), line: row.line)
            }
            guard let id = row.cell(0), let label = row.cell(1) else {
                throw .init(.cellCount(.choice, found: row.cells.count), line: row.line)
            }
            guard id.utf8.count <= ChatViewLimits.answerIDBytes,
                id.utf8.allSatisfy({
                    ChatViewText.isDigit($0) || ChatViewText.isLetter($0)
                        || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_")
                })
            else { throw .init(.badAnswerID, line: row.line) }
            guard ids.insert(id.lowercased()).inserted else {
                throw .init(.repeatedAnswerID, line: row.line)
            }
            if row.mark != nil { recommended += 1 }
            guard recommended < 2 else { throw .init(.secondMarkedRow, line: row.line) }
            answers.append(
                .init(
                    id: id, label: label, note: rest(of: row, from: 2),
                    isRecommended: row.mark != nil))
        }
        return .choice(answers)
    }

    // MARK: - Links and files

    /// The title, the path or address, and the note of a row.
    private mutating func named(_ row: ChatViewRow, pathFirst: Bool) -> (
        name: String?, address: String, note: String?
    ) {
        var cells = row.cells
        // "[The plan](docs/plan.md) | note"
        if let link = ChatViewText.markdownLink(cells[0]) {
            repairs.insert(.linkForm)
            return (link.title.isEmpty ? nil : link.title, link.address, rest(of: row, from: 1))
        }
        guard cells.count > 1 else { return (nil, path(cells[0]), nil) }
        let (address, name) = pathFirst ? (0, 1) : (1, 0)
        if let link = ChatViewText.markdownLink(cells[address]) {
            repairs.insert(.linkForm)
            cells[address] = link.address
        }
        if !ChatViewPath.isClear(cells[address]), ChatViewPath.isClear(cells[name]) {
            cells.swapAt(0, 1)
            repairs.insert(.swappedCells)
        }
        return (
            cells[name].isEmpty ? nil : cells[name], path(cells[address]), rest(of: row, from: 2)
        )
    }

    private mutating func link() throws(ChatViewBlockFailure) -> Content {
        var links: [ChatViewBlock.Link] = []
        for row in rows {
            let (name, target, note) = named(row, pathFirst: false)
            // One word can be a title with no address.
            guard name != nil || ChatViewPath.isClear(target) else {
                throw .init(.cellCount(.link, found: row.cells.count), line: row.line)
            }
            let destination: ChatViewBlock.Destination
            if ChatViewPath.isWebPage(target) {
                destination = .web
            } else if ChatViewPath.isFile(target),
                !target.contains(" ") || ChatViewPath.isClear(target)
            {
                destination = .file
            } else {
                throw .init(.badLinkTarget, line: row.line)
            }
            if name == nil { repairs.insert(.missingCells) }
            links.append(
                .init(
                    title: name ?? target.split(separator: "/").last.map(String.init) ?? target,
                    target: target, note: note, destination: destination))
        }
        return .link(links)
    }

    /// Web addresses are not files. Each other path has its place examined by the
    /// chat, immediately before a read.
    private mutating func shown() throws(ChatViewBlockFailure) -> Content {
        var files: [ChatViewBlock.Shown] = []
        for row in rows {
            let (caption, path, note) = named(row, pathFirst: true)
            guard ChatReplyPictures.isLocal(path) else {
                throw .init(.badShownPath, line: row.line)
            }
            if caption != nil, note != nil { repairs.insert(.extraCells) }
            files.append(
                .init(
                    path: path, caption: ChatViewText.joined([caption, note].compactMap(\.self)),
                    isInPair: row.mark != nil))
        }
        let pair = files.filter(\.isInPair)
        if !pair.isEmpty,
            pair.count != 2
                || !pair.allSatisfy({ ChatAttachmentRef.kind(ofPath: $0.path) == .image })
        {
            repairs.insert(.droppedPair)
            files = files.map { .init(path: $0.path, caption: $0.caption, isInPair: false) }
        }
        return .show(files)
    }

    /// The reader does not know if Rafu made this name. The store decides.
    private func view() throws(ChatViewBlockFailure) -> Content {
        guard rows[0].cells.count == 1 else {
            throw .init(.cellCount(.view, found: rows[0].cells.count), line: rows[0].line)
        }
        guard let name = ChatViewName(rawValue: rows[0].cells[0]) else {
            throw .init(.badViewName, line: rows[0].line)
        }
        return .view(name: name)
    }
}

/// The counts of a test run, as an agent writes them: `412 passed`, `Passed: 412`,
/// `13 tests failed` or `412 passed, 1 failed in 41 s`.
struct ChatViewTestCounts {
    private(set) var passed: Int?
    private(set) var failed: Int?
    private(set) var skipped: Int?
    private(set) var time: String?
    /// The cells that are no count and no time.
    private(set) var words: [String] = []
    /// Each cell has the form of the notation.
    private(set) var isExact = true
    /// Two cells give the same count.
    private var isTwice = false

    var hasResult: Bool { passed != nil || failed != nil }
    var hasCount: Bool { hasResult || skipped != nil }

    init() {}

    init(cells: [String]) {
        // "Passed | 412"
        if cells.count == 2, let count = Self.count(cells.joined(separator: " ")) {
            isExact = false
            add(count)
            return
        }
        for cell in cells where !cell.isEmpty {
            if let count = Self.count(cell) {
                if !Self.isExact(cell) { isExact = false }
                add(count)
            } else if ChatViewTime.isTime(cell) {
                setTime(cell)
            } else {
                read(piecesOf: cell)
            }
        }
    }

    /// - Returns: False when the two give one count two times.
    mutating func add(_ other: ChatViewTestCounts) -> Bool {
        if other.isTwice { isTwice = true }
        if let passed = other.passed { add((.passed, passed)) }
        if let failed = other.failed { add((.failed, failed)) }
        if let skipped = other.skipped { add((.skipped, skipped)) }
        if let time = other.time { setTime(time) }
        return !isTwice
    }

    /// The parts of a title that can have the counts of the run.
    static func cells(ofTitle title: String) -> [String] {
        title.split(separator: "|").map { ChatViewText.trimmed(String($0)) }
    }

    private enum Unit { case passed, failed, skipped }

    private static let units: [String: Unit] = [
        "passed": .passed, "pass": .passed, "passing": .passed,
        "failed": .failed, "fail": .failed, "failing": .failed, "failure": .failed,
        "failures": .failed,
        "skipped": .skipped, "skip": .skipped,
    ]

    private mutating func add(_ count: (unit: Unit, value: Int)) {
        switch count.unit {
        case .passed:
            isTwice = isTwice || passed != nil
            passed = count.value
        case .failed:
            isTwice = isTwice || failed != nil
            failed = count.value
        case .skipped:
            isTwice = isTwice || skipped != nil
            skipped = count.value
        }
    }

    private mutating func setTime(_ text: String) {
        isTwice = isTwice || time != nil
        time = text
    }

    /// "412 passed, 1 failed (41 s)". A cell with no count stays whole.
    private mutating func read(piecesOf cell: String) {
        isExact = false
        var pieces = cell.replacing(/\ in (?=[0-9])/, with: ", ").replacing(" (", with: ", ")
            .split(separator: /(?:,|;|\ ·)\ /).map { ChatViewText.trimmed(String($0)) }
        pieces = pieces.map { $0.hasSuffix(")") && !$0.contains("(") ? String($0.dropLast()) : $0 }
        guard pieces.count > 1, pieces.contains(where: { Self.count($0) != nil }) else {
            words.append(cell)
            return
        }
        for piece in pieces where !piece.isEmpty {
            if let count = Self.count(piece) {
                add(count)
            } else if ChatViewTime.isTime(piece) {
                setTime(piece)
            } else {
                words.append(piece)
            }
        }
    }

    private static func isExact(_ cell: String) -> Bool {
        let words = cell.split(separator: " ", omittingEmptySubsequences: false)
        return words.count == 2 && ["passed", "failed", "skipped"].contains(words[1])
    }

    private static func count(_ cell: String) -> (unit: Unit, value: Int)? {
        var words = cell.lowercased().split(whereSeparator: { $0 == " " || $0 == ":" })
        if words.first == "all", words.count > 2 { words.removeFirst() }
        if words.count == 3, words[1] == "tests" || words[1] == "test" { words.remove(at: 1) }
        guard words.count == 2 else { return nil }
        if let unit = units[String(words[1])], let value = ChatViewText.count(Array(words[0].utf8))
        {
            return (unit, value)
        }
        if let unit = units[String(words[0])], let value = ChatViewText.count(Array(words[1].utf8))
        {
            return (unit, value)
        }
        return nil
    }
}

/// Paths, addresses and numbers in the cells of a block. No file access.
enum ChatViewPath {
    /// A file on this Mac: absolute, from the home folder, a `file:` address, or
    /// relative to the folder of the agent. A line can follow: `a.md:12`. The chat
    /// examines the place at the click.
    static func isFile(_ path: String) -> Bool {
        ChatReplyPictures.isLocal(withoutLine(path))
    }

    static func isWebPage(_ address: String) -> Bool {
        address.utf8.starts(with: "https://".utf8) && address.utf8.count > 8
            && !address.unicodeScalars.contains(where: ChatViewText.isSpace)
            && !address.utf8.contains { "<>\"".utf8.contains($0) }
    }

    /// It can be no title: it has a slash with no space beside it, or the end of a
    /// file name.
    static func isClear(_ text: String) -> Bool {
        let text = ChatViewText.withoutCodeMarks(text)
        guard isWebPage(text) || isFile(text) else { return false }
        return text.contains("/") && !text.contains(" / ")
            || withoutLine(text).firstMatch(of: /[^ .]\.[A-Za-z][A-Za-z0-9]{0,7}$/) != nil
    }

    private static func withoutLine(_ path: String) -> String {
        path.firstMatch(of: /:[0-9]{1,7}(?::[0-9]{1,5})?(?:-[0-9]+)?$/).map {
            String(path[..<$0.range.lowerBound])
        } ?? path
    }

    /// `+42`, `-7`, `+42 -7`, also with a comma or a slash between them, groups of
    /// digits and a minus sign. Nil for each other text, and for a number above the
    /// limit.
    static func lineCounts(_ text: String) -> (added: Int?, removed: Int?)? {
        var text = text.replacing(/[−–]/, with: "-")
        if text.hasPrefix("("), text.hasSuffix(")") { text = String(text.dropFirst().dropLast()) }
        guard
            let match = text.wholeMatch(of: /(?:\+([0-9,]*[0-9]))?[ ,\/]{0,3}(?:-([0-9,]*[0-9]))?/),
            match.1 != nil || match.2 != nil
        else { return nil }
        let added = match.1.map { ChatViewText.count(Array($0.utf8)) }
        let removed = match.2.map { ChatViewText.count(Array($0.utf8)) }
        if case .some(.none) = added { return nil }
        if case .some(.none) = removed { return nil }
        return (added ?? nil, removed ?? nil)
    }

    /// `107 s`, `-3`, `1,204.5ms`: a number, then a unit after at most one space:
    /// `81 worktrees`, `3 new tests`. The unit is empty when there is none. A
    /// second number is not a unit: `12 345`, `3 of 7`.
    static func number(_ text: String) -> (value: Double, unit: String)? {
        let bytes = Array(text.utf8)
        let start = bytes.first == UInt8(ascii: "-") ? 1 : 0
        var index = start
        guard index < bytes.count, ChatViewText.isDigit(bytes[index]) else { return nil }
        while index < bytes.count,
            ChatViewText.isDigit(bytes[index]) || bytes[index] == UInt8(ascii: ",")
        {
            index += 1
        }
        guard ChatViewText.hasDigitGroups(bytes[start..<index]) else { return nil }
        if index + 1 < bytes.count, bytes[index] == UInt8(ascii: "."),
            ChatViewText.isDigit(bytes[index + 1])
        {
            index += 2
            while index < bytes.count, ChatViewText.isDigit(bytes[index]) { index += 1 }
        }
        let digits = bytes[..<index].filter { $0 != UInt8(ascii: ",") }
        guard let value = Double(String(decoding: digits, as: UTF8.self)), value.isFinite else {
            return nil
        }
        if index == bytes.count { return (value, "") }
        if bytes[index] == UInt8(ascii: " ") { index += 1 }
        let unit = String(decoding: bytes[index...], as: UTF8.self)
        guard let first = unit.unicodeScalars.first, !ChatViewText.isSpace(first),
            !(first.isASCII && ChatViewText.isDigit(UInt8(first.value))),
            unit.unicodeScalars.count <= ChatViewLimits.unitCharacters,
            !unit.split(separator: " ").contains(where: {
                $0.utf8.first.map(ChatViewText.isDigit) == true
            })
        else { return nil }
        return (value, unit)
    }

    /// `1 worktree` and `9 worktrees` have one unit. `m` and `ms` do not.
    static func isSameUnit(_ one: String, _ other: String) -> Bool {
        guard one != other else { return true }
        let (short, long) = one.count < other.count ? (one, other) : (other, one)
        return short.count >= 3 && long == short + "s"
    }
}
