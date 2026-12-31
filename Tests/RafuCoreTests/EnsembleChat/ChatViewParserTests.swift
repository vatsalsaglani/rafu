import Foundation
import Testing

@testable import RafuCore

/// The first cases are the parser cases of the prototype
/// (`docs/plans/look-and-feel/intelligent-ui/index.html`), with the same names.
@Suite("The reader of one rafu block")
struct ChatViewParserTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let lines: [String]
        var reason: ChatViewBlockError?
        var testDescription: String { name }

        init(_ name: String, _ lines: [String], _ reason: ChatViewBlockError? = nil) {
            self.name = name
            self.lines = lines
            self.reason = reason
        }
    }

    static let prototype: [Case] = [
        .init("facts ok", ["facts: A", "+ a | 1", "b | 2"]),
        .init("facts one row", ["facts", "a | 1"], .tooFewRows(minimum: 2)),
        .init("facts same label", ["facts", "a | 1", "a | 2"], .repeatedLabel),
        .init("facts three cells", ["facts", "a | 1 | 2", "b | 2"], .cellCount(.facts, found: 3)),
        .init("unknown kind", ["gantt", "a | 1", "b | 2"], .unknownKind("gantt")),
        .init("empty line", ["facts", "a | 1", "", "b | 2"], .emptyLine),
        .init("indent", ["facts", " a | 1", "b | 2"], .rowNotAtLeftEdge),
        .init("empty cell", ["facts", "a | ", "b | 2"], .emptyCell),
        .init("bidi override", ["facts", "a | \u{202E}1", "b | 2"], .controlCharacter),
        .init(
            "a colon in a value",
            ["facts", "Time | 20:45 to 21:00", "URL | https://a.example/x?y=1"]),
        .init("a bar with no spaces is text", ["facts", "a|b | 1", "c | 2"]),
        .init("tests ok", ["tests", "412 passed | 1 failed", "x A.b | msg | f.swift:1"]),
        .init(
            "tests more names than count", ["tests", "412 passed | 0 failed", "x A.b"],
            .moreNamedFailuresThanCount),
        .init("tests bad count", ["tests", "many passed"], .badTestCounts),
        .init(
            "tests row with no mark", ["tests", "1 passed | 1 failed", "A.b"], .failureWithoutMark),
        .init("steps ok", ["steps", "+ a", "> b", "- c"]),
        .init("steps no mark", ["steps", "+ a", "b"], .markMissing(.steps)),
        .init("steps two in work", ["steps", "> a", "> b"], .secondMarkedRow(.steps)),
        .init("steps wrong mark", ["steps", "+ a", "~ b"], .markNotPermitted(.changed, .steps)),
        .init(
            "files ok", ["files", "~ a/b.swift | +4 -2 | note", "+ c.swift | +9", "- d.swift"]),
        .init("files path out", ["files", "~ ../x | +1"], .pathOutsideProject),
        .init("files absolute", ["files", "~ /etc/x | +1"], .pathOutsideProject),
        .init("compare ok", ["compare", "O | A | B", "x1 | 1 | 2", "> x2 | 3 | 4"]),
        .init(
            "compare uneven", ["compare", "O | A | B", "x1 | 1", "x2 | 3 | 4"],
            .unevenRows(cells: 3)),
        .init("chart ok", ["chart", "a | 107 s", "b | 109 s"]),
        .init("chart mixed unit", ["chart", "a | 107 s", "b | 2 min"], .mixedUnits),
        .init("chart not a number", ["chart", "a | fast", "b | 2"], .badNumber),
        .init("chart label like a mark", ["chart", "+ a | 1", "x b | 2"]),
        .init("timeline ok", ["timeline", "+ 20:14 | Build", "! 20:40 | Wait | no Mac"]),
        .init("choice ok", ["choice: Q?", "a | A", "> b | B | note"]),
        .init("choice no title", ["choice", "a | A", "b | B"], .choiceWithoutTitle),
        .init("choice same id", ["choice: Q?", "a | A", "a | B"], .repeatedAnswerID),
        .init(
            "choice long id",
            ["choice: Q?", String(repeating: "a", count: 25) + " | A", "b | B"], .badAnswerID),
        .init("link ok", ["link", "T | https://a.example/x | n"]),
        .init("link file ok", ["link", "T | docs/a.md"]),
        .init("link http", ["link", "T | http://a.example"], .badLinkTarget),
        .init("link javascript", ["link", "T | javascript:alert(1)"], .badLinkTarget),
        .init("link file scheme", ["link", "T | file:///etc/passwd"], .badLinkTarget),
        .init("link path out", ["link", "T | ../../x"], .badLinkTarget),
        .init(
            "too many rows", ["facts"] + (0..<13).map { "k\($0) | \($0)" },
            .tooManyRows(maximum: 12)),
        .init(
            "too large",
            ["facts", "a | " + String(repeating: "x", count: 190)]
                + (0..<11).map { "k\($0) | " + String(repeating: "y", count: 195) }
                + ["z | " + String(repeating: "q", count: 2000)],
            .blockTooLarge),
    ]

    @Test("The cases of the prototype", arguments: prototype)
    func prototypeCase(_ example: Case) {
        #expect(Self.reason(example.lines) == example.reason)
    }

    @Test("All 41 cases of the prototype are here")
    func prototypeCount() {
        #expect(Self.prototype.count == 41)
    }

    // MARK: - The look word

    @Test("The look word is optional, and no default is chosen")
    func looks() throws {
        #expect(try Self.block(["facts", "a | 1", "b | 2"]).look == nil)
        for look in ChatViewLook.allCases {
            let plain = try Self.block(["facts \(look.rawValue)", "a | 1", "b | 2"])
            #expect(plain.look == look)
            #expect(plain.title == nil)
            let titled = try Self.block([
                "facts \(look.rawValue): The published file", "a | 1", "b | 2",
            ])
            #expect(titled.look == look)
            #expect(titled.title == "The published file")
        }
    }

    @Test("A title can hold the look words", arguments: ["tint", "card", "flat", "Which card?"])
    func lookWordsInTitle(title: String) throws {
        let block = try Self.block(["choice: \(title)", "a | A", "b | B"])
        #expect(block.look == nil)
        #expect(block.title == title)
    }

    @Test(
        "A wrong first line stays text",
        arguments: [
            ("facts glass", ChatViewBlockError.unknownLook("glass")),
            ("facts glass: A", .unknownLook("glass")),
            ("gantt card: A", .unknownKind("gantt")),
            ("card", .unknownKind("card")),
            ("facts Card", .badFirstLine),
            ("facts  card", .badFirstLine),
            ("facts card flat", .badFirstLine),
            ("facts ", .badFirstLine),
            (" facts", .badFirstLine),
            ("Facts", .badFirstLine),
            ("facts:", .badFirstLine),
            ("facts: ", .badFirstLine),
            ("facts:A", .badFirstLine),
            ("facts card:A", .badFirstLine),
            ("facts : A", .badFirstLine),
            ("", .noKind),
            ("   ", .noKind),
        ])
    func firstLine(line: String, reason: ChatViewBlockError) {
        #expect(Self.reason([line, "a | 1", "b | 2"]) == reason)
    }

    @Test("A block with no lines names no kind")
    func noLines() {
        #expect(Self.reason([]) == .noKind)
    }

    // MARK: - Limits

    /// A valid block of a kind with `count` rows after the first line.
    static func block(of kind: ChatViewKind, rows count: Int) -> [String] {
        let rows = (0..<count).map { index in
            switch kind {
            case .facts: "k\(index) | v"
            case .tests: index == 0 ? "1 passed | 100 failed" : "x t\(index)"
            case .steps: "+ s\(index)"
            case .files: "+ f\(index)"
            case .compare: index == 0 ? "O | A" : "r\(index) | 1"
            case .chart: "l\(index) | 1"
            case .timeline: "t\(index) | e"
            case .choice: "a\(index) | A"
            case .link: "T | docs/a\(index).md"
            case .show: "shots/a\(index).png"
            case .view: "k7m2q-9xdp4"
            }
        }
        return [kind == .choice ? "choice: Q?" : kind.rawValue] + rows
    }

    @Test(
        "Each kind has its range of rows",
        arguments: [
            (ChatViewKind.facts, 2, 12), (.tests, 1, 13), (.steps, 2, 12), (.files, 1, 24),
            (.compare, 3, 9), (.chart, 2, 12), (.timeline, 2, 16), (.choice, 2, 6), (.link, 1, 4),
            (.show, 1, 12), (.view, 1, 1),
        ])
    func rowRange(kind: ChatViewKind, minimum: Int, maximum: Int) {
        #expect(Self.reason(Self.block(of: kind, rows: minimum)) == nil)
        #expect(Self.reason(Self.block(of: kind, rows: maximum)) == nil)
        #expect(
            Self.reason(Self.block(of: kind, rows: minimum - 1))
                == .tooFewRows(minimum: minimum))
        #expect(
            Self.reason(Self.block(of: kind, rows: maximum + 1))
                == .tooManyRows(maximum: maximum))
        #expect(maximum <= ChatViewLimits.rowsPerBlock)
    }

    /// A files block of exactly `size` bytes.
    static func block(ofBytes size: Int) -> [String] {
        var lines = ["files"]
        lines += (0..<20).map { index in
            "+ p\(index)".padding(toLength: 202, withPad: "x", startingAt: 0)
        }
        let used = lines.joined(separator: "\n").utf8.count
        lines.append("+ " + String(repeating: "z", count: size - used - 3))
        return lines
    }

    @Test("A block can have 4,096 bytes and not one more")
    func blockBytes() {
        let full = Self.block(ofBytes: ChatViewLimits.blockBytes)
        #expect(full.joined(separator: "\n").utf8.count == 4_096)
        #expect(Self.reason(full) == nil)
        #expect(Self.reason(Self.block(ofBytes: 4_097)) == .blockTooLarge)
    }

    @Test("A cell can have 200 bytes of UTF-8 and not one more")
    func cellBytes() {
        for full in [String(repeating: "x", count: 200), String(repeating: "é", count: 100)] {
            #expect(Self.reason(["facts", "a | \(full)", "b | 2"]) == nil)
            #expect(Self.reason(["facts", "a | \(full)x", "b | 2"]) == .cellTooLarge)
            #expect(Self.reason(["facts", "\(full)x | 1", "b | 2"]) == .cellTooLarge)
        }
    }

    @Test("A title can have 80 bytes of UTF-8 and not one more")
    func titleBytes() throws {
        for full in [String(repeating: "x", count: 80), String(repeating: "é", count: 40)] {
            #expect(try Self.block(["facts card: \(full)", "a | 1", "b | 2"]).title == full)
            #expect(Self.reason(["facts: \(full)x", "a | 1", "b | 2"]) == .titleTooLarge)
        }
    }

    @Test("A count is limited, so that a total cannot overflow")
    func largestCount() {
        #expect(Self.reason(["tests", "1,000,000,000 passed"]) == nil)
        #expect(Self.reason(["tests", "1,5 passed"]) == .badTestCounts)
        #expect(Self.reason(["tests", "1,000,000,001 passed"]) == .badTestCounts)
        #expect(Self.reason(["tests", "99999999999999999999 passed"]) == .badTestCounts)
        #expect(Self.reason(["files", "+ a | +1000000000 -1000000000"]) == nil)
        for counts in ["+1000000001", "-1000000001", "+1 -99999999999999999999"] {
            #expect(Self.reason(["files", "+ a | \(counts)"]) == .badFileCounts)
            #expect(Self.reason(["files", "+ a | \(counts) | note"]) == .badFileCounts)
        }
    }

    // MARK: - Characters

    static let forbidden: [UInt32] =
        [0x00, 0x09, 0x0A, 0x0D, 0x1B, 0x7F, 0x85, 0x9F, 0x2028, 0x2029]
        + Array(0x202A...0x202E) + Array(0x2066...0x2069)

    @Test("A control or bidi override character stays text", arguments: forbidden)
    func forbiddenCharacter(value: UInt32) throws {
        let character = String(try #require(Unicode.Scalar(value)))
        #expect(Self.reason(["facts", "a | 1\(character)2", "b | 2"]) == .controlCharacter)
        #expect(Self.reason(["facts", "a\(character)b | 1", "b | 2"]) == .controlCharacter)
        #expect(Self.reason(["facts: A\(character)B", "a | 1", "b | 2"]) == .controlCharacter)
    }

    @Test(
        "Unicode labels and right-to-left text are views",
        arguments: [
            "流れ", "Größe é", "مرحبا بالعالم", "שלום \u{200F}(1)", "a\u{200E}b \u{061C}",
            "👩‍💻 build", "e\u{301}",
        ])
    func unicode(text: String) throws {
        let block = try Self.block([
            "facts: \(text)", "\(text) | \(text)", "! other | \(text)",
        ])
        #expect(block.title == text)
        guard case .facts(let facts) = block.content else {
            Issue.record("Not facts")
            return
        }
        #expect(facts.first?.label == text)
        #expect(facts.first?.value == text)
    }

    // MARK: - What each kind holds

    @Test("Space around a cell and a title is not part of it")
    func trimming() throws {
        let block = try Self.block(["facts:   A  ", "a   |  1  ", "b | 2\u{A0}"])
        #expect(block.title == "A")
        #expect(
            block.content
                == .facts([
                    .init(mark: nil, label: "a", value: "1"),
                    .init(mark: nil, label: "b", value: "2"),
                ]))
    }

    @Test("A bar between two spaces parts the cells")
    func cellSeparator() throws {
        let block = try Self.block(["facts", "a | | b", "c | d |"])
        #expect(
            block.content
                == .facts([
                    .init(mark: nil, label: "a", value: "| b"),
                    .init(mark: nil, label: "c", value: "d |"),
                ]))
    }

    @Test("A test result holds its counts and its named tests")
    func testResult() throws {
        let block = try Self.block([
            "tests", "8,609 passed | 2 failed | 3 skipped | 1.5 min", "x A.b", "! C.d | slow",
        ])
        #expect(
            block.content
                == .tests(
                    .init(
                        passed: 8_609, failed: 2, skipped: 3, time: "1.5 min",
                        failures: [
                            .init(mark: .failed, name: "A.b", message: nil, place: nil),
                            .init(mark: .attention, name: "C.d", message: "slow", place: nil),
                        ])))
        guard case .tests(let result) = block.content else { return }
        #expect(result.hasUnnamedFailures)
    }

    @Test(
        "A wrong first row of a test result stays text",
        arguments: [
            ("41 s", ChatViewBlockError.noPassedOrFailedCount),
            ("3 skipped", .noPassedOrFailedCount),
            ("1 passed | 2 passed", .badTestCounts),
            ("1 passed | 2 s | 3 min", .badTestCounts),
            ("1 passed | 2. s", .badTestCounts),
            ("1 passed | .5 s", .badTestCounts),
            ("1 passed | -1 s", .badTestCounts),
            ("1  passed", .badTestCounts),
            ("١ passed", .badTestCounts),
            (",1 passed", .badTestCounts),
            ("x 1 passed", .headRowHasMark(.tests)),
        ])
    func testCounts(row: String, reason: ChatViewBlockError) {
        #expect(Self.reason(["tests", row]) == reason)
    }

    @Test("A file row holds its path, counts and note")
    func files() throws {
        let block = try Self.block([
            "files", "+ a b/c.swift | +9", "~ d.swift | +4-2 | note", "- e.swift | gone",
            "- f | -3",
        ])
        #expect(
            block.content
                == .files([
                    .init(mark: .good, path: "a b/c.swift", added: 9, removed: nil, note: nil),
                    .init(mark: .changed, path: "d.swift", added: 4, removed: 2, note: "note"),
                    .init(mark: .notYet, path: "e.swift", added: nil, removed: nil, note: "gone"),
                    .init(mark: .notYet, path: "f", added: nil, removed: 3, note: nil),
                ]))
        #expect(Self.reason(["files", "+ a | lines | note"]) == .badFileCounts)
    }

    @Test(
        "A path out of the project stays text",
        arguments: ["/etc/passwd", "~/x", "~x", "..", "a/..", "a/../b", "../a", "file:x", "C:x"])
    func pathOut(path: String) {
        #expect(Self.reason(["files", "+ \(path)"]) == .pathOutsideProject)
        #expect(Self.reason(["link", "T | \(path)"]) == .badLinkTarget)
    }

    @Test(
        "A path in the project is a view",
        arguments: ["a.swift", "./a", "a/b..c", "..a/b", "dir/x:y", "é/ü.md", ".github"])
    func pathIn(path: String) {
        #expect(Self.reason(["files", "+ \(path)"]) == nil)
        #expect(Self.reason(["link", "T | \(path)"]) == nil)
    }

    @Test("A colon after a dot or digit is a place in a file row, and a scheme in a link")
    func colonInName() {
        for path in ["a.md:12", "x-apple.systempreferences:a"] {
            #expect(Self.reason(["files", "+ \(path)"]) == nil)
            #expect(Self.reason(["link", "T | \(path)"]) == .badLinkTarget)
        }
    }

    @Test("A link is an https address or a path")
    func links() throws {
        let block = try Self.block(["link", "P | https://a.example/x", "F | docs/a.md | new"])
        #expect(
            block.content
                == .link([
                    .init(
                        title: "P", target: "https://a.example/x", note: nil, destination: .web),
                    .init(title: "F", target: "docs/a.md", note: "new", destination: .file),
                ]))
        for target in [
            "https://", "HTTPS://a.example", "https://a b", "https://a\u{A0}b", "https://<a>",
            "https://a\"b", "data:text/html,x", "a b.md",
        ] {
            #expect(Self.reason(["link", "T | \(target)"]) == .badLinkTarget, "\(target)")
        }
    }

    @Test(
        "A number can have a unit",
        arguments: [
            ("107 s", 107.0, "s"), ("12", 12, nil), ("1,204.5ms", 1204.5, "ms"), ("40 %", 40, "%"),
            ("1,20,000", 120000, nil), ("-0,000", 0, nil),
            ("3 requests", 3, "requests"), ("81 worktrees", 81, "worktrees"),
            ("3 new tests", 3, "new tests"), ("-0", 0, nil), ("1.", 1, "."),
        ] as [(String, Double, String?)])
    func numbers(text: String, value: Double, unit: String?) throws {
        let block = try Self.block(["chart", "a | \(text)", "b | \(text)"])
        let bar = ChatViewBlock.Bar(label: "a", value: value, text: text)
        guard case .chart(let chart) = block.content else {
            Issue.record("Not a chart")
            return
        }
        #expect(chart.unit == unit)
        #expect(chart.bars.first == bar)
    }

    @Test(
        "A text that is not a number stays text",
        arguments: [
            "fast", "s 1", "+1", ".5", "1  s", "12 345", "3 of 7",
            "3 a unit with far too many words", "-", "١",
            "1,5 s", "1,50", "1,", "1,,000", "1234,567", "1,5,000",
        ])
    func notNumbers(text: String) {
        #expect(Self.reason(["chart", "a | \(text)", "b | 2"]) == .badNumber)
    }

    @Test("Agents write a word as a unit and as an id")
    func words() throws {
        let chart = try Self.block([
            "chart: The worktrees", "Merged, no unsaved edits | 81 worktrees",
            "With unsaved edits | 1 worktree",
        ])
        guard case .chart(let bars) = chart.content else {
            Issue.record("Not a chart")
            return
        }
        #expect(bars.unit == "worktrees")
        #expect(bars.bars.map(\.value) == [81, 1])
        let choice = try Self.block([
            "choice: What next?", "> remove | Remove them | the branches stay",
            "keep_all | Keep them", "C-3 | Show me the list first",
        ])
        guard case .choice(let answers) = choice.content else {
            Issue.record("Not a choice")
            return
        }
        #expect(answers.map(\.id) == ["remove", "keep_all", "C-3"])
        #expect(Self.reason(["choice: Q?", "Keep | A", "keep | B"]) == .repeatedAnswerID)
        #expect(Self.reason(["choice: Q?", "keep it | A", "b | B"]) == .badAnswerID)
        #expect(Self.reason(["chart", "a | 8 m", "b | 1 ms"]) == .mixedUnits)
    }

    @Test("A chart shows no number below zero")
    func belowZero() {
        #expect(Self.reason(["chart", "a | 1", "b | -2"]) == .numberBelowZero)
    }

    @Test("One row of a comparison and of a choice can be recommended")
    func recommended() {
        #expect(
            Self.reason(["compare", "O | A", "> a | 1", "> b | 2"]) == .secondMarkedRow(.compare))
        #expect(Self.reason(["compare", "> O | A", "a | 1", "b | 2"]) == .headRowHasMark(.compare))
        #expect(Self.reason(["choice: Q?", "> a | A", "> b | B"]) == .secondMarkedRow(.choice))
        #expect(
            Self.reason(["compare", "O | A | B | C | D | E", "a | 1 | 2 | 3 | 4 | 5", "b | 1"])
                == .cellCount(.compare, found: 6))
    }

    @Test("The fault has the body line that broke the rule")
    func faultLine() {
        func line(_ lines: [String]) -> Int? {
            do throws(ChatViewBlockFailure) {
                _ = try ChatViewParser.parse(lines)
                return nil
            } catch {
                return error.line
            }
        }
        #expect(line(["gantt", "a | 1"]) == 0)
        #expect(line(["facts", "a | 1", "", "b | 2"]) == 2)
        #expect(line(["facts", "a | 1"]) == 1)
        #expect(line(["choice: Q?"] + (0..<7).map { "a\($0) | A" }) == 7)
        #expect(line(["steps", "+ a", "b"]) == 2)
        #expect(line(["facts", "a | 1", "a | 2", "c | 3"]) == 2)
        #expect(line(["steps", "> a", "+ b", "> c"]) == 3)
    }

    // MARK: - The reason in words

    @Test("Each reason is a sentence, and the log name holds no text of the reply")
    func messages() {
        #expect(
            ChatViewBlockError.unknownKind("gantt").message
                == "Rafu does not know the kind \"gantt\".")
        #expect(
            ChatViewBlockError.cellCount(.facts, found: 3).message
                == "A row of facts has 2 cells. This row has 3.")
        #expect(
            ChatViewBlockError.markNotPermitted(.changed, .steps).message
                == "The mark \"~\" has no meaning in steps. Permitted: + > - x !.")
        let secret = ChatViewBlockError.unknownKind(String(repeating: "secret", count: 100))
        #expect(secret.message.count < 80)
        #expect(secret.category == "unknownKind")
        #expect("\(secret)" == "ChatViewBlockError.unknownKind")
        #expect(!String(reflecting: secret).contains("secret"))
        #expect(!String(reflecting: ChatViewBlockError.unknownLook("secret")).contains("secret"))
    }

    @Test("Printing a block shows none of its text")
    func redaction() throws {
        let block = try Self.block(["facts: secret", "secret | secret", "b | secret"])
        var printed = "\(block) \(block.content)"
        dump(block, to: &printed)
        #expect(!printed.contains("secret"))
    }

    // MARK: - Helpers

    static func block(_ lines: [String]) throws -> ChatViewBlock {
        try ChatViewParser.parse(lines)
    }

    static func reason(_ lines: [String]) -> ChatViewBlockError? {
        do throws(ChatViewBlockFailure) {
            _ = try ChatViewParser.parse(lines)
            return nil
        } catch {
            return error.reason
        }
    }
}
