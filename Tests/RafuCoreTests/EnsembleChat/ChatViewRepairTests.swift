import Foundation
import Testing

@testable import RafuCore

/// Each repair as a pair: what an agent wrote, and the block that means the same.
@Suite("The faults in a rafu block that the reader repairs")
struct ChatViewRepairTests {
    struct Pair: Sendable, CustomTestStringConvertible {
        let name: String
        let written: [String]
        let meant: [String]
        let repairs: [ChatViewRepair]
        var testDescription: String { name }

        init(
            _ name: String, _ written: [String], _ meant: [String], _ repairs: [ChatViewRepair]
        ) {
            self.name = name
            self.written = written
            self.meant = meant
            self.repairs = repairs
        }
    }

    static let pairs: [Pair] = [
        // Four forms that agents really wrote.
        .init(
            "counts in the title",
            ["tests: 136 passed | 0 failed | 0 skipped | panel tests", "! B.hold | slow |"],
            ["tests: panel tests", "136 passed | 0 failed | 0 skipped", "! B.hold | slow"],
            [.endBar, .countsInTitle]),
        .init(
            "a bar at the end", ["steps", "+ a |", "> b | 2 min |"],
            ["steps", "+ a", "> b | 2 min"], [.endBar]),

        .init(
            "empty lines", ["", "facts", "", "a | 1", "  ", "b | 2", ""],
            ["facts", "a | 1", "b | 2"], [.emptyLine]),
        .init(
            "space before a row", ["facts", "  a | 1", "\tb | 2"], ["facts", "a | 1", "b | 2"],
            [.space]),
        .init("a tab in a row", ["facts", "a\t|\t1"], ["facts", "a | 1"], [.space]),
        .init("a list", ["facts", "- a | 1", "- b | 2"], ["facts", "a | 1", "b | 2"], [.bullet]),
        .init(
            "points", ["link", "* A | a.md", "• B | b.md"], ["link", "A | a.md", "B | b.md"],
            [.bullet]),
        .init(
            "a task list", ["steps", "- [x] a", "- [ ] b", "[x] c", "* [ ] d"],
            ["steps", "+ a", "- b", "+ c", "- d"], [.markForm]),
        .init(
            "signs", ["steps", "✓ a", "✅ b", "❌ c", "⚠️ d", "▶ e", "☐ f", "X g"],
            ["steps", "+ a", "+ b", "x c", "! d", "> e", "- f", "x g"], [.markForm]),
        .init(
            "a table", ["compare", "| O | A | B |", "|---|:-:|--:|", "| > x | 1 | 2 |", "|y|3|4|"],
            ["compare", "O | A | B", "> x | 1 | 2", "y | 3 | 4"],
            [.tableBars, .tightBars, .divider]),
        .init(
            "a mark before a table row", ["compare", "O | A", "> | x | 1 |"],
            ["compare", "O | A", "> x | 1"], [.tableBars, .endBar]),
        .init(
            "an empty first head", ["compare", " | A | B", "x | 1 | 2"],
            ["compare", " | A | B", "x | 1 | 2"], [.space]),
        .init(
            "no space at the bars", ["facts", "a|1", "b |2"], ["facts", "a | 1", "b | 2"],
            [.tightBars]),
        .init(
            "no space at one bar", ["compare", "O | A | B", "x |1 | 2"],
            ["compare", "O | A | B", "x | 1 | 2"], [.tightBars]),
        .init(
            "rows of a comparison that are too short or too long",
            ["compare", "O | A | B", "x | 1", "y | 1 | 2 | 3", "z | | 2"],
            ["compare", "O | A | B", "x | 1 | –", "y | 1 | 2 · 3", "z | – | 2"],
            [.emptyCell, .extraCells]),
        .init(
            "an empty value", ["facts", "a | ", "b | 2"], ["facts", "a | –", "b | 2"],
            [.endBar, .emptyCell]),
        .init(
            "one cell too many", ["facts", "a | 1 | note"], ["facts", "a | 1 · note"], [.extraCells]
        ),
        .init(
            "more notes", ["steps", "+ a | b | c"], ["steps", "+ a | b · c"], [.extraCells]),
        .init(
            "a colon", ["facts", "Tests: 14 passed", "b | 2"],
            ["facts", "Tests | 14 passed", "b | 2"],
            [.colonRow]),
        .init(
            "a chart with two units", ["chart: Time", "a | 107 s", "b | 2 min"],
            ["facts: Time", "a | 107 s", "b | 2 min"], [.drawnAsFacts]),
        .init(
            "a chart with a note", ["chart", "a | 107 s | slow", "b | 2 s"],
            ["facts", "a | 107 s · slow", "b | 2 s"], [.extraCells, .drawnAsFacts]),
        .init("a chart with one bar", ["chart", "a | 1"], ["facts", "a | 1"], [.drawnAsFacts]),
        .init(
            "the counts of each part", ["tests: Run", "Core | 412 passed", "App | 300 passed"],
            ["facts: Run", "Core | 412 passed", "App | 300 passed"], [.drawnAsFacts]),
        .init(
            "counts in words", ["tests", "13 tests failed, 1,204 passed in 41 s"],
            ["tests", "13 failed | 1,204 passed | 41 s"], [.countsForm]),
        .init(
            "counts with a colon", ["tests", "Passed: 5 | Failures: 0"],
            ["tests", "5 passed | 0 failed"], [.countsForm]),
        .init(
            "counts in rows", ["tests", "5 passed", "1 failed", "2 min", "x A"],
            ["tests", "5 passed | 1 failed | 2 min", "x A"], [.countsForm]),
        .init(
            "counts as labels", ["tests", "Passed | 5", "Failed | 1", "x A"],
            ["tests", "5 passed | 1 failed", "x A"], [.countsForm]),
        .init(
            "a word in the counts",
            ["tests: Unit", "5 passed | 0 failed | without the voice tests"],
            ["tests: Unit · without the voice tests", "5 passed | 0 failed"], [.countsForm]),
        .init(
            "counts with a mark", ["tests", "+ 5 passed | 0 failed"],
            ["tests", "5 passed | 0 failed"],
            [.droppedMark]),
        .init(
            "the lines after the note", ["files", "~ a.swift | new menu | +42 −7"],
            ["files", "~ a.swift | +42 -7 | new menu"], [.swappedCells]),
        .init(
            "lines with a comma", ["files", "~ a.swift | +1,042, -7"],
            ["files", "~ a.swift | +1042 -7"], []),
        .init(
            "a time with no bar", ["timeline", "+ 09:10 Build started", "09:14 | Done"],
            ["timeline", "+ 09:10 | Build started", "09:14 | Done"], [.missingCells]),
        .init(
            "a path before its title", ["link", "docs/plan.md | The plan"],
            ["link", "The plan | docs/plan.md"], [.swappedCells]),
        .init(
            "a link in Markdown", ["link", "[The plan](docs/plan.md) | new", "B | `b.md`"],
            ["link", "The plan | docs/plan.md | new", "B | b.md"], [.linkForm]),
        .init(
            "a link with no title", ["link", "docs/plan.md"], ["link", "plan.md | docs/plan.md"],
            [.missingCells]),
        .init(
            "a caption before its path", ["show", "The start page | /tmp/a.png"],
            ["show", "/tmp/a.png | The start page"], [.swappedCells]),
        .init(
            "a picture in Markdown", ["show", "![Start](/tmp/a.png)"],
            ["show", "/tmp/a.png | Start"],
            [.linkForm]),
        .init(
            "one picture of a pair", ["show", "~ /tmp/a.png", "+ /tmp/b.png"],
            ["show", "/tmp/a.png", "/tmp/b.png"], [.droppedMark, .droppedPair]),
        .init(
            "a choice with space and bars", ["choice: Q?", "", "  a|A|n", "> b | B | n | m"],
            ["choice: Q?", "a | A | n", "> b | B | n · m"],
            [.emptyLine, .space, .tightBars, .extraCells]),
    ]

