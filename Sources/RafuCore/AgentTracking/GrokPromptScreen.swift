import Foundation

/// Reads whether Grok Build's (`grok`) screen shows its idle prompt with an
/// empty input row and no card, menu, picker, pane or dialog. Pure, so it is
/// tested on screen captures.
///
/// The rule (pty captures of `grok` 2.0.13 at 40 to 100 columns, 2026-12-07:
/// the welcome screen, the end of a turn and of a cancelled turn in the
/// default, auto and plan modes; a running turn; typed text; the `/` menu;
/// the shortcuts menu; keyboard focus in the scrollback; the todo pane; the
/// Agent Dashboard; the folder-trust dialog) holds only when all of these
/// hold:
///
/// 1. No row starts (after spaces) with `┃`: Grok draws a question card or a
///    permission dialog with that bar.
/// 2. No row ends with `[stop]`: the spinner row of a running turn. Under
///    50 columns the hint row of a running turn loses `Ctrl+c:cancel`, so
///    this row is the only sign of the turn there.
/// 3. The last row that starts with `╭` and ends with `╮` (the input frame)
///    is followed by exactly one row `│ ❯` + spaces + `│` (an empty input
///    row), and then by a row that starts with `╰─` and ends with `─╯`. A
///    placeholder in the input row (`Build anything` with focus in the
///    scrollback or a pane, `Type a message…` after Escape on the welcome
///    screen, `Dispatch a new agent` on the dashboard) is not empty.
/// 4. Under the frame there are only blank rows and at most one other row:
///    - the idle hint row: exactly `Shift+Tab:mode` and `Ctrl+x:shortcuts`,
///      split by `│`, with an optional bracket tag (`[unified]`) at the end.
///      A running turn adds `Ctrl+c:cancel`, typed text and the `/` menu add
///      `Enter:send`, the scrollback and the panes show other hints;
///    - the bracket tag alone (the welcome screen at 80 columns and wider);
///    - `Grok Build` and the version, then the bracket tag (the welcome
///      screen under 80 columns).
///
/// The rule is strict on purpose: an unknown screen reads "not idle", and
/// Rafu then offers "Open terminal" instead of typing. Under 50 columns the
/// idle hint row loses `Ctrl+x:shortcuts`, so the idle prompt reads "not
/// idle" there. Screens that were not captured: the tasks pane with a task in
/// it (Ctrl+g with no task changes nothing on the screen), the prompt queue,
/// vim keys (only a setting in `~/.grok/config.toml` turns them on), and
/// other `grok` versions. The frame row's model and mode words are not read:
/// they differ by mode.
public nonisolated enum GrokPromptScreen {
    /// The first hint of the idle hint row.
    public static let idleHint = "Shift+Tab:mode"
    /// The hints of the idle hint row, in order, and nothing else.
    static let idleHints = [idleHint, "Ctrl+x:shortcuts"]

    /// `true` only when every rule above holds. An empty screen is `false`.
    public static func showsIdlePrompt(_ lines: [String]) -> Bool {
        let rows = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        if rows.contains(where: { $0.hasPrefix("┃") || $0.hasSuffix("[stop]") }) { return false }
        guard let top = rows.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }),
            top + 2 < rows.count
        else { return false }
        guard isEmptyInputRow(rows[top + 1]) else { return false }
        let bottom = rows[top + 2]
        guard bottom.hasPrefix("╰─"), bottom.hasSuffix("─╯") else { return false }
        let below = rows[(top + 3)...].filter { !$0.isEmpty }
        guard below.count <= 1 else { return false }
        guard let hint = below.first else { return true }
        return isBracketTag(hint) || isIdleHint(hint) || isVersionRow(hint)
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

    /// Exactly the idle hints split by `│`; the last one may carry the
    /// bracket tag after spaces.
    static func isIdleHint(_ row: String) -> Bool {
        var parts = row.split(separator: "│", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let last = parts.last {
            parts[parts.count - 1] = withoutBracketTag(last)
        }
        return parts == idleHints
    }

    /// `Grok Build`, a version made of digits and dots, then the bracket
    /// tag, such as `Grok Build  2.0.13 [unified]`.
    static func isVersionRow(_ row: String) -> Bool {
        let words = row.split(separator: " ")
        guard words.count == 4, words[0] == "Grok", words[1] == "Build",
            let first = words[2].first, first.isNumber,
            words[2].allSatisfy({ $0.isNumber || $0 == "." })
        else { return false }
        return isBracketTag(String(words[3]))
    }

    /// `text` without a bracket tag at its end (after at least one space).
    static func withoutBracketTag(_ text: String) -> String {
        guard let space = text.lastIndex(of: " ") else { return text }
        let tail = String(text[text.index(after: space)...])
        guard isBracketTag(tail) else { return text }
        return text[..<space].trimmingCharacters(in: .whitespaces)
    }
}
