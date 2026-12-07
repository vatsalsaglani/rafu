import Foundation

/// Reads whether Grok Build's (`grok`) screen shows its idle prompt with an
/// empty input row and no card, menu, picker or dialog. Pure, so it is tested
/// on screen captures.
///
/// The rule (pty captures of `grok` 2.0.13 at 80 and 100 columns: the welcome
/// screen, the end of a turn, the end of a cancelled turn) holds only when
/// all of these hold:
///
/// 1. No row starts (after spaces) with `┃`: Grok draws a question card or a
///    permission dialog with that bar.
/// 2. The last row that starts with `╭` and ends with `╮` (the input frame)
///    is followed by exactly one row `│ ❯` + spaces + `│` (an empty input
///    row), and then by a row that starts with `╰─` and ends with `─╯`.
/// 3. Under the frame there are only blank rows and at most one other row:
///    the bracket tag alone (`[unified]`), or the hint row that starts with
///    `Shift+Tab:mode` and has none of `Ctrl+c:cancel` (a turn runs),
///    `Enter:send` (the input holds text, or the `/` menu is open) and
///    `Tab:` (a focus hint of the scrollback or a card).
///
/// The rule is strict on purpose: an unknown screen reads "not idle", and
/// Rafu then offers "Open terminal" instead of typing. Screens that were not
/// captured: plan mode, keyboard focus in the scrollback, the tasks pane, the
/// dashboard, the folder-trust dialog, a width under 80 columns, vim keys.
/// The frame row's model and mode words are not read: they differ by mode.
public nonisolated enum GrokPromptScreen {
    /// The start of the idle hint row.
    public static let idleHint = "Shift+Tab:mode"
    /// Words of the hint row that rule out the idle prompt. A plain `Tab:`
    /// (not the `Shift+Tab:` of the idle hint) is checked on its own.
    static let busyHints = ["Ctrl+c:cancel", "Enter:send"]

    /// `true` only when every rule above holds. An empty screen is `false`.
    public static func showsIdlePrompt(_ lines: [String]) -> Bool {
        let rows = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        if rows.contains(where: { $0.hasPrefix("┃") }) { return false }
        guard let top = rows.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }),
            top + 2 < rows.count
        else { return false }
        guard isEmptyInputRow(rows[top + 1]) else { return false }
        let bottom = rows[top + 2]
        guard bottom.hasPrefix("╰─"), bottom.hasSuffix("─╯") else { return false }
        let below = rows[(top + 3)...].filter { !$0.isEmpty }
        guard below.count <= 1 else { return false }
        guard let hint = below.first else { return true }
        return isBracketTag(hint) || isIdleHint(hint)
    }

    /// `│ ❯` and then only spaces up to the closing `│`.
    static func isEmptyInputRow(_ row: String) -> Bool {
        guard row.hasPrefix("│"), row.hasSuffix("│"), row.count >= 3 else { return false }
        let inner = row.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        return inner == "❯"
    }

    /// A row that is one bracket tag only, such as `[unified]`.
    static func isBracketTag(_ row: String) -> Bool {
        row.hasPrefix("[") && row.hasSuffix("]") && row.count > 2
            && !row.dropFirst().dropLast().contains(where: { $0 == "[" || $0 == "]" || $0 == " " })
    }

    static func isIdleHint(_ row: String) -> Bool {
        row.hasPrefix(idleHint) && !busyHints.contains(where: { row.contains($0) })
            && !hasPlainTabHint(row)
    }

    /// `Tab:` that does not follow `+` (so `Shift+Tab:mode` does not count).
    static func hasPlainTabHint(_ row: String) -> Bool {
        var search = row.startIndex..<row.endIndex
        while let found = row.range(of: "Tab:", range: search) {
            if found.lowerBound == row.startIndex
                || row[row.index(before: found.lowerBound)] != "+"
            {
                return true
            }
            search = found.upperBound..<row.endIndex
        }
        return false
    }
}