    @Test("A repaired block is the block that the agent meant", arguments: pairs)
    func repair(_ pair: Pair) throws {
        let written = try ChatViewParser.parse(pair.written)
        let meant = try ChatViewParser.parse(pair.meant)
        #expect(written.content == meant.content)
        #expect(written.title == meant.title && written.look == meant.look)
        #expect(written.repairs == pair.repairs)
    }

    @Test("Several steps can be in work, and that is no fault")
    func stepsInWork() throws {
        let block = try ChatViewParser.parse(["steps: Lanes", "> a", "> b | 2 min", "- c"])
        #expect(block.repairs.isEmpty)
        #expect(block.plainText == "Lanes\n1. [now] a\n2. [now] b - 2 min\n3. [not yet] c")
    }

    @Test("A row with no mark says nothing about its state")
    func noMark() throws {
        let steps = try ChatViewParser.parse(["steps", "+ a", "b"])
        #expect(steps.repairs == [.missingMark] && steps.plainText == "1. [done] a\n2. b")
        let files = try ChatViewParser.parse(["files", "a.swift | +1 -0"])
        #expect(files.repairs == [.missingMark] && files.plainText == "a.swift +1")
        let tests = try ChatViewParser.parse(["tests", "1 passed | 1 failed", "A.b | msg"])
        #expect(tests.repairs == [.missingMark])
        #expect(tests.plainText == "1 failed, 1 passed\nA.b - msg")
        let timeline = try ChatViewParser.parse(["timeline", "Then all was good"])
        #expect(timeline.plainText == "Then all was good")
    }

