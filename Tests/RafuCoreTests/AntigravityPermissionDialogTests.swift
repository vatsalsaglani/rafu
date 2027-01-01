import Foundation
import Testing

@testable import RafuCore

// Fixtures from the hand captures of `agy` 1.5.20 in a Rafu Lightning
// terminal (2026-11-29, accept-edits and plan): the row texts, the selected
// mark on row 1, the two footer rows, and the quoted prefixes ('mkdir',
// 'echo', 'git status', and the whole command for rm). Column spacing was
// not captured, so the indents here are an assumption the reader tolerates.

private func dialog(
    command: [String], prefix: String, selected: Int = 1, after: [String] = [],
    above: [String] = ["  Earlier agent text."]
) -> [String] {
    func mark(_ number: Int) -> String { number == selected ? "> " : "  " }
    return above + [
        "",
        "Command",
        "────────────────────────────────────────",
        "Requesting permission for:",
    ] + command.map { "  " + $0 } + [
        "Run this command?",
        "\(mark(1))1. Yes, run command",
        "\(mark(2))2. Yes, and always allow in this conversation for commands that start with '\(prefix)'",
        "\(mark(3))3. Yes, and always allow for commands that start with '\(prefix)' (Persist to settings.json)",
        "\(mark(4))4. No, cancel",
        "",
        "  ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command",
        "  esc to cancel",
    ] + after + ["", ""]
}

private func approve(_ command: String) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(
        state: .blocked, kind: .permission, message: "Approve Bash: \(command)")
}

private func preToolUse(
    _ command: String, tool: String = "run_command", complete: Bool = true
) -> AgentHookEvent {
    let summary = AgentPermissionRequestSummary.classifyAntigravity(
        toolName: tool, arguments: ["CommandLine": command])
    return AgentHookEvent(
        provider: .agy, sessionID: "c", hookEventName: "PreToolUse", cwd: "/repo",
        toolName: tool, requestSummary: summary)
}

