import Foundation
import RafuCore
import Testing

/// `lines` with the row that equals `old` replaced by `new` (exactly once).
private func replacing(_ lines: [String], _ old: String, with new: String) throws -> [String] {
    let index = try #require(lines.firstIndex(of: old))
    var copy = lines
    copy[index] = new
    return copy
}

/// `lines` with `rows` inserted before the row that equals `anchor`.
private func inserting(_ rows: [String], before anchor: String, in lines: [String]) throws
    -> [String]
{
    let index = try #require(lines.firstIndex(of: anchor))
    var copy = lines
    copy.insert(contentsOf: rows, at: index)
    return copy
}

@Suite("Grok Build permission dialog")
struct GrokPermissionDialogTests {
    private typealias Captures = GrokScreenCaptures

    @Test("The command dialog of d-perm1: allow once is 3, deny is 4")
    func commandDialog() throws {
        let dialog = try #require(GrokPermissionDialog.read(Captures.dPerm1))
        #expect(dialog.title == "Set capture-dir permissions to 700")
        #expect(dialog.commandRows == ["chmod 700 capture-dir"])
        #expect(dialog.shownCommand == "chmod 700 capture-dir")
        #expect(dialog.row(.allowOnce)?.digit == 3)
        #expect(dialog.row(.allowOnce)?.text == "Yes, proceed")
        #expect(dialog.row(.allowOnce)?.isSelected == true)
        #expect(dialog.row(.deny)?.digit == 4)
        #expect(dialog.row(.remember)?.digit == 1)
        #expect(dialog.row(.never)?.digit == 5)
        #expect(dialog.row(.alwaysApprove)?.digit == nil)
        #expect(dialog.rows.count == 5)
    }

