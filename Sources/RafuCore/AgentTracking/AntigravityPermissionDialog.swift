import Foundation

/// The Antigravity (`agy` 1.5.20 and 1.6.7) command permission dialog, read from the
/// visible rows of a terminal. Pure: it reads lines and never touches a
/// terminal.
///
/// Rows of the dialog, top to bottom (hand capture of `agy` 1.5.20 in a Rafu
/// Lightning terminal; the same dialog shows in `accept-edits` and `plan`;
/// `auto` asks nothing for a safe command):
///
/// ```text
/// Command
/// ────────────────────────────
/// Requesting permission for:
///   mkdir capture-dir
/// Run this command?
/// > 1. Yes, run command
///   2. Yes, and always allow in this conversation for commands that start with 'mkdir'
///   3. Yes, and always allow for commands that start with 'mkdir' (Persist to settings.json)
///   4. No, cancel
///
///   ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
///   esc to cancel
/// ```
///
/// A long command wraps, then is cut with `...` (about six rows). The
/// quoted prefix is the first word, or more (`'git status'`, or the whole
/// command for `rm`). One digit answers at once, with no Return: 1 = allow
/// once, 2 = allow in this conversation, 3 = allow always and write a rule
/// to `settings.json`, 4 = no. Exact column spacing is not known, so rows
/// are compared trimmed, with runs of spaces collapsed; a wrapped option
/// row is joined to its row with one space. NUL cells count as spaces.
///
/// `agy` 1.6.7 draws the same dialog with three differences (recordings at
/// 48, 100 and 120 columns, `docs/references/antigravity-cli.md`):
///
/// - up to some rows of `Reason: …` between the rule and the request row;
/// - the footer in small letters, on one row or on two;
/// - the mode, the model and `⚑ 1 needs you · alt+[ agents` on the row of
///   "esc to cancel".
///
/// It wraps at the width less six columns, also after a hyphen, so the
/// fixed part and the prefix of rows 2 and 3 are compared with no spaces.
///
/// Only this dialog is known. A file-edit or tool-server dialog was not
/// captured, so `read` returns `nil` for it, and Up next shows "Open
/// terminal".
public nonisolated struct AntigravityPermissionDialog: Equatable, Sendable {
    /// What an option does.
    public enum OptionClass: String, Equatable, Sendable {
        /// "Yes, run command": allows this one call.
        case allowOnce
        /// "No, cancel": denies this one call.
        case denyOnce
        /// "… always allow in this conversation …": a grant for the session.
        case conversation
        /// "… (Persist to settings.json)": a lasting rule in the person's
        /// settings. Never offered from Up next.
        case persist
    }

    /// One option row: its number (the key that chooses it), its whole
    /// text and its class.
    public struct Row: Equatable, Sendable {
        public let number: Int
        public let text: String
        public let optionClass: OptionClass
    }

    public static let title = "Command"
    static let requestLine = "Requesting permission for:"
    static let questionLine = "Run this command?"
    static let allowOnceText = "Yes, run command"
    static let denyOnceText = "No, cancel"
    static let conversationHead =
        "Yes, and always allow in this conversation for commands that start with '"
    static let conversationTail = "'"
    static let persistHead = "Yes, and always allow for commands that start with '"
    static let persistTail = "' (Persist to settings.json)"
    static let navigationFooter = "↑/↓ Navigate · tab Amend · ctrl+g edit/expand command"
    /// The footer rows before "esc to cancel", in each known form.
    static let navigationFooters: [[String]] = [
        [navigationFooter],
        ["↑/↓ navigate · tab amend · ctrl+g edit/expand command"],
        ["↑/↓ navigate · tab amend", "ctrl+g edit/expand command"],
    ]
    static let cancelFooter = "esc to cancel"
    /// The end of the last row in 1.6.7. Any other count is another state:
    /// more than one question waits, and the screen shows only one.
    static let oneWaits = "⚑ 1 needs you · alt+[ agents"
    static let reasonPrefix = "Reason: "
    static let maximumReasonRows = 8
    static let maximumReasonLength = 300
    /// `agy` 1.6.7 wraps the text of the dialog this far before the edge.
    static let wrapMargin = 6
    /// The most rows the command may take between the two fixed lines.
    static let maximumCommandRows = 16
    /// Marks a terminal UI draws before the selected row. The capture shows
    /// `>`; the others are the usual glyphs for the same mark.
    static let selectionMarks: Set<Character> = [">", "❯", "›", "▸", "▶"]
    static let modes: Set<String> = [
        "auto", "plan", "accept-edits", "accept edits", "accept_edits",
    ]

    /// The options, in screen order: 1 allow once, 2 conversation, 3
    /// persist, 4 deny once.
    public let rows: [Row]
    /// The number of the row with the selection mark.
    public let selectedNumber: Int
    /// The quoted command prefix of rows 2 and 3.
    public let commandPrefix: String
    /// The command rows as shown: the indent and trailing spaces trimmed,
    /// inner spaces kept exactly.
    public let shownCommandRows: [String]
    /// The command rows as one text for the person, when the status message
    /// does not give the whole command. A row break is one space; where it is
    /// not certain that a space was there, the break stays. `nil` when a row
    /// break can be a line break of the command (the next word did fit, so
    /// `agy` had no reason to wrap), or when a row ends with `...` or `…`.
    public let shownCommand: String?
    /// The text after "Reason: ", at most `maximumReasonLength` characters.
    /// The model writes it: it is only for the person, never for a check.
    public let reason: String?

    public func row(number: Int) -> Row? { rows.first { $0.number == number } }

    public func row(_ optionClass: OptionClass) -> Row? {
        rows.first { $0.optionClass == optionClass }
    }

    /// Whether the dialog shows exactly `command`, and the quoted prefix is a
    /// part of it (`agy` 1.6.7 quotes the second command of `a; b`). Each command row (its indent trimmed) must appear in the
    /// command exactly, spaces included, in order; only at a row join may
    /// the command hold a run of white space (the wrap point or a line
    /// break) that the screen does not show. Nothing may be left over. A
    /// command that `agy` cut with `...` therefore never matches: the row
    /// is then "Open terminal" only.
    public func shows(command: String) -> Bool {
        guard Self.packed(command).contains(Self.packed(commandPrefix)), !shownCommandRows.isEmpty
        else { return false }
        var rest = Substring(command).drop(while: \.isWhitespace)
        for (index, row) in shownCommandRows.enumerated() {
            if index > 0 { rest = rest.drop(while: \.isWhitespace) }
            guard !row.isEmpty, rest.hasPrefix(row) else { return false }
            rest = rest.dropFirst(row.count)
        }
        return rest.allSatisfy(\.isWhitespace)
    }

    /// Whether the command rows start with `start` and go on after it, with
    /// the row joins of `shows(command:)`.
    func showsCommand(startingWith start: String) -> Bool {
        var rest = Substring(start)
        for (index, row) in shownCommandRows.enumerated() {
            if index > 0 { rest = rest.drop(while: \.isWhitespace) }
            if rest.count <= row.count {
                return row.hasPrefix(rest)
                    && (rest.count < row.count || index + 1 < shownCommandRows.count)
            }
            guard rest.hasPrefix(row) else { return false }
            rest = rest.dropFirst(row.count)
        }
        return false
    }

    /// The dialog in `lines` (the full viewport), or `nil` unless every part
    /// is there exactly:
    ///
    /// - no code fence in view (text in a fence is a quotation);
    /// - "Command", an optional rule row, an optional Reason (only after a
    ///   rule row), "Requesting permission for:", one to
    ///   `maximumCommandRows` command rows, "Run this command?";
    /// - then exactly the four option rows of the table, numbered 1 to 4, of
    ///   which exactly one carries the selection mark, and rows 2 and 3 name
    ///   the same prefix;
    /// - then only the footer rows, at most one status row (`auto · Gemini
    ///   … · high`) and blank rows: the dialog is the tail of the screen.
    ///   When the last row counts the questions, the count is 1.
    ///
    /// The dialog block must be unique: between the title and "Run this
    /// command?" there is exactly one "Requesting permission for:" row, no
    /// second "Command" row and no rule row other than the one under the
    /// title, and the rows just above the title hold no second request row,
    /// no Reason and no second title with its rule. A Reason row is never
    /// one of the fixed rows and never looks like an option.
    /// So a command whose text imitates those rows (`Command`, a rule,
    /// `Requesting permission for:`, `echo safe`) gives no dialog.
    public static func read(_ lines: [String]) -> AntigravityPermissionDialog? {
        let exact = lines.map(cleaned)
        let rows = exact.map(normalized)
        guard !rows.contains(where: { $0.hasPrefix("```") || $0.hasPrefix("~~~") }) else {
            return nil
        }
        guard let question = rows.lastIndex(of: questionLine) else { return nil }
        // The highest request row close enough to the question.
        let window = max(0, question - maximumCommandRows - 1)..<question
        guard let request = rows[window].firstIndex(of: requestLine) else { return nil }
        let commandRows = (request + 1..<question).map { exact[$0] }.filter { !$0.isEmpty }
        guard !commandRows.isEmpty else { return nil }
        guard let header = header(above: request, in: rows) else { return nil }
        // One dialog only: no imitated rows inside the block or just above it.
        let inside = rows[(request + 1)..<question]
        guard
            !inside.contains(where: {
                $0 == requestLine || $0 == title || $0 == questionLine || isRule($0)
            }),
            !holdsAnotherDialog(
                rows[max(0, header.title - maximumCommandRows - 2)..<header.title])
        else { return nil }
        return options(
            after: rows[(question + 1)...], commandRows: commandRows,
            shownCommand: joinedCommand(
                lines[(request + 1)..<question], width: header.width), reason: header.reason)
    }

    // MARK: Private

    private struct RawOption {
        let marked: Bool
        let number: Int
        var text: String
        /// A blank row came after this option row.
        var closed = false
    }

    /// The title row above the request row, and the width of the rule under
    /// it. Between the rule and the request row there may be one Reason.
    private static func header(above request: Int, in rows: [String])
        -> (title: Int, width: Int?, reason: String?)?
    {
        let above = (0..<request).reversed().filter { !rows[$0].isEmpty }
        guard let nearest = above.first else { return nil }
        if rows[nearest] == title { return (nearest, nil, nil) }
        guard
            let rule = above.prefix(maximumReasonRows + 1).firstIndex(where: { isRule(rows[$0]) }),
            above.indices.contains(rule + 1), rows[above[rule + 1]] == title
        else { return nil }
        // Bottom to top.
        let reason = above[..<rule].map { rows[$0] }
        if let first = reason.last {
            guard first.hasPrefix(reasonPrefix),
                !reason.contains(where: {
                    $0 == title || $0 == requestLine || $0 == questionLine || option($0) != nil
                })
            else { return nil }
        }
        return (above[rule + 1], rows[above[rule]].count, joinedReason(reason.reversed()))
    }

    /// The Reason rows as one text. A row that ends in the middle of a word
    /// with a hyphen gets no space after it.
    private static func joinedReason(_ rows: [String]) -> String? {
        guard !rows.isEmpty else { return nil }
        var text = ""
        for row in rows {
            let inWord = text.hasSuffix("-") && !text.hasSuffix(" -")
            text += (text.isEmpty || inWord ? "" : " ") + row
        }
        text = String(text.dropFirst(reasonPrefix.count))
        return text.count > maximumReasonLength
            ? text.prefix(maximumReasonLength - 1) + "…" : text
    }

    /// Rows that can only be the top of a dialog: then the title below them
    /// is an imitation.
    private static func holdsAnotherDialog(_ rows: ArraySlice<String>) -> Bool {
        let content = rows.filter { !$0.isEmpty }
        return content.contains { $0 == requestLine || $0.hasPrefix(reasonPrefix) }
            || zip(content, content.dropFirst()).contains { $0 == title && isRule($1) }
    }

    /// See `shownCommand`. `lines` are the command rows as drawn.
    private static func joinedCommand(_ lines: ArraySlice<String>, width: Int?) -> String? {
        let rows = lines.map { line in
            var row = Substring(line.map { $0 == "\u{0}" ? " " : $0 })
            while row.last?.isWhitespace == true { row.removeLast() }
            return row
        }.filter { !$0.isEmpty }
        guard let first = rows.first,
            !rows.contains(where: { $0.hasSuffix("...") || $0.hasSuffix("…") })
        else { return nil }
        var text = String(first.drop(while: \.isWhitespace))
        guard rows.count > 1 else { return text }
        guard let width else { return nil }
        for (row, next) in zip(rows, rows.dropFirst()) {
            let body = next.drop(while: \.isWhitespace)
            let word = body.prefix { !$0.isWhitespace }
            // `agy` also breaks after a hyphen, with no space there.
            let part = word.firstIndex(of: "-").map { word[...$0] } ?? word
            let space = row.last == "-" ? 0 : 1
            guard row.count + space + part.count > width - wrapMargin else { return nil }
            // After a hyphen, or in a word that fills the row, a space is
            // not certain.
            let isCertain = row.last != "-" && row.count < width - wrapMargin
            text += (isCertain ? " " : "\n") + body
        }
        return text
    }

    /// `text` with no white space at all.
    private static func packed(_ text: String) -> String {
        text.filter { !$0.isWhitespace }
    }

    /// The four options and the tail after them.
    private static func options(
        after rest: ArraySlice<String>, commandRows: [String], shownCommand: String?,
        reason: String?
    ) -> AntigravityPermissionDialog? {
        var raw: [RawOption] = []
        var index = rest.startIndex
        while index < rest.endIndex {
            let row = rest[index]
            if row.isEmpty {
                if !raw.isEmpty { raw[raw.count - 1].closed = true }
                index += 1
                continue
            }
            if let option = option(row) {
                guard raw.count < 4 else { return nil }
                raw.append(option)
            } else if raw.count == 4, isFooter(row) {
                break
            } else if let last = raw.last, !last.closed {
                // A wrapped option row.
                raw[raw.count - 1].text += " " + row
            } else {
                return nil
            }
            index += 1
        }
        guard raw.count == 4, isTail(rest[index...]) else { return nil }
        let marked = raw.filter(\.marked)
        guard marked.count == 1, let selected = marked.first?.number else { return nil }
        guard raw.map(\.number) == [1, 2, 3, 4] else { return nil }
        let texts = raw.map { normalized($0.text) }
        guard texts[0] == allowOnceText, texts[3] == denyOnceText,
            let conversation = quoted(texts[1], head: conversationHead, tail: conversationTail),
            let persist = quoted(texts[2], head: persistHead, tail: persistTail),
            packed(conversation) == packed(persist)
        else { return nil }
        let classes: [OptionClass] = [.allowOnce, .conversation, .persist, .denyOnce]
        return AntigravityPermissionDialog(
            rows: zip(raw, zip(texts, classes)).map {
                Row(number: $0.number, text: $1.0, optionClass: $1.1)
            },
            selectedNumber: selected,
            // A break after a hyphen joined with a space: keep the other one.
            commandPrefix: conversation.count <= persist.count ? conversation : persist,
            shownCommandRows: commandRows, shownCommand: shownCommand, reason: reason)
    }

    /// `> 1. Yes, run command` or `2. …`: an optional mark, a number, a dot,
    /// a space, then the text.
    private static func option(_ row: String) -> RawOption? {
        var text = Substring(row)
        var marked = false
        if let first = text.first, selectionMarks.contains(first) {
            marked = true
            text = text.dropFirst().drop(while: { $0 == " " })
        }
        let digits = text.prefix(while: \.isASCII).prefix(while: \.isNumber)
        guard digits.count == 1, let number = Int(digits) else { return nil }
        text = text.dropFirst(digits.count)
        guard text.hasPrefix(". ") else { return nil }
        let body = text.dropFirst(2).trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        return RawOption(marked: marked, number: number, text: body)
    }

    /// The text between the quotes of `head` and `tail`, when `text` is
    /// exactly that; a row break can add or hide a space.
    private static func quoted(_ text: String, head: String, tail: String) -> String? {
        let parts = text.split(separator: "'", omittingEmptySubsequences: false)
        guard parts.count == 3, packed(String(parts[0]) + "'") == packed(head),
            packed("'" + String(parts[2])) == packed(tail), !packed(String(parts[1])).isEmpty
        else { return nil }
        return String(parts[1])
    }

    private static func isFooter(_ row: String) -> Bool {
        let text = normalized(row)
        return navigationFooters.contains { $0.first == text }
            || text == navigationFooter + " · " + cancelFooter || isCancelRow(text)
    }

    /// "esc to cancel", then (1.6.7) the mode, model and effort, then the
    /// count of the questions.
    private static func isCancelRow(_ text: String) -> Bool {
        guard text.hasPrefix(cancelFooter) else { return false }
        var rest = text.dropFirst(cancelFooter.count)
        guard !rest.isEmpty else { return true }
        guard rest.first == " " else { return false }
        rest = rest.dropFirst()
        if rest == oneWaits { return true }
        if rest.hasSuffix(" · " + oneWaits) { rest = rest.dropLast(oneWaits.count + 3) }
        return !rest.contains("⚑") && isStatusLine(String(rest))
    }

    /// After the options: the footer rows in order, then at most one status
    /// row, with blank rows anywhere.
    private static func isTail(_ rest: ArraySlice<String>) -> Bool {
        var content = rest.filter { !$0.isEmpty }.map(normalized)[...]
        if content.first == navigationFooter + " · " + cancelFooter {
            content = content.dropFirst()
        } else {
            if let footer = navigationFooters.first(where: { content.starts(with: $0) }) {
                content = content.dropFirst(footer.count)
            }
            if let next = content.first, isCancelRow(next) { content = content.dropFirst() }
        }
        if let next = content.first, isStatusLine(next) { content = content.dropFirst() }
        return content.isEmpty
    }

    /// `auto · Gemini 4 Neon · high`: mode · model · effort.
    private static func isStatusLine(_ text: String) -> Bool {
        guard text.count <= 120 else { return false }
        let segments = text.split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == "·" || $0 == "•" }
        ).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (2...4).contains(segments.count), let mode = segments.first,
            modes.contains(mode.lowercased()), !text.contains("⚑")
        else { return false }
        return segments.allSatisfy { !$0.isEmpty && $0.count <= 48 }
    }

    /// A row of only rule characters.
    private static func isRule(_ row: String) -> Bool {
        let rules: Set<Character> = ["─", "━", "═", "-", "—", "▔", "▁"]
        return row.count >= 3 && row.allSatisfy { rules.contains($0) }
    }

    private static func cleaned(_ line: String) -> String {
        String(line.map { $0 == "\u{0}" ? " " : $0 }).trimmingCharacters(in: .whitespaces)
    }

    private static func normalized(_ row: String) -> String {
        row.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }
}