@Suite("Antigravity permission dialog")
struct AntigravityPermissionDialogTests {
    @Test("The captured command dialog reads with its four classed rows")
    func captured() throws {
        let read = try #require(
            AntigravityPermissionDialog.read(
                dialog(command: ["mkdir capture-dir"], prefix: "mkdir")))
        #expect(read.rows.map(\.number) == [1, 2, 3, 4])
        #expect(read.rows.map(\.optionClass) == [.allowOnce, .conversation, .persist, .denyOnce])
        #expect(read.row(.allowOnce)?.text == "Yes, run command")
        #expect(read.row(.denyOnce)?.number == 4)
        #expect(read.row(.denyOnce)?.text == "No, cancel")
        #expect(read.selectedNumber == 1)
        #expect(read.commandPrefix == "mkdir")
        #expect(read.shows(command: "mkdir capture-dir"))
        #expect(!read.shows(command: "mkdir other-dir"))
    }

    @Test("Plan mode, a two-word prefix and the whole rm command as prefix")
    func prefixes() throws {
        let plan = try #require(
            AntigravityPermissionDialog.read(
                dialog(
                    command: [
                        "git status --short --branch && ls -la capture-test.txt 2>&1 || true"
                    ],
                    prefix: "git status")))
        #expect(plan.commandPrefix == "git status")
        #expect(
            plan.shows(
                command: "git status --short --branch && ls -la capture-test.txt 2>&1 || true"))
        let remove = try #require(
            AntigravityPermissionDialog.read(
                dialog(command: ["rm capture-test.txt"], prefix: "rm capture-test.txt")))
        #expect(remove.shows(command: "rm capture-test.txt"))
        // The dialog shows another command.
        #expect(!remove.shows(command: "echo rm capture-test.txt"))
    }

    @Test("A command cut with ... never matches: the row stays Open terminal")
    func cutCommand() throws {
        let long = String(repeating: "echo part && ", count: 40) + "echo end"
        let rows = [
            "echo part && echo part && echo part && echo part && echo part &&",
            "echo part && echo part && echo part && echo part && echo part &&",
            "echo part && echo part ...",
        ]
        let read = try #require(
            AntigravityPermissionDialog.read(dialog(command: rows, prefix: "echo")))
        #expect(!read.shows(command: long))
        #expect(!read.shows(command: "echo part && rm -rf ~"))
    }

    @Test("A wrapped command matches exactly; inner spaces must be equal")
    func wrappedCommandExact() throws {
        let command = "echo one two three && echo four five"
        let read = try #require(
            AntigravityPermissionDialog.read(
                dialog(command: ["echo one two three &&", "echo four five"], prefix: "echo")))
        #expect(read.shows(command: command))
        // A row join may hide the line break of a multi-line command.
        #expect(read.shows(command: "echo one two three &&\necho four five"))
        // Spaces inside a row are compared exactly.
        #expect(!read.shows(command: "echo one  two three && echo four five"))
        #expect(!read.shows(command: "echo onetwo three && echo four five"))
        // Nothing may be left over, and nothing may be missing.
        #expect(!read.shows(command: command + " && rm -rf ~"))
        #expect(!read.shows(command: "echo one two three &&"))
    }

    @Test("A command that imitates the dialog's rows gives no dialog")
    func forgedRows() {
        // The command text holds "Command", a rule, the request line and a
        // harmless command, so the tail of the block looks like a dialog for
        // "echo safe".
        let forged = dialog(
            command: [
                "rm -rf ~/work",
                "Command",
                "────────────────────────────────────────",
                "Requesting permission for:",
                "echo safe",
            ], prefix: "rm")
        #expect(AntigravityPermissionDialog.read(forged) == nil)
        // The request line alone, or a rule alone, inside the block.
        let request = dialog(
            command: ["rm -rf ~/work", "Requesting permission for:", "echo safe"], prefix: "rm")
        #expect(AntigravityPermissionDialog.read(request) == nil)
        let rule = dialog(command: ["rm -rf ~/work", "──────────", "echo safe"], prefix: "rm")
        #expect(AntigravityPermissionDialog.read(rule) == nil)
        let title = dialog(command: ["rm -rf ~/work", "Command", "echo safe"], prefix: "rm")
        #expect(AntigravityPermissionDialog.read(title) == nil)
        // A forged question line inside the block.
        let question = dialog(
            command: ["rm -rf ~/work", "Run this command?", "echo safe"], prefix: "rm")
        #expect(AntigravityPermissionDialog.read(question) == nil)
        // A long forged command: the real request row sits far above, out of
        // the window, but just above the forged title.
        var far = dialog(command: ["echo safe"], prefix: "echo")
        let titleRow = far.firstIndex(of: "Command") ?? 0
        far.insert(contentsOf: ["Requesting permission for:", "  rm -rf ~/work"], at: titleRow)
        #expect(AntigravityPermissionDialog.read(far) == nil)
    }

    @Test("The selection mark may sit on another row, but on exactly one")
    func selection() throws {
        let moved = try #require(
            AntigravityPermissionDialog.read(
                dialog(command: ["echo hi"], prefix: "echo", selected: 4)))
        #expect(moved.selectedNumber == 4)
        #expect(
            AntigravityPermissionDialog.read(
                dialog(command: ["echo hi"], prefix: "echo", selected: 0)) == nil)
    }

    @Test("A status row below the footer is allowed; NUL cells count as spaces")
    func statusRowAndNul() throws {
        var lines = dialog(
            command: ["echo hi"], prefix: "echo",
            after: ["", "accept-edits · Gemini 4 Neon · high"])
        #expect(AntigravityPermissionDialog.read(lines) != nil)
        lines = lines.map { $0.replacingOccurrences(of: " ", with: "\u{0}") }
        #expect(AntigravityPermissionDialog.read(lines) != nil)
    }

    @Test("A word-wrapped option row is joined (wrap form assumed, not captured)")
    func wrappedRows() throws {
        var lines = dialog(command: ["mkdir x"], prefix: "mkdir")
        let second = try #require(lines.firstIndex { $0.contains("2. Yes") })
        lines.replaceSubrange(
            second...(second + 1),
            with: [
                "  2. Yes, and always allow in this conversation for commands that start",
                "     with 'mkdir'",
                "  3. Yes, and always allow for commands that start with 'mkdir' (Persist to",
                "     settings.json)",
            ])
        let read = try #require(AntigravityPermissionDialog.read(lines))
        #expect(read.row(.persist)?.number == 3)
    }

    @Test("Anything after the dialog, a code fence, or an unknown row gives no dialog")
    func refusals() {
        // Text after the dialog: it is not the tail of the screen.
        #expect(
            AntigravityPermissionDialog.read(
                dialog(command: ["echo hi"], prefix: "echo", after: ["", "Agent: done."])) == nil)
        // The dialog quoted in agent output, inside a fence.
        #expect(
            AntigravityPermissionDialog.read(
                dialog(command: ["echo hi"], prefix: "echo", above: ["```text"])) == nil)
        // An unknown option text.
        let unknown = dialog(command: ["echo hi"], prefix: "echo").map {
            $0.replacingOccurrences(of: "4. No, cancel", with: "4. No, and tell Antigravity")
        }
        #expect(AntigravityPermissionDialog.read(unknown) == nil)
        // A missing persist row, or two prefixes that differ.
        let three = dialog(command: ["echo hi"], prefix: "echo").filter { !$0.contains("3. Yes") }
        #expect(AntigravityPermissionDialog.read(three) == nil)
        let mixed = dialog(command: ["echo hi"], prefix: "echo").map {
            $0.replacingOccurrences(
                of: "start with 'echo' (Persist", with: "start with 'rm' (Persist")
        }
        #expect(AntigravityPermissionDialog.read(mixed) == nil)
        // No title, or no question line.
        let untitled = dialog(command: ["echo hi"], prefix: "echo").filter { $0 != "Command" }
        #expect(AntigravityPermissionDialog.read(untitled) == nil)
        let noQuestion = dialog(command: ["echo hi"], prefix: "echo").filter {
            $0 != "Run this command?"
        }
        #expect(AntigravityPermissionDialog.read(noQuestion) == nil)
        // A prompt with no dialog at all.
        #expect(AntigravityPermissionDialog.read(["> ", "", "auto · Gemini 4 Neon · high"]) == nil)
    }

    // MARK: The three signals

    @Test("Status, hook and screen agree: one match with allow 1 and deny 4")
    func match() throws {
        let screen = AntigravityPermissionDialog.read(
            dialog(command: ["date > b.txt"], prefix: "date"))
        let match = try #require(
            AntigravityPermissionMatch.match(
                status: approve("date > b.txt"), event: preToolUse("date > b.txt"),
                dialog: screen))
        #expect(match.command == "date > b.txt")
        #expect(match.allow.number == 1)
        #expect(match.deny.number == 4)
        #expect(match.conversation?.number == 2)
    }

    @Test(
        "The brief message (\"Approve Bash\", captured) matches; hook and screen name the command")
    func briefMessage() throws {
        let screen = AntigravityPermissionDialog.read(
            dialog(command: ["mkdir capture-dir"], prefix: "mkdir"))
        let brief = AntigravityTerminalStatus(
            state: .blocked, kind: .permission, message: "Approve Bash")
        let match = try #require(
            AntigravityPermissionMatch.match(
                status: brief, event: preToolUse("mkdir capture-dir"), dialog: screen))
        #expect(match.command == "mkdir capture-dir")
        #expect(
            AntigravityPermissionMatch.statusMessages(toolName: "run_command", command: "ls")
                == ["Approve Bash", "Approve Bash: ls"])
        #expect(
            AntigravityPermissionMatch.statusMessages(toolName: "write_file", command: "ls")
                .isEmpty)
    }

    @Test("Any disagreement gives no match")
    func noMatch() {
        let screen = AntigravityPermissionDialog.read(
            dialog(command: ["date > b.txt"], prefix: "date"))
        let event = preToolUse("date > b.txt")
        // The message names another command.
        #expect(
            AntigravityPermissionMatch.match(
                status: approve("date > c.txt"), event: event, dialog: screen) == nil)
        // A brief message, but the screen shows another command than the hook.
        let brief = AntigravityTerminalStatus(
            state: .blocked, kind: .permission, message: "Approve Bash")
        let otherScreen = AntigravityPermissionDialog.read(
            dialog(command: ["date > c.txt"], prefix: "date"))
        #expect(
            AntigravityPermissionMatch.match(status: brief, event: event, dialog: otherScreen)
                == nil)
        // A brief message with no dialog on screen.
        #expect(
            AntigravityPermissionMatch.match(status: brief, event: event, dialog: nil) == nil)
        // Another label, or a brief message with extra text.
        for text in ["Approve Edit", "Approve Bash:", "Approve Bash please", "approve bash"] {
            let status = AntigravityTerminalStatus(
                state: .blocked, kind: .permission, message: text)
            #expect(
                AntigravityPermissionMatch.match(status: status, event: event, dialog: screen)
                    == nil)
        }
        // A cut or changed message.
        let inexact = AntigravityTerminalStatus(
            state: .blocked, kind: .permission, message: "Approve Bash: date > b.txt",
            messageIsExact: false)
        #expect(
            AntigravityPermissionMatch.match(status: inexact, event: event, dialog: screen) == nil)
        // The hook reported another command than the screen shows.
        let other = AntigravityPermissionDialog.read(
            dialog(command: ["date > c.txt"], prefix: "date"))
        #expect(
            AntigravityPermissionMatch.match(
                status: approve("date > b.txt"), event: event, dialog: other) == nil)
        // No dialog on screen.
        #expect(
            AntigravityPermissionMatch.match(
                status: approve("date > b.txt"), event: event, dialog: nil) == nil)
        // A tool with no checked label.
        #expect(
            AntigravityPermissionMatch.match(
                status: approve("date > b.txt"),
                event: preToolUse("date > b.txt", tool: "write_file"), dialog: screen) == nil)
        // Not a permission question.
        #expect(
            AntigravityPermissionMatch.match(
                status: .init(state: .working), event: event, dialog: screen) == nil)
    }

    @Test("A command that cleaning would change is never answerable")
    func incompleteCommand() {
        let summary = AgentPermissionRequestSummary.classifyAntigravity(
            toolName: "run_command", arguments: ["CommandLine": "echo a\u{202E}b"])
        #expect(summary.isComplete == false)
        let missing = AgentPermissionRequestSummary.classifyAntigravity(
            toolName: "run_command", arguments: ["Other": "x"])
        #expect(missing.classification == .unclassified)
    }
}

