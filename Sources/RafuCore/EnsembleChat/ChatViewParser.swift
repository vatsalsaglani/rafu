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
    /// The marks that the view draws. Another mark stays a part of the text.
    let marks: [ChatViewMark]
    /// With the head row.
    let rows: ClosedRange<Int>
    /// The cells that the view has a place for.
    let cells: ClosedRange<Int>
    /// The most bytes of the first cell.
    var firstCellBytes = ChatViewLimits.longCellBytes
}

extension ChatViewKind {
    var rules: ChatViewKindRules {
        let most = ChatViewLimits.rowsPerBlock
        return switch self {
        case .facts: .init(marks: ChatViewMark.allCases, rows: 1...most, cells: 2...2)
        case .tests: .init(marks: ChatViewMark.allCases, rows: 0...most, cells: 1...3)
        case .steps: .init(marks: ChatViewMark.allCases, rows: 1...most, cells: 1...2)
        case .files:
            .init(
                marks: ChatViewMark.allCases, rows: 1...most, cells: 1...3,
                firstCellBytes: ChatViewLimits.pathBytes)
        case .compare: .init(marks: [.now], rows: 2...most, cells: 2...8)
        case .chart: .init(marks: [], rows: 1...most, cells: 2...2)
        case .timeline: .init(marks: ChatViewMark.allCases, rows: 1...most, cells: 2...3)
        // A wrong reading could change what the user answers, so little is repaired.
        case .choice: .init(marks: [.now], rows: 2...12, cells: 2...3)
        case .link: .init(marks: [], rows: 1...most, cells: 2...3)
        case .show:
            .init(
                marks: [.changed], rows: 1...ChatSharedFileLimits.files, cells: 1...2,
                firstCellBytes: ChatViewLimits.pathBytes)
        // Rafu gives this block to the agent, so it is exact.
        case .view: .init(marks: [], rows: 1...1, cells: 1...1)
        }
    }
}

/// The reader of the lines between the two fence lines of one block.
///
/// It repairs a fault that has only one reading, and says so in
/// `ChatViewBlock.repairs`. Text that has no place goes into a note or into the
/// title, never away, and no number is made up. When two readings are possible, the
/// block stays text. It reads no file, and its cost is linear in the size of the
/// block.
enum ChatViewParser {
    /// - Parameter lines: The lines of the block, without the fence lines and
    ///   without line-break characters.
    static func parse(_ lines: [String]) throws(ChatViewBlockFailure) -> ChatViewBlock {
        let size = lines.reduce(max(lines.count - 1, 0)) { $0 + $1.utf8.count }
        guard size <= ChatViewLimits.blockBytes else { throw .init(.blockTooLarge) }
        guard let first = lines.firstIndex(where: { !ChatViewText.isBlank($0) }) else {
            throw .init(.noKind, line: 0)
        }
        var repairs: Set<ChatViewRepair> = first > 0 ? [.emptyLine] : []
        let head = try ChatViewHead(lines[first], line: first, repairs: &repairs)
        let rows = try ChatViewRow.rows(
            lines[(first + 1)...], of: head.kind, repairs: &repairs)
        var kinds = ChatViewKindReader(
            kind: head.kind, title: head.title, rows: rows, firstLine: first, repairs: repairs)
        let content = try kinds.content()
        if let title = kinds.title {
            guard title.utf8.count <= ChatViewLimits.longTitleBytes else {
                throw .init(.titleTooLarge, line: first)
            }
            if title.utf8.count > ChatViewLimits.titleBytes { kinds.repairs.insert(.longTitle) }
        }
        return ChatViewBlock(
            look: head.look, title: kinds.title, content: content,
            repairs: ChatViewRepair.allCases.filter(kinds.repairs.contains))
    }
}

/// `kind [SP look] [":" SP title]`, also with capital letters, with a dash in the
/// place of the colon, or with no sign before the title.
struct ChatViewHead {
    let kind: ChatViewKind
    var look: ChatViewLook?
    let title: String?

