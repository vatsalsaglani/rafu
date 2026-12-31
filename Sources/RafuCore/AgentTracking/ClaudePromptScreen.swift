import Foundation

/// Reads whether Claude Code's screen shows its input box, and so takes a line.
/// Pure, so it is tested on screen captures.
///
/// The rule (a recording of Claude Code 2.1.358 at 90 columns): near the bottom
/// a row that starts with `❯` is directly between two rows of `─`. The upper row
/// has the name of the conversation when it has one (`──── Parser review ─`). The
/// box can hold text or a placeholder, and it also shows while Claude works. Each
/// question of Claude (channel warning, folder trust, resume, approvals) takes
/// the place of the box.
///
/// In doubt the answer is `false`: text of several rows in the box, or a list
/// with options below it.
public nonisolated enum ClaudePromptScreen {
    static let minimumRuleLength = 20
    /// The rows below the box that are not blank: the mode, the agents and a
    /// status line of the user. A box further up is text of a conversation.
    static let maximumRowsBelow = 8

    public static func showsInputBox(_ lines: [String]) -> Bool {
        let rows = lines.map(cleaned)
        guard let bottom = rows.lastIndex(where: isRule), bottom >= 2,
            isTopRule(rows[bottom - 2]), isInput(rows[bottom - 1])
        else { return false }
        let below = rows[(bottom + 1)...].filter { !$0.isEmpty }
        return below.count <= maximumRowsBelow && !below.contains(where: isOption)
    }

    /// A cell that was never written reads as NUL. The start of the row stays:
    /// the box begins in the first column, and quoted text does not.
    private static func cleaned(_ line: String) -> String {
        var row = line.map { $0 == "\u{0}" ? " " : $0 }
        while row.last?.isWhitespace == true { row.removeLast() }
        return String(row)
    }

    private static func isRule(_ row: String) -> Bool {
        row.count >= minimumRuleLength && row.allSatisfy { $0 == "─" }
    }

    /// A row of `─`, also with a name in it. A long name leaves few of them.
    private static func isTopRule(_ row: String) -> Bool {
        row.count >= minimumRuleLength && row.first == "─" && row.last == "─"
    }

    private static func isInput(_ row: String) -> Bool {
        guard row.hasPrefix("❯") else { return false }
        let rest = row.dropFirst()
        return rest.first?.isWhitespace != false && !isNumbered(rest)
    }

    /// `❯ 1. Yes`, `  2. No` and `❯ Exit`.
    private static func isOption(_ row: String) -> Bool {
        let text = row.drop(while: \.isWhitespace)
        return text.hasPrefix("❯") || isNumbered(text)
    }

    private static func isNumbered(_ text: Substring) -> Bool {
        let text = text.drop(while: \.isWhitespace)
        let digits = text.prefix { $0.isNumber }
        return !digits.isEmpty && text.dropFirst(digits.count).hasPrefix(".")
    }
}
