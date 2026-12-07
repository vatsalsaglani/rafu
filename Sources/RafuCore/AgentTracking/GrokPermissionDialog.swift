import Foundation

/// The Grok Build (`grok` 2.0.13) permission dialog, read from the rows of a
/// terminal viewport. Pure: it reads lines and never touches a terminal.
///
/// The dialog (captures `d-perm1`, `d-perm2`, `e-perm-mcp`, `e-perm-long` of
/// the Grok Build spike; `Tests/RafuCoreTests/Fixtures/Grok`):
///
/// ```text
///   ┃
///   ┃  ›  Set capture-dir permissions to 700
///   ┃  │ chmod 700 capture-dir
///   ┃  e edit pattern
///   ┃
///   ┃  1 (○) Always allow: chmod 700 capture-dir
///   ┃  3 (●) Yes, proceed
///   ┃  4 (○) No, reject (type to add feedback)
///   ┃  5 (○) Never allow: chmod 700
///   ┃    (○) Yes, and don't ask again for anything (always-approve mode)
///   ┃
///
///   1/5:select  │  Tab:next option  │  e:edit pattern  │  Ctrl+c:cancel  │ …
/// ```
///
/// **The digit of an option is different in each dialog** ("Yes, proceed"
/// was 3 here and 2 in another dialog; 1 was "Always allow"). So the option
/// class comes from the exact option text only, and the digit is read from
/// that row each time. The row with `●` is not always "allow once", so
/// Rafu never presses Return. Any row Rafu does not know exactly gives `nil`:
/// Up next then shows "Open terminal".
public nonisolated struct GrokPermissionDialog: Equatable, Sendable {
    /// What an option does, by its exact text.
    public enum OptionClass: String, Equatable, Sendable {
        /// "Yes, proceed" (a command) or "Yes" (an edit or a tool): this call
        /// only.
        case allowOnce
        /// "No, reject (type to add feedback)". It also ends Grok's turn.
        case deny
        /// "Always allow: …": a lasting rule. Never offered.
        case remember
        /// "Never allow: …": a lasting rule. Never offered.
        case never
        /// "Yes, allow edits in … and memory for this session". Never offered.
        case sessionEdits
        /// "Yes, and don't ask again for anything (always-approve mode)".
        /// Never offered.
        case alwaysApprove
    }

    /// One option row: its digit (the key that chooses it; `nil` for the
    /// always-approve row, which has none), its text and its class.
    public struct Row: Equatable, Sendable {
        public let digit: Int?
        public let text: String
        public let optionClass: OptionClass
        public let isSelected: Bool
    }

    static let allowOnceCommandText = "Yes, proceed"
    static let allowOnceText = "Yes"
    static let denyText = "No, reject (type to add feedback)"
    static let rememberHead = "Always allow: "
    static let neverHead = "Never allow: "
    static let sessionEditsHead = "Yes, allow edits in "
    static let sessionEditsTail = " and memory for this session"
    static let alwaysApproveText =
        "Yes, and don't ask again for anything (always-approve mode)"
    static let scopeHints: Set<String> = [
        "e edit pattern", "← widen scope", "←/→ widen/narrow scope",
    ]
    static let hintTail = ":select  │  Tab:next option"
    static let selectedMark = "●"
    static let unselectedMark = "○"

    /// The title row (`›  <title>`): the tool's description for a command,
    /// "Allow Edit to <path>?" for an edit, "Allow <tool>?" for a tool.
    public let title: String
    /// The command rows as shown, after their `│ ` or `┆ ` mark. Empty for
    /// an edit.
    public let commandRows: [String]
    /// The options, top to bottom.
    public let rows: [Row]

    /// The command the rows show: a `·` at the end of a row is one space; a
    /// row with no `·` joins the next row with nothing (a word cut at the
    /// width). `nil` when the dialog shows no command rows.
    public var shownCommand: String? {
        guard !commandRows.isEmpty else { return nil }
        return commandRows.map { row in
            row.hasSuffix("·") ? String(row.dropLast()) + " " : row
        }.joined()
    }

    /// The one row of `optionClass`, or `nil` when there is none or more
    /// than one.
    public func row(_ optionClass: OptionClass) -> Row? {
        let found = rows.filter { $0.optionClass == optionClass }
        return found.count == 1 ? found[0] : nil
    }

    /// The dialog in `lines` (the full viewport), or `nil` unless every part
    /// is exactly as captured:
    ///
    /// - The dialog is the last run of rows that start, after at most two
    ///   spaces, with `┃`. After it come only blank rows and one hint row
    ///   that starts with `<a>/<b>:select  │  Tab:next option`.
    /// - Inside, top to bottom: a blank row; `›  <title>`; zero or more
    ///   command rows (the first starts `│ `, each next one `┆ `); an
    ///   optional scope hint; a blank row; the option rows; a blank row.
    /// - Option rows are `<digit> (○|●) <text>`; the last has no digit and
    ///   is the always-approve row. Exactly one row has `●`. The digits rise.
    ///   `<a>` and `<b>` are the first and the last digit.
    /// - Every option text has a known class; there is exactly one
    ///   allow-once row and exactly one deny row.
    public static func read(_ lines: [String]) -> GrokPermissionDialog? {
        let rows = lines.map(cleaned)
        guard let last = rows.lastIndex(where: { blockContent($0) != nil }) else { return nil }
        var first = last
        while first > 0, blockContent(rows[first - 1]) != nil { first -= 1 }
        // After the block: blank rows and exactly one hint row.
        let after = rows[(last + 1)...].filter { !$0.isEmpty }
        guard after.count == 1, let hint = hintDigits(after[0]) else { return nil }
        let block = rows[first...last].compactMap(blockContent)
        return parse(Array(block), hint: hint)
    }

    // MARK: Private

    private static func parse(_ block: [String], hint: (first: Int, last: Int))
        -> GrokPermissionDialog?
    {
        // Blank, title, …, blank.
        guard block.count >= 6, block[0].isEmpty, block[block.count - 1].isEmpty,
            let title = titleText(block[1])
        else { return nil }
        var index = 2
        var commandRows: [String] = []
        while index < block.count, let row = commandRow(block[index], first: commandRows.isEmpty) {
            commandRows.append(row)
            index += 1
        }
        if index < block.count, scopeHints.contains(trimmed(block[index])) { index += 1 }
        guard index < block.count, block[index].isEmpty else { return nil }
        index += 1
        let optionRows = block[index..<(block.count - 1)]
        guard optionRows.count >= 2 else { return nil }
        var options: [Row] = []
        for row in optionRows {
            guard let option = option(row) else { return nil }
            options.append(option)
        }
        // Only the last row has no digit, and it is the always-approve row.
        guard let lastOption = options.last, lastOption.digit == nil,
            lastOption.optionClass == .alwaysApprove
        else { return nil }
        let digits = options.dropLast().compactMap(\.digit)
        guard digits.count == options.count - 1,
            zip(digits, digits.dropFirst()).allSatisfy({ $0 < $1 }),
            digits.first == hint.first, digits.last == hint.last,
            options.filter(\.isSelected).count == 1
        else { return nil }
        let dialog = GrokPermissionDialog(title: title, commandRows: commandRows, rows: options)
        guard dialog.row(.allowOnce) != nil, dialog.row(.deny) != nil else { return nil }
        return dialog
    }

    /// The text after `┃` of a row that starts, after at most two spaces,
    /// with `┃`; `nil` for any other row. Inside, the content starts after
    /// two more spaces; a row with only `┃` is blank (`""`).
    static func blockContent(_ row: String) -> String? {
        let indent = row.prefix(while: { $0 == " " })
        guard indent.count <= 2 else { return nil }
        let rest = row.dropFirst(indent.count)
        guard rest.first == "┃" else { return nil }
        let content = rest.dropFirst()
        if content.allSatisfy({ $0 == " " }) { return "" }
        guard content.hasPrefix("  ") else { return nil }
        return String(content.dropFirst(2))
    }

    /// `1/5:select  │  Tab:next option…` after its indent: the two digits.
    private static func hintDigits(_ row: String) -> (first: Int, last: Int)? {
        let text = row.drop(while: { $0 == " " })
        let characters = Array(text.prefix(3))
        guard characters.count == 3, characters[1] == "/",
            let first = characters[0].wholeNumberValue, characters[0].isASCII,
            let last = characters[2].wholeNumberValue, characters[2].isASCII,
            text.dropFirst(3).hasPrefix(hintTail)
        else { return nil }
        return (first, last)
    }

    /// `›  <title>`: the title, or `nil`.
    private static func titleText(_ row: String) -> String? {
        guard row.hasPrefix("›") else { return nil }
        let title = trimmed(String(row.dropFirst()))
        return title.isEmpty ? nil : title
    }

    /// `│ <text>` (the first command row) or `┆ <text>` (a next one).
    private static func commandRow(_ row: String, first: Bool) -> String? {
        let mark = first ? "│ " : "┆ "
        guard row.hasPrefix(mark) else { return nil }
        let text = String(row.dropFirst(mark.count))
        return text.isEmpty ? nil : text
    }

    /// `<digit> (○|●) <text>`, or `  (○|●) <text>` for the row with no digit.
    private static func option(_ row: String) -> Row? {
        let characters = Array(row)
        guard characters.count > 6, characters[1] == " ", characters[2] == "(",
            characters[4] == ")", characters[5] == " "
        else { return nil }
        let digit: Int?
        if characters[0] == " " {
            digit = nil
        } else if characters[0].isASCII, let value = characters[0].wholeNumberValue,
            (1...9).contains(value)
        {
            digit = value
        } else {
            return nil
        }
        let mark = String(characters[3])
        guard mark == selectedMark || mark == unselectedMark else { return nil }
        let text = String(characters[6...])
        guard text == trimmed(text), let optionClass = optionClass(text) else { return nil }
        return Row(
            digit: digit, text: text, optionClass: optionClass, isSelected: mark == selectedMark)
    }

    /// The class of an option text, by exact text; `nil` for an unknown one.
    static func optionClass(_ text: String) -> OptionClass? {
        if text == allowOnceCommandText || text == allowOnceText { return .allowOnce }
        if text == denyText { return .deny }
        if text == alwaysApproveText { return .alwaysApprove }
        if text.hasPrefix(rememberHead), text.count > rememberHead.count { return .remember }
        if text.hasPrefix(neverHead), text.count > neverHead.count { return .never }
        if text.hasPrefix(sessionEditsHead), text.hasSuffix(sessionEditsTail),
            text.count > sessionEditsHead.count + sessionEditsTail.count
        {
            return .sessionEdits
        }
        return nil
    }

    /// NUL cells read as spaces; trailing spaces go.
    static func cleaned(_ line: String) -> String {
        var text = String(line.map { $0 == "\u{0}" ? " " : $0 })
        while text.last == " " || text.last == "\t" { text.removeLast() }
        return text
    }

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }
}
