import Foundation

/// Reads whether Grok Build's (`grok`) screen shows its idle prompt with an
/// empty input row and no card, menu, picker, pane or dialog, or the known
/// "keyboard focus in the scrollback" screen. Pure, so it is tested on
/// screen captures.
///
/// The rule (pty captures of `grok` 2.0.13 at 40 to 100 columns, 2026-12-07:
/// the welcome screen, the end of a turn and of a cancelled turn in the
/// default, auto and plan modes; a running turn; typed text; the `/` menu;
/// the shortcuts menu; keyboard focus in the scrollback; the todo pane; the
/// Agent Dashboard; the folder-trust dialog) holds only when all of these
/// hold:
///
/// 1. No row at or under the input frame (rule 3) starts (after spaces) with
///    `┃`: Grok draws a question card or a permission dialog with that bar,
///    in place of the input frame. A `┃` block above an intact input frame is
///    scrollback history: `grok` 2.0.21 draws its automatic idle session
///    recap (`◆ Recap`) with the same bar (Rafu Lightning log `bar-or-stop`,
///    2026-12-16), and it stays on screen after the person returns to the
///    prompt. With no input frame, every `┃` row refuses.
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
///      screen under 80 columns);
///    - the menus of the welcome screen (`demo ▾  main ▾  Local ▾`) and then
///      that version text (`grok` 2.0.25 at 78 columns).
/// 5. The last rows above the frame show no work (`workSign`). `grok` 2.0.25
///    draws the empty input row and the idle hint row also while it loads a
///    session: only `⠸ Resuming session…` above the frame tells it. The same
///    for a prompt that waits for the start of the session (`▾ Queued 1`,
///    then `#1 <text>`); its hint row differs at 78 columns, and a narrow
///    screen of it was not captured.
///
/// The rule is strict on purpose: an unknown screen reads "not idle", and
/// Rafu then offers "Open terminal" instead of typing. A narrow terminal
/// shows a shorter idle hint row (`isNarrowIdleHint`). The rows of `grok`
/// 2.0.25 come from pty captures at 78 columns (2026-12-28): the welcome
/// screen, a resume, a start with a prompt, a turn and its end. Screens that were not captured: the tasks pane with a task in
/// it (Ctrl+g with no task changes nothing on the screen), the prompt queue,
/// vim keys (only a setting in `~/.grok/config.toml` turns them on), and
/// other `grok` versions. The frame row's model and mode words are not read:
/// they differ by mode.
///
/// **Scrollback focus** (`Verdict.scrollbackFocus`). Rules 1 and 2 hold, the
/// input row is exactly `│ ❯ Build anything` + spaces + `│`, and under the
/// frame there are only blank rows and exactly one hint row whose parts are
/// exactly `Ctrl+e:expand thinking` and `Space:prompt`, or those two and then
/// `Ctrl+l:add to chat` and `Ctrl+x:shortcuts` (captures at 60, 70 and 100
/// columns). `grok` 2.0.21 shows the same bottom rows after its automatic
/// idle session recap (`◆ Recap`), which moves the focus to the scrollback.
/// The recap row is not read: only a screenshot of it exists, and the bottom
/// rows are the proven part. Space moves the focus back to the prompt
/// (captured for 2.0.13; not proven after a recap).
public nonisolated enum GrokPromptScreen {
    /// What a Grok screen shows.
    public enum Verdict: Sendable, Equatable {
        /// The idle prompt with an empty input row (rules 1 to 4).
        case idle
        /// Keyboard focus in the scrollback, with the `Build anything`
        /// placeholder; Space moves the focus back to the prompt.
        case scrollbackFocus
        /// Any other screen, or an unknown one.
        case other
    }

    /// The first hint of the idle hint row.
    public static let idleHint = "Shift+Tab:mode"
    /// The hints of the idle hint row, in order, and nothing else.
    static let idleHints = [idleHint, "Ctrl+x:shortcuts"]
    /// The placeholder of the input row while the focus is in the scrollback.
    static let scrollbackPlaceholder = "❯ Build anything"
    /// The hint rows of scrollback focus, in order, and nothing else.
    static let scrollbackHints: [[String]] = [
        ["Ctrl+e:expand thinking", "Space:prompt"],
        ["Ctrl+e:expand thinking", "Space:prompt", "Ctrl+l:add to chat", "Ctrl+x:shortcuts"],
    ]

    /// `true` only when every rule above holds. An empty screen is `false`.
    public static func showsIdlePrompt(_ lines: [String]) -> Bool {
        classify(lines) == .idle
    }

    /// `true` only for the scrollback focus screen described above.
    public static func showsScrollbackFocus(_ lines: [String]) -> Bool {
        classify(lines) == .scrollbackFocus
    }

    /// Why `classify` gave its verdict, in fixed words only (never screen
    /// text), for the delivery log: `bar`, `stop`, `no-frame`, `no-bottom`,
    /// `resuming`, `spinner`, `queued`, `input-text`, `rows-below=N`,
    /// `hint-unknown`, `idle`, `scrollback`.
    public static func shapeReport(_ lines: [String]) -> String {
        let rows = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        if rows.contains(where: { $0.hasSuffix("[stop]") }) { return "stop" }
        if hasCardBar(rows) { return "bar" }
        guard let top = rows.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }),
            top + 2 < rows.count
        else { return "no-frame rows=\(rows.count)" }
        let bottom = rows[top + 2]
        guard bottom.hasPrefix("╰─"), bottom.hasSuffix("─╯") else { return "no-bottom" }
        if let work = workSign(above: top, in: rows) { return work }
        let below = rows[(top + 3)...].filter { !$0.isEmpty }
        switch classify(lines) {
        case .idle: return "idle"
        case .scrollbackFocus: return "scrollback"
        case .other: break
        }
        if !isEmptyInputRow(rows[top + 1]) {
            return "input-text cells=\(rows[top + 1].count)"
        }
        if below.count > 1 { return "rows-below=\(below.count)" }
        return "hint-unknown parts=\(below.first?.split(separator: "│").count ?? 0)"
    }

    /// The verdict for one screen. An empty or unknown screen is `.other`.
    public static func classify(_ lines: [String]) -> Verdict {
        let rows = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        if rows.contains(where: { $0.hasSuffix("[stop]") }) || hasCardBar(rows) { return .other }
        guard let top = rows.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }),
            top + 2 < rows.count
        else { return .other }
        let bottom = rows[top + 2]
        guard bottom.hasPrefix("╰─"), bottom.hasSuffix("─╯") else { return .other }
        guard workSign(above: top, in: rows) == nil else { return .other }
        let below = rows[(top + 3)...].filter { !$0.isEmpty }
        let input = rows[top + 1]
        if isEmptyInputRow(input) {
            guard below.count <= 1 else { return .other }
            guard let hint = below.first else { return .idle }
            return isBracketTag(hint) || isIdleHint(hint) || isVersionRow(hint)
                || isWelcomeMenuRow(hint)
                || isNarrowIdleHint(hint, frameTop: rows[top]) ? .idle : .other
        }
        if inputRowText(input) == scrollbackPlaceholder, below.count == 1,
            isScrollbackHint(below[0])
        {
            return .scrollbackFocus
        }
        return .other
    }

    /// The text between the two `│` of an input row, trimmed; `nil` when the
    /// row is not one.
    static func inputRowText(_ row: String) -> String? {
        guard row.hasPrefix("│"), row.hasSuffix("│"), row.count >= 3 else { return nil }
        return row.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
    }

    /// Rule 1: a `┃` row at or under the last input frame top, or anywhere
    /// when there is no input frame. Rows are already trimmed.
    static func hasCardBar(_ rows: [String]) -> Bool {
        let top = rows.lastIndex(where: { $0.hasPrefix("╭") && $0.hasSuffix("╮") }) ?? 0
        return rows[top...].contains(where: { $0.hasPrefix("┃") })
    }

    /// Rule 5: the sign of work in the last rows above the input frame, as a
    /// fixed word. A spinner is one Braille character that is not blank, then a
    /// space; the rows of the welcome logo have no such space.
    static func workSign(above top: Int, in rows: [String]) -> String? {
        let above = rows[..<top].reversed().drop(while: \.isEmpty)
        if above.drop(while: isQueuedPrompt).first?.hasPrefix("▾ Queued ") == true {
            return "queued"
        }
        guard let row = above.first, let mark = row.unicodeScalars.first,
            ("\u{2801}"..."\u{28FF}").contains(mark), row.dropFirst().first == " "
        else { return nil }
        return row.dropFirst(2).hasPrefix("Resuming session") ? "resuming" : "spinner"
    }

    /// `#1 <text>`, one row of the queue.
    private static func isQueuedPrompt(_ row: String) -> Bool {
        guard row.hasPrefix("#"), let space = row.firstIndex(of: " ") else { return false }
        let number = row[..<space].dropFirst()
        return !number.isEmpty && number.allSatisfy(\.isNumber)
    }

    /// `│ ❯` and then only spaces up to the closing `│`.
    static func isEmptyInputRow(_ row: String) -> Bool {
        inputRowText(row) == "❯"
    }

    /// A row that is one bracket tag only, such as `[unified]`.
    static func isBracketTag(_ row: String) -> Bool {
        row.hasPrefix("[") && row.hasSuffix("]") && row.count > 2
            && !row.dropFirst().dropLast().contains(where: { $0 == "[" || $0 == "]" || $0 == " " })
    }

    /// Exactly the idle hints split by `│`; the last one may carry the
    /// bracket tag after spaces.
    static func isIdleHint(_ row: String) -> Bool {
        hintParts(row) == idleHints
    }

    /// A narrow terminal drops the second hint: only `Shift+Tab:mode` stays.
    /// A busy narrow screen shows the same row (captured at 30 and 40
    /// columns), but its spinner row ends with `[stop]`, which `classify`
    /// refuses first. A wide screen must still show both hints.
    static func isNarrowIdleHint(_ row: String, frameTop: String) -> Bool {
        frameTop.count < narrowFrameWidth && hintParts(row) == [idleHint]
    }

    /// Captured: one hint up to 45 columns, both hints from 60 columns.
    static let narrowFrameWidth = 56

    /// Exactly one of the scrollback hint lists split by `│`; the last one
    /// may carry the bracket tag after spaces.
    static func isScrollbackHint(_ row: String) -> Bool {
        scrollbackHints.contains(hintParts(row))
    }

    /// The parts of a hint row split by `│`, trimmed, with the bracket tag
    /// removed from the last part.
    static func hintParts(_ row: String) -> [String] {
        var parts = row.split(separator: "│", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if let last = parts.last {
            parts[parts.count - 1] = withoutBracketTag(last)
        }
        return parts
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

    /// One to three menus, each with `▾` after it, and then the version row, such
    /// as `demo ▾  main ▾  Local ▾      Grok Build  2.0.25 [unified]`.
    static func isWelcomeMenuRow(_ row: String) -> Bool {
        let words = row.split(separator: " ")
        let menus = words.dropLast(4)
        return isVersionRow(words.suffix(4).joined(separator: " ")) && menus.last == "▾"
            && menus.first != "▾" && (1...3).contains(row.count { $0 == "▾" })
            && !menus.contains { $0.contains { "│[:".contains($0) } }
    }

    /// `text` without a bracket tag at its end (after at least one space).
    static func withoutBracketTag(_ text: String) -> String {
        guard let space = text.lastIndex(of: " ") else { return text }
        let tail = String(text[text.index(after: space)...])
        guard isBracketTag(tail) else { return text }
        return text[..<space].trimmingCharacters(in: .whitespaces)
    }
}