    init(_ line: String, line index: Int, repairs: inout Set<ChatViewRepair>)
        throws(ChatViewBlockFailure)
    {
        if line.utf8.contains(UInt8(ascii: "\t")) { repairs.insert(.space) }
        let line = line.replacing("\t", with: " ")
        guard !ChatViewText.hasForbiddenCharacter(line) else {
            throw .init(.controlCharacter, line: index)
        }
        let whole = ChatViewText.trimmed(line)
        var rest = Substring(whole)
        func word() -> Substring { rest.prefix { $0.isASCII && $0.isLetter } }

        let kindWord = word()
        rest = rest.dropFirst(kindWord.count)
        guard !kindWord.isEmpty, rest.first.map({ " :-–—".contains($0) }) ?? true else {
            throw .init(.badFirstLine, line: index)
        }
        guard let kind = Self.kind(kindWord.lowercased()) else {
            throw .init(.unknownKind(String(kindWord)), line: index)
        }
        self.kind = kind
        rest = rest.drop { $0 == " " }

        // "facts card layout" has a title, and no look.
        let next = word()
        let after = rest.dropFirst(next.count).drop { $0 == " " }
        if let look = ChatViewLook(rawValue: next.lowercased()),
            after.first.map({ ":-–—".contains($0) }) ?? true
        {
            self.look = look
            rest = after
        }
        if let sign = rest.first, ":-–—".contains(sign) { rest = rest.dropFirst() }
        let text = ChatViewText.trimmed(String(rest))
        title = text.isEmpty ? nil : text

        let exact = ([kind.rawValue, look?.rawValue].compactMap(\.self)).joined(separator: " ")
        let start = exact + (title == nil ? "" : ": ")
        if !line.hasPrefix(start) || (title == nil && whole != exact) {
            repairs.insert(.firstLine)
        }
        if kind == .choice, title == nil { throw .init(.choiceWithoutTitle, line: index) }
    }

    /// The word, also when it has or lacks an "s" at its end.
    private static func kind(_ word: String) -> ChatViewKind? {
        ChatViewKind(rawValue: word) ?? ChatViewKind(rawValue: word + "s")
            ?? (word.hasSuffix("s") ? ChatViewKind(rawValue: String(word.dropLast())) : nil)
    }
}

/// Small rules for the text of a block.
enum ChatViewText {
    /// Between two pieces of text that get one place.
    static let joint = " · "
    /// The words of a cell that the agent left empty.
    static let empty = "–"

    static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte | 0x20)
    }

    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar == "\u{FEFF}"
    }

    static func isBlank(_ line: String) -> Bool { line.unicodeScalars.allSatisfy(isSpace) }

    static func trimmed(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while let first = scalars.first, isSpace(first) { scalars.removeFirst() }
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
        return String(Substring(scalars))
    }

    /// Nil when nothing is left to join.
    static func joined(_ pieces: some Sequence<String>) -> String? {
        let text = pieces.filter { !$0.isEmpty }.joined(separator: joint)
        return text.isEmpty ? nil : text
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

    /// Digits, or digits in groups: `1,204` and `1,20,000`. The last group has 3
    /// digits, so a decimal comma (`1,5`) is no number and never reads as 15.
    static func hasDigitGroups(_ text: some Collection<UInt8>) -> Bool {
        let groups = text.split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false)
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isDigit) }) else { return false }
        guard groups.count > 1 else { return true }
        return groups[0].count <= 3 && groups.last?.count == 3
            && groups.dropFirst().allSatisfy { (2...3).contains($0.count) }
    }

    /// Nil for no number, and for one above the limit.
    static func count(_ text: some Collection<UInt8>) -> Int? {
        guard hasDigitGroups(text),
            let value = Int(String(decoding: text.filter(isDigit), as: UTF8.self)),
            value <= ChatViewLimits.largestCount
        else { return nil }
        return value
    }

    /// `text` between two backticks.
    static func withoutCodeMarks(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.count > 2, text.hasPrefix("`"), text.hasSuffix("`") else { return text }
        let inner = text.dropFirst().dropLast()
        return inner.contains("`") ? text : trimmed(String(inner))
    }

    /// The parts of `[title](address)` and `![title](address)`.
    static func markdownLink(_ text: String) -> (title: String, address: String)? {
        guard let match = text.wholeMatch(of: /!?\[([^\[\]]*)\]\(<?([^()<>]+)>?\)/) else {
            return nil
        }
        return (trimmed(String(match.1)), trimmed(String(match.2)))
    }
}