    @Test("Each mark means the same in each kind that draws marks")
    func marks() throws {
        let facts = try ChatViewParser.parse(["facts", "> a | 1", "~ b | 2", "- c | 3"])
        #expect(facts.repairs.isEmpty)
        #expect(facts.plainText == "a: 1 (now)\nb: 2 (changed)\nc: 3 (not yet)")
        let tests = try ChatViewParser.parse(["tests", "2 passed", "+ A.b"])
        #expect(tests.plainText == "2 passed\ngood: A.b")
        // A letter before a bar is a label.
        let label = try ChatViewParser.parse(["facts", "x | 5", "X axis | 6"])
        #expect(label.plainText == "x: 5\nX axis: 6")
        // A mark with no sign in this kind stays in the text.
        let compare = try ChatViewParser.parse([
            "compare", "O | A", "+ a | 1", "> b | 2", "> c | 3",
        ])
        #expect(compare.plainText == "+ a: A 1\nb (recommended): A 2\nc (recommended): A 3")
        let chart = try ChatViewParser.parse(["chart", "+ a | 1", "x b | 2"])
        #expect(chart.plainText == "+ a: 1\nx b: 2")
    }

    @Test("Named tests with no counts are a view, and no number is made up")
    func noCounts() throws {
        let block = try ChatViewParser.parse(["tests: Voice", "x A.b | msg", "! C.d"])
        guard case .tests(let result) = block.content else {
            Issue.record("Not tests")
            return
        }
        #expect(result.passed == nil && result.failed == nil && result.skipped == nil)
        #expect(!result.hasUnnamedFailures && result.failures.count == 2)
        #expect(block.repairs == [.noCounts])
        #expect(block.plainText == "Voice\nFailed: A.b - msg\nCheck: C.d")
        // More names than the count: both show as the agent wrote them.
        let more = try ChatViewParser.parse(["tests", "412 passed | 0 failed", "x A.b"])
        #expect(more.plainText == "0 failed, 412 passed\nFailed: A.b")
    }

    @Test("A bar with no space beside it is text when the row has enough cells")
    func textBars() throws {
        #expect(try ChatViewParser.parse(["facts", "a|b | 1"]).plainText == "a|b: 1")
        #expect(try ChatViewParser.parse(["steps", "+ Use a|b"]).plainText == "1. [done] Use a|b")
    }

    @Test(
        "More than one reading stays text",
        arguments: [
            // What the user answers.
            (["choice: Q?", "a | A"], ChatViewBlockError.tooFewRows(minimum: 2)),
            (["choice: Q?", "- a | A", "- b | B"], .markNotPermitted(.notYet, .choice)),
            (["choice: Q?", "* a | A", "* b | B"], .badAnswerID),
            (["choice: Q?", "a) Beta", "b) Stable"], .cellCount(.choice, found: 1)),
            (["choice", "a | A", "b | B"], .choiceWithoutTitle),
            // The head has no cell for the first column, or for the last one.
            (["compare", "A | B", "x | 1 | 2", "y | 3 | 4"], .unevenRows(cells: 2)),
            (["compare", "only a text", "another"], .cellCount(.compare, found: 1)),
            (["facts", "only a text"], .cellCount(.facts, found: 1)),
            (["chart", "only a text"], .cellCount(.chart, found: 1)),
            (["link", "Plan"], .cellCount(.link, found: 1)),
            (["show", "https://a.example/a.png"], .badShownPath),
            (["view: A", "| k7m2q-9xdp4 | x"], .cellCount(.view, found: 3)),
            (["tests: All good"], .badTestCounts),
        ])
    func refused(lines: [String], reason: ChatViewBlockError) {
        #expect(ChatViewParserTests.reason(lines) == reason)
    }

    @Test("Much input that is hard to read costs little", .timeLimit(.minutes(1)))
    func cost() {
        for line in [
            String(repeating: "* ", count: 2_000), String(repeating: "|", count: 4_000),
            String(repeating: " |", count: 2_000), "a" + String(repeating: " ", count: 4_000),
            String(repeating: "1 passed, ", count: 400), String(repeating: "[", count: 4_000),
            String(repeating: "a.", count: 2_000), String(repeating: ":1", count: 2_000),
        ] {
            for kind in ChatViewKind.allCases {
                _ = ChatViewParserTests.reason([kind.rawValue + ": Q", line])
                _ = ChatViewParserTests.reason([kind.rawValue + ": " + line, "a | 1", "b | 2"])
            }
        }
    }
}