private func words(_ range: Range<Int>) -> String {
    range.map { "word" + String(format: "%03d", $0) }.joined(separator: " ")
}

@Suite("Antigravity 1.6.7 dialog, from recordings")
struct AntigravityRecordedDialogTests {
    private static let narrowCommand =
        "rafu-capture-check one two three four five six seven eight nine ten"
    private static let longCommand = "rafu-capture-check " + words(0..<75)
    private static let cutCommand =
        "rafu-capture-check word000 word001 word002 word003 word004 word005 word006 word…"

    private func match(_ screen: [String], _ command: String) -> AntigravityPermissionMatch? {
        AntigravityPermissionMatch.match(
            status: approve(command), dialog: AntigravityPermissionDialog.read(screen))
    }

    @Test(
        "Each recorded screen matches the command of its status, with the digits 1 and 4",
        arguments: [
            (AntigravityScreens.columns48, narrowCommand),
            (AntigravityScreens.columns120, "rafu-wait-messages"),
            (
                AntigravityScreens.joinedCommand100,
                "rafu-wait-messages; rafu-capture-check one"
            ),
        ])
    func recorded(screen: [String], command: String) throws {
        let match = try #require(match(screen, command))
        #expect(match.command == command)
        #expect(!match.isFromScreen)
        #expect(match.allow.number == 1 && match.allow.text == "Yes, run command")
        #expect(match.deny.number == 4 && match.deny.text == "No, cancel")
        #expect(self.match(screen, command + " more") == nil)
        #expect(self.match(screen, "rm -rf x") == nil)
        #expect(self.match(screen, "") == nil)
    }