    @Test("The write dialog of d-perm2: allow once is 3, the session row is 2")
    func writeDialog() throws {
        let dialog = try #require(GrokPermissionDialog.read(Captures.dPerm2))
        #expect(
            dialog.title
                == "Allow Edit to /private/tmp/claude-501/s/354736071762/scratchpad/grokadv/proj/note.txt?"
        )
        #expect(dialog.commandRows.isEmpty)
        #expect(dialog.shownCommand == nil)
        #expect(dialog.row(.allowOnce)?.text == "Yes")
        #expect(dialog.row(.allowOnce)?.digit == 3)
        #expect(dialog.row(.sessionEdits)?.digit == 2)
        #expect(dialog.row(.sessionEdits)?.isSelected == true)
        #expect(dialog.row(.deny)?.digit == 4)
    }

    @Test("The tool server dialog of e-perm-mcp reads; its command row is the tool title")
    func toolDialog() throws {
        let dialog = try #require(GrokPermissionDialog.read(Captures.ePermMcp))
        #expect(dialog.title == "Allow (Probe) Receive Messages?")
        #expect(dialog.shownCommand == "(Probe) Receive Messages")
        #expect(dialog.row(.allowOnce)?.digit == 3)
        #expect(dialog.row(.deny)?.digit == 4)
    }

    @Test("A long command over three rows joins: a · is a space, a cut word joins with nothing")
    func longCommand() throws {
        let dialog = try #require(GrokPermissionDialog.read(Captures.ePermLong))
        #expect(dialog.commandRows.count == 4)
        #expect(
            dialog.shownCommand
                == "chmod 755 capture-dir && echo a-long-marker-to-make-this-command-wrap-over-more-than-one-row-of-the-dialog-box-at-eighty-columns"
        )
        #expect(dialog.row(.allowOnce)?.digit == 2)
        #expect(dialog.row(.deny)?.digit == 3)
    }

    @Test("Allow once is not digit 1 in any of the four captures, and its digit changes")
    func allowOnceIsNotDigitOne() throws {
        let captures = [Captures.dPerm1, Captures.dPerm2, Captures.ePermMcp, Captures.ePermLong]
        let digits = try captures.map {
            try #require(GrokPermissionDialog.read($0)?.row(.allowOnce)?.digit)
        }
        #expect(digits == [3, 3, 3, 2])
        #expect(!digits.contains(1))
        #expect(GrokPermissionDialog.read(Captures.dPerm1)?.rows.first?.digit == 1)
        #expect(GrokPermissionDialog.read(Captures.dPerm1)?.rows.first?.optionClass == .remember)
    }

    @Test("Screens with no dialog give nil")
    func noDialog() {
        for screen in [
            Captures.aWelcome, Captures.cFinal, Captures.eEnd, Captures.cQuestion,
            Captures.cQAfter1, Captures.aSlash,
        ] {
            #expect(GrokPermissionDialog.read(screen) == nil)
        }
    }

    @Test("Two selected rows give nil")
    func twoSelected() throws {
        let screen = try replacing(
            Captures.dPerm1, "  ┃  4 (○) No, reject (type to add feedback)",
            with: "  ┃  4 (●) No, reject (type to add feedback)")
        #expect(GrokPermissionDialog.read(screen) == nil)
    }

    @Test("A digit that falls gives nil")
    func fallingDigit() throws {
        let screen = try replacing(
            Captures.dPerm1, "  ┃  4 (○) No, reject (type to add feedback)",
            with: "  ┃  2 (○) No, reject (type to add feedback)")
        #expect(GrokPermissionDialog.read(screen) == nil)
    }

    @Test("A digit on the last row gives nil")
    func lastRowWithDigit() throws {
        let screen = try replacing(
            Captures.dPerm1,
            "  ┃    (○) Yes, and don't ask again for anything (always-approve mode)",
            with: "  ┃  6 (○) Yes, and don't ask again for anything (always-approve mode)")
        #expect(GrokPermissionDialog.read(screen) == nil)
    }

    @Test("An unknown option text gives nil for the whole dialog")
    func unknownOption() throws {
        let screen = try replacing(
            Captures.dPerm1, "  ┃  5 (○) Never allow: chmod 700",
            with: "  ┃  5 (○) Allow for this project")
        #expect(GrokPermissionDialog.read(screen) == nil)
        let changedAllow = try replacing(
            Captures.dPerm1, "  ┃  3 (●) Yes, proceed", with: "  ┃  3 (●) Yes, proceed now")
        #expect(GrokPermissionDialog.read(changedAllow) == nil)
    }

    @Test("A second ┃ block under the dialog gives nil")
    func secondBlockBelow() throws {
        let hint = try #require(Captures.dPerm1.first { $0.hasPrefix("  1/5:select") })
        let screen = try inserting(
            ["  ┃", "  ┃  ›  Something else", "  ┃", ""], before: hint, in: Captures.dPerm1)
        #expect(GrokPermissionDialog.read(screen) == nil)
    }

    @Test("No hint row, or a hint row whose digits do not match, gives nil")
    func hintRow() throws {
        let hint = try #require(Captures.dPerm1.first { $0.hasPrefix("  1/5:select") })
        let missing = try replacing(Captures.dPerm1, hint, with: "")
        #expect(GrokPermissionDialog.read(missing) == nil)
        let wrongFirst = try replacing(
            Captures.dPerm1, hint, with: hint.replacingOccurrences(of: "1/5", with: "3/5"))
        #expect(GrokPermissionDialog.read(wrongFirst) == nil)
        let wrongLast = try replacing(
            Captures.dPerm1, hint, with: hint.replacingOccurrences(of: "1/5", with: "1/4"))
        #expect(GrokPermissionDialog.read(wrongLast) == nil)
        // Text after the dialog other than the hint row.
        let extra = try inserting(["  some output"], before: hint, in: Captures.dPerm1)
        #expect(GrokPermissionDialog.read(extra) == nil)
    }

    @Test("Option rows inside the command are command text, not options")
    func optionRowsInsideCommand() throws {
        let screen = try inserting(
            ["  ┃  ┆ 3 (●) Yes, proceed"], before: "  ┃  e edit pattern", in: Captures.dPerm1)
        let dialog = try #require(GrokPermissionDialog.read(screen))
        #expect(dialog.commandRows == ["chmod 700 capture-dir", "3 (●) Yes, proceed"])
        #expect(dialog.row(.allowOnce)?.digit == 3)
        #expect(dialog.rows.count == 5)
        // A command row that starts with `│` again (not `┆`) is not a command
        // row and breaks the form.
        let wrongMark = try inserting(
            ["  ┃  │ 3 (●) Yes, proceed"], before: "  ┃  e edit pattern", in: Captures.dPerm1)
        #expect(GrokPermissionDialog.read(wrongMark) == nil)
    }

    @Test("The 80 and 100 column captures both read, NUL cells and trailing spaces too")
    func widths() throws {
        // dPerm1 is 100 columns, ePermMcp is 80 columns.
        #expect(Captures.dPerm1.map(\.count).max() ?? 0 > 90)
        #expect(Captures.ePermMcp.map(\.count).max() ?? 0 <= 80)
        let padded = Captures.dPerm1.map { $0 + "   \u{0}" }
        #expect(GrokPermissionDialog.read(padded) == GrokPermissionDialog.read(Captures.dPerm1))
    }

    @Test("No allow-once row, or no deny row, gives nil")
    func needsAllowAndDeny() throws {
        // The digits still rise and the hint still fits (1/5).
        let noDeny = Captures.dPerm1.filter { !$0.contains("No, reject") }
        #expect(GrokPermissionDialog.read(noDeny) == nil)
        let noAllow = Captures.dPerm1.filter { !$0.contains("Yes, proceed") }
        #expect(GrokPermissionDialog.read(noAllow) == nil)
    }
}

