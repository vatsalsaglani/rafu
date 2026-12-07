import Foundation

/// The Grok Build (`grok` 2.0.13) question card of one single-choice
/// question, read from the rows of a terminal viewport. Pure.
///
/// The card (capture `c-question` of the Grok Build spike):
///
/// ```text
///   ┃
///   ┃  Pick a colour
///   ┃
///   ┃
///   ┃  1 (○) Red
///   ┃  2 (○) Blue
///   ┃  z (○) Type your answer here
///   ┃
///   ┃  ↑/↓ navigate · y copy                                   Enter:submit
///   ┃
///
///   Tab:next answer  │  Esc:scrollback  │  Shift+x:dismiss  │  …
/// ```
///
/// One digit answers such a card at once (spike F15). A card of another
/// form (more questions, more choices, free text first) gives `nil`.
public nonisolated struct GrokQuestionCard: Equatable, Sendable {
    /// One choice row: its digit and its label.
    public struct Choice: Equatable, Sendable {
        public let digit: Int
        public let label: String
    }

    static let freeTextRow = "z (○) Type your answer here"
    static let navigationHead = "↑/↓ navigate"
    static let hintHead = "Tab:next answer"
    /// The most blank rows between the title and the first choice.
    static let maximumGapRows = 3

    /// The title row of the card.
    public let title: String
    /// The choices, in screen order, numbered 1, 2, 3, …
    public let choices: [Choice]

    /// The digit of the choice with exactly `label`, or `nil`.
    public func digit(for label: String) -> Int? {
        let found = choices.filter { $0.label == label }
        return found.count == 1 ? found[0].digit : nil
    }

    /// The card in `lines` (the full viewport), or `nil` unless every part is
    /// exactly as captured:
    ///
    /// - the card is the last run of rows that start, after at most two
    ///   spaces, with `┃`; after it come only blank rows and one hint row
    ///   that starts with `Tab:next answer`;
    /// - inside: a blank row, the title, one to three blank rows, the choice
    ///   rows `<digit> (○) <label>` numbered from 1 with no gap, the row
    ///   `z (○) Type your answer here`, a blank row, the navigation row
    ///   (`↑/↓ navigate …`) and a blank row.
    public static func read(_ lines: [String]) -> GrokQuestionCard? {
        let rows = lines.map(GrokPermissionDialog.cleaned)
        guard
            let last = rows.lastIndex(where: { GrokPermissionDialog.blockContent($0) != nil })
        else { return nil }
        var first = last
        while first > 0, GrokPermissionDialog.blockContent(rows[first - 1]) != nil { first -= 1 }
        let after = rows[(last + 1)...].filter { !$0.isEmpty }
        guard after.count == 1, after[0].drop(while: { $0 == " " }).hasPrefix(hintHead) else {
            return nil
        }
        let block = Array(rows[first...last].compactMap(GrokPermissionDialog.blockContent))
        return parse(block)
    }

    private static func parse(_ block: [String]) -> GrokQuestionCard? {
        // Blank, title, gap, choices, free text, blank, navigation, blank.
        guard block.count >= 8, block[0].isEmpty, block[block.count - 1].isEmpty,
            block[block.count - 2].hasPrefix(navigationHead), block[block.count - 3].isEmpty,
            block[block.count - 4] == freeTextRow
        else { return nil }
        let title = GrokPermissionDialog.trimmed(block[1])
        guard !title.isEmpty, title == block[1], choice(block[1]) == nil else { return nil }
        var index = 2
        var gap = 0
        while index < block.count, block[index].isEmpty {
            gap += 1
            index += 1
        }
        guard (1...maximumGapRows).contains(gap) else { return nil }
        let choiceRows = block[index..<(block.count - 4)]
        guard !choiceRows.isEmpty else { return nil }
        var choices: [Choice] = []
        for (offset, row) in choiceRows.enumerated() {
            guard let choice = choice(row), choice.digit == offset + 1 else { return nil }
            choices.append(choice)
        }
        guard Set(choices.map(\.label)).count == choices.count else { return nil }
        return GrokQuestionCard(title: title, choices: choices)
    }

    /// `<digit> (○) <label>`.
    private static func choice(_ row: String) -> Choice? {
        let characters = Array(row)
        guard characters.count > 6, characters[0].isASCII,
            let digit = characters[0].wholeNumberValue, (1...9).contains(digit),
            String(characters[1...5]) == " (○) "
        else { return nil }
        let label = String(characters[6...])
        guard !label.isEmpty, label == GrokPermissionDialog.trimmed(label) else { return nil }
        return Choice(digit: digit, label: label)
    }
}