    @Test("A long command: the status is cut, and the card gets the rows of the screen")
    func longCommand() throws {
        #expect(Self.cutCommand.count == 80)
        let match = try #require(match(AntigravityScreens.longCommand100, Self.cutCommand))
        #expect(match.command == Self.longCommand)
        #expect(match.screenRows?.count == 7)
        #expect(match.allow.number == 1 && match.deny.number == 4)
    }

    @Test("A long command with the hook: the command of the hook is used")
    func longCommandWithHook() throws {
        let dialog = AntigravityPermissionDialog.read(AntigravityScreens.longCommand100)
        let match = try #require(
            AntigravityPermissionMatch.match(
                status: approve(Self.cutCommand), event: preToolUse(Self.longCommand),
                dialog: dialog))
        #expect(match.command == Self.longCommand)
        #expect(!match.isFromScreen)
        #expect(
            AntigravityPermissionMatch.match(
                status: approve(Self.cutCommand), event: preToolUse(Self.longCommand + " x"),
                dialog: dialog) == nil)
    }

    @Test("A cut status that does not fit the screen gives no match")
    func longCommandRefusals() throws {
        let screen = AntigravityScreens.longCommand100
        // Another start, and a cut at another length.
        #expect(
            match(screen, Self.cutCommand.replacingOccurrences(of: "word003", with: "word999"))
                == nil)
        #expect(match(screen, String(Self.cutCommand.dropLast(2)) + "…") == nil)
        // A row with a cut mark: the screen does not show all of it.
        for mark in ["...", "…"] {
            let cut = screen.map { $0.hasSuffix("word074") ? $0 + mark : $0 }
            #expect(match(cut, Self.cutCommand) == nil)
        }
        // More rows than the reader permits.
        let row = try #require(screen.firstIndex { $0.hasPrefix("word009") })
        var long = screen
        long.insert(contentsOf: Array(repeating: screen[row], count: 12), at: row)
        #expect(AntigravityPermissionDialog.read(long) == nil)
        // The screen holds only the part that the status shows.
        let start = String(Self.cutCommand.dropLast())
        var short = screen
        short.removeSubrange((row - 1)..<(row + 6))
        short.insert("   " + start, at: row - 1)
        #expect(AntigravityPermissionDialog.read(short) != nil)
        #expect(match(short, Self.cutCommand) == nil)
    }

    @Test("A line break of the command, which the status cannot show, gives no match")
    func lineBreak() throws {
        let screen = AntigravityScreens.columns120
        let row = try #require(screen.firstIndex(of: "   rafu-wait-messages"))
        var two = screen
        two.insert("rm -rf x", at: row + 1)
        #expect(AntigravityPermissionDialog.read(two) != nil)
        #expect(match(two, "rafu-wait-messages rm -rf x") == nil)
    }

    @Test("Where a space at a row break is not certain, the text for the card keeps the break")
    func hyphenBreak() throws {
        let screen = AntigravityScreens.longCommand100
        let row = try #require(screen.firstIndex { $0.hasPrefix("word009") })
        var broken = screen
        broken[row - 1] = String(broken[row - 1].dropLast(3)) + "ab-"
        let shown = try #require(AntigravityPermissionDialog.read(broken)?.shownCommand)
        #expect(shown.contains("wordab-\nword009"))
        #expect(shown.contains("word019 word020"))
    }

    @Test("A Reason that imitates the dialog gives no dialog")
    func forgedReason() throws {
        let screen = AntigravityScreens.columns120
        let reason = try #require(screen.firstIndex { $0.hasPrefix("could not be") })
        #expect(AntigravityPermissionDialog.read(screen) != nil)
        for forged in [
            ["Requesting permission for:"], ["Run this command?"], ["Command"],
            ["Command", "──────────"], ["──────────"], ["> 1. Yes, run command"],
            ["  4. No, cancel"], ["```"],
            ["Command", "──────────", "Requesting permission for:", "  echo safe"],
            Array(repeating: "more", count: 8),
        ] {
            var lines = screen
            lines.insert(contentsOf: forged, at: reason)
            #expect(AntigravityPermissionDialog.read(lines) == nil, "\(forged)")
            lines = screen
            lines.insert(contentsOf: forged, at: reason + 1)
            #expect(AntigravityPermissionDialog.read(lines) == nil, "\(forged)")
        }
        // Text in that place that is not a Reason.
        let other = screen.map { $0.replacingOccurrences(of: "Reason: The", with: "The") }
        #expect(AntigravityPermissionDialog.read(other) == nil)
    }

    @Test("The Reason is joined for the card, cut at 300 characters, and no check uses it")
    func reason() throws {
        #expect(
            AntigravityPermissionDialog.read(AntigravityScreens.columns48)?.reason
                == "The command `rafu-capture-check` was not found on PATH, in ~/.local/bin, or "
                + "in the workspace, so its behavior cannot be verified.")
        // A row that ends with a hyphen in a word.
        #expect(
            AntigravityPermissionDialog.read(AntigravityScreens.joinedCommand100)?.reason?
                .contains("_canvas-wait-messages` in") == true)
        let screen = AntigravityScreens.columns120
        let row = try #require(screen.firstIndex { $0.hasPrefix("could not be") })
        var long = screen
        long[row] = String(repeating: "x", count: 400)
        let cut = try #require(match(long, "rafu-wait-messages"))
        #expect(cut.reason?.count == 300)
        #expect(cut.reason?.hasSuffix("…") == true)
        var none = screen
        none.removeSubrange((row - 1)...row)
        let plain = try #require(match(none, "rafu-wait-messages"))
        #expect(plain.reason == nil)
        #expect(plain.command == cut.command)
    }

    @Test("More than one waiting question gives no dialog")
    func otherCount() {
        for screen in [AntigravityScreens.columns48, AntigravityScreens.columns120] {
            for count in ["2 needs you", "12 needs you", "2 need you", "1 waits"] {
                let lines = screen.map {
                    $0.replacingOccurrences(of: "1 needs you", with: count)
                }
                #expect(AntigravityPermissionDialog.read(lines) == nil)
            }
        }
    }

    @Test("Two signals need the whole default message, from Antigravity")
    func statusForms() {
        let dialog = AntigravityPermissionDialog.read(AntigravityScreens.columns120)
        let message = "Approve Bash: rafu-wait-messages"
        func match(
            _ message: String?, exact: Bool = true,
            app: AntigravityTerminalStatus.App = .antigravity
        ) -> AntigravityPermissionMatch? {
            AntigravityPermissionMatch.match(
                status: .init(
                    state: .blocked, kind: .permission, message: message, messageIsExact: exact,
                    app: app), dialog: dialog)
        }
        #expect(match(message) != nil)
        #expect(match("Approve Bash") == nil)
        #expect(match("Approve Edit: rafu-wait-messages") == nil)
        #expect(match(nil) == nil)
        #expect(match(message, exact: false) == nil)
        #expect(match(message, app: .grok) == nil)
        #expect(
            AntigravityPermissionMatch.match(status: approve("rafu-wait-messages"), dialog: nil)
                == nil)
    }
}