@Suite("Grok Build question card")
struct GrokQuestionCardTests {
    private typealias Captures = GrokScreenCaptures

    @Test("The captured card reads: Red is 1, Blue is 2")
    func capturedCard() throws {
        let card = try #require(GrokQuestionCard.read(Captures.cQuestion))
        #expect(card.title == "Pick a colour")
        #expect(card.choices.map(\.label) == ["Red", "Blue"])
        #expect(card.digit(for: "Red") == 1)
        #expect(card.digit(for: "Blue") == 2)
        #expect(card.digit(for: "Green") == nil)
    }

    @Test("Other screens give no card; a permission dialog is not a card")
    func noCard() {
        for screen in [
            Captures.dPerm1, Captures.dPerm2, Captures.ePermMcp, Captures.cQAfter1,
            Captures.cFinal, Captures.aWelcome,
        ] {
            #expect(GrokQuestionCard.read(screen) == nil)
        }
    }

    @Test("A changed card gives nil")
    func changedCard() throws {
        // A gap in the numbers.
        let gap = try replacing(Captures.cQuestion, "  ┃  2 (○) Blue", with: "  ┃  3 (○) Blue")
        #expect(GrokQuestionCard.read(gap) == nil)
        // A selected or a multi-select row.
        let marked = try replacing(Captures.cQuestion, "  ┃  2 (○) Blue", with: "  ┃  2 (●) Blue")
        #expect(GrokQuestionCard.read(marked) == nil)
        let box = try replacing(Captures.cQuestion, "  ┃  2 (○) Blue", with: "  ┃  2 [ ] Blue")
        #expect(GrokQuestionCard.read(box) == nil)
        // No free text row.
        let noFree = Captures.cQuestion.filter { !$0.contains("Type your answer here") }
        #expect(GrokQuestionCard.read(noFree) == nil)
        // Another hint row.
        let hint = try #require(Captures.cQuestion.first { $0.hasPrefix("  Tab:next answer") })
        let otherHint = try replacing(Captures.cQuestion, hint, with: "  Tab:next question")
        #expect(GrokQuestionCard.read(otherHint) == nil)
        // Two labels that are the same.
        let twice = try replacing(Captures.cQuestion, "  ┃  2 (○) Blue", with: "  ┃  2 (○) Red")
        #expect(GrokQuestionCard.read(twice) == nil)
    }

    @Test("A third choice reads as digit 3")
    func threeChoices() throws {
        let screen = try inserting(
            ["  ┃  3 (○) Green"], before: "  ┃  z (○) Type your answer here",
            in: Captures.cQuestion)
        let card = try #require(GrokQuestionCard.read(screen))
        #expect(card.choices.map(\.digit) == [1, 2, 3])
        #expect(card.digit(for: "Green") == 3)
    }
}