/// How many independent signals Rafu needs before it may press a key for
/// Antigravity. The decision record about answering agent requests from the
/// Up next row (ADR 0042, amendment of 2027-01-01) holds the risk.
public nonisolated enum AntigravityAnswerPolicy {
    /// `true`: with no answer hook, the terminal status and the screen are
    /// enough. Both come through the output of one terminal. `false`: the
    /// answer hook is necessary, as before 2027-01-01. A connected hook is
    /// always necessary for the match, with either value.
    public static let allowsTwoSignals = true
    /// `agy` 1.6.7 cuts a longer command in the status message after this
    /// many characters and adds "…" (recording of a 690-character command;
    /// the screen showed all of it).
    public static let cutCommandLength = 79
}

/// One Antigravity permission question that Up next may answer: the terminal
/// status, the screen and, when it is connected, the hook event agree. Pure.
public nonisolated struct AntigravityPermissionMatch: Equatable, Sendable {
    /// The label `agy` puts in the status message for a tool (`Approve
    /// <label>: <detail>`), by `toolCall.name`. Only the checked pair: the
    /// hand capture showed "Approve Bash" for `run_command`.
    public static let toolLabels: [String: String] = [
        AgentPermissionRequestSummary.antigravityCommandToolName: "Bash"
    ]

    /// The command from the hook or the status. Only when the status is cut
    /// and there is no hook, it is the text on the screen: see `screenRows`.
    public let command: String
    /// Set only when `command` came from the screen: its rows as shown. That
    /// text is for the card and for the same check at the click, and for
    /// nothing else: no rule, no log.
    public let screenRows: [String]?
    /// `AntigravityPermissionDialog.reason`. Only for the card; no log.
    public let reason: String?
    public var isFromScreen: Bool { screenRows != nil }
    public let allow: AntigravityPermissionDialog.Row
    public let deny: AntigravityPermissionDialog.Row
    /// "… always allow in this conversation …". Modelled, never offered
    /// while `CanvasAgentRequest.PersistPolicy.current` keeps session
    /// grants off.
    public let conversation: AntigravityPermissionDialog.Row?

    /// The status messages `agy` may send for `command` of `toolName`, or
    /// `[]` for a tool with no checked label:
    ///
    /// - "Approve Bash", the brief form (`AGY_CLI_OSC7501_MESSAGES=brief`,
    ///   hand capture of `agy` 1.5.20);
    /// - "Approve Bash: <command>", the default form, which the `agy`
    ///   changelog says carries "details such as the pending command"
    ///   (live capture with only `AGY_CLI_OSC7501=on`: "Approve Bash: date
    ///   > b.txt");
    /// - the default form of a long command, which `agy` 1.6.7 cuts
    ///   (`AntigravityAnswerPolicy.cutCommandLength`).
    ///
    /// A detailed message that names another command never matches.
    public static func statusMessages(toolName: String, command: String) -> [String] {
        guard let label = toolLabels[toolName] else { return [] }
        let limit = AntigravityAnswerPolicy.cutCommandLength
        let named = command.count > limit + 1 ? command.prefix(limit) + "…" : command
        return ["Approve \(label)", "Approve \(label): \(command)"]
            + (named == command ? [] : ["Approve \(label): \(named)"])
    }

    /// The brief form of the status message for a command.
    public static let briefMessage = "Approve Bash"

    /// The command that the default form of the status message names, or
    /// `nil` for the brief form and any other message.
    public static func command(inStatusMessage message: String) -> String? {
        let head = briefMessage + ": "
        guard message.hasPrefix(head), message.count > head.count else { return nil }
        return String(message.dropFirst(head.count))
    }

    /// The match with no hook event, or `nil` unless the status is a
    /// permission question of Antigravity with an exact message "Approve
    /// Bash: <command>", and the screen shows the command dialog with no cut
    /// row and no row break that can be a line break (`shownCommand`), and:
    ///
    /// - the message holds the whole command, and the screen shows exactly
    ///   that command; or
    /// - the message is cut, and the part before the "…" starts the command
    ///   on the screen. The command is then the text on the screen.
    public static func match(
        status: AntigravityTerminalStatus, dialog: AntigravityPermissionDialog?
    ) -> AntigravityPermissionMatch? {
        guard status.app == .antigravity, status.isPermission, status.messageIsExact,
            let named = status.message.flatMap(command(inStatusMessage:)),
            !named.contains(where: \.isNewline),
            let dialog, let shown = dialog.shownCommand
        else { return nil }
        guard isCut(named) else {
            return AntigravityPermissionMatch(command: named, dialog: dialog)
        }
        let start = String(named.dropLast())
        guard start.count == AntigravityAnswerPolicy.cutCommandLength,
            dialog.showsCommand(startingWith: start)
        else { return nil }
        return AntigravityPermissionMatch(
            command: shown, dialog: dialog, screenRows: dialog.shownCommandRows)
    }

    /// Whether the command of a status message ends with the cut mark.
    public static func isCut(_ command: String) -> Bool { command.hasSuffix("…") }

    private init?(
        command: String, dialog: AntigravityPermissionDialog?, screenRows: [String]? = nil
    ) {
        guard let dialog, dialog.shows(command: command),
            let allow = dialog.row(.allowOnce), let deny = dialog.row(.denyOnce)
        else { return nil }
        self.command = command
        self.screenRows = screenRows
        reason = dialog.reason
        self.allow = allow
        self.deny = deny
        conversation = dialog.row(.conversation)
    }

    /// The match with the hook event, or `nil` unless all of these hold:
    ///
    /// - the status is a permission question with an exact message;
    /// - the hook event is an Antigravity `PreToolUse` of `run_command` with
    ///   a whole command (`isComplete`);
    /// - the message is one of `statusMessages` for that command: the brief
    ///   "Approve Bash", or "Approve Bash: <that command>";
    /// - the screen shows the command dialog for that command, with one
    ///   allow-once and one deny-once row. With the brief message, the hook
    ///   and this fresh screen read are what name the command.
    public static func match(
        status: AntigravityTerminalStatus, event: AgentHookEvent,
        dialog: AntigravityPermissionDialog?
    ) -> AntigravityPermissionMatch? {
        guard status.isPermission, status.messageIsExact, let message = status.message,
            event.provider == .agy,
            event.hookEventName == AgentHookAntigravityInput.answerEventName,
            let toolName = event.toolName, let summary = event.requestSummary,
            summary.classification == .command, summary.isComplete,
            let command = summary.command,
            statusMessages(toolName: toolName, command: command).contains(message)
        else { return nil }
        return AntigravityPermissionMatch(command: command, dialog: dialog)
    }
}
