import Foundation
import Testing

@testable import RafuApp

/// The shape of `agy -p /usage` (agy 1.5.20, captured 2026-11-29): four
/// tab-separated lines, LF line ends, a final LF. The dates are moved.
let antigravityUsageFixture = """
    Gemini Models\tWeekly Limit Remaining\t100%\t2033-05-25T06:08:14Z
    Gemini Models\tFive Hour Limit Remaining\t99%\t2033-05-18T11:08:14Z
    Claude and GPT models\tWeekly Limit Remaining\t100%\t1970-01-01T00:00:00Z
    Claude and GPT models\tFive Hour Limit Remaining\t100%\t1970-01-01T00:00:00Z

    """

private func parse(_ text: String) throws(AntigravityCLIUsageError) -> [UsageWindow] {
    try AntigravityUsageReport.windows(from: Data(text.utf8))
}

private func expectBad(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(throws: AntigravityCLIUsageError.badOutput, sourceLocation: sourceLocation) {
        _ = try parse(text)
    }
}

private func line(
    group: String = "Gemini Models", limit: String = "Weekly Limit Remaining",
    percent: String = "40%", reset: String = "2033-05-18T04:00:00Z"
) -> String {
    [group, limit, percent, reset].joined(separator: "\t")
}

@Suite("Antigravity usage report parser")
struct AntigravityUsageReportTests {
    @Test("The four-line fixture gives four windows in group order, five-hour first")
    func fixture() throws {
        let windows = try parse(antigravityUsageFixture)
        #expect(
            windows.map(\.label) == [
                "Gemini 5h", "Gemini 7d", "Claude and GPT 5h", "Claude and GPT 7d",
            ])
        #expect(windows.map(\.percent) == [1, 0, 0, 0])
        #expect(windows.map(\.windowMinutes) == [300, 10_080, 300, 10_080])
        #expect(windows.allSatisfy { $0.tokens == nil })
        #expect(
            windows[0].resetsAt == UsageDateParsing.parseISO8601Fractional("2033-05-18T11:08:14Z"))
        #expect(
            windows[1].resetsAt == UsageDateParsing.parseISO8601Fractional("2033-05-25T06:08:14Z"))
        #expect(windows[2].resetsAt == nil)
        #expect(windows[3].resetsAt == nil)
    }

    @Test("The agy 1.5.32 capture with empty reset fields parses")
    func emptyResetCapture() throws {
        // `agy -p /usage` from agy 1.5.32, byte for byte: the Claude and GPT
        // lines end with a tab and an empty reset field.
        let capture =
            "Gemini Models\tWeekly Limit Remaining\t75%\t2026-12-20T12:01:26Z\n"
            + "Gemini Models\tFive Hour Limit Remaining\t100%\t2026-12-16T12:56:39Z\n"
            + "Claude and GPT models\tWeekly Limit Remaining\t100%\t\n"
            + "Claude and GPT models\tFive Hour Limit Remaining\t100%\t\n"
        let windows = try parse(capture)
        #expect(
            windows.map(\.label) == [
                "Gemini 5h", "Gemini 7d", "Claude and GPT 5h", "Claude and GPT 7d",
            ])
        #expect(windows.map(\.percent) == [0, 25, 0, 0])
        #expect(windows.map(\.windowMinutes) == [300, 10_080, 300, 10_080])
        #expect(
            windows[0].resetsAt == UsageDateParsing.parseISO8601Fractional("2026-12-16T12:56:39Z"))
        #expect(
            windows[1].resetsAt == UsageDateParsing.parseISO8601Fractional("2026-12-20T12:01:26Z"))
        #expect(windows[1].resetsAt != nil)
        #expect(windows[2].resetsAt == nil)
        #expect(windows[3].resetsAt == nil)
    }

    @Test("An empty reset field is no reset; a non-empty bad date still refuses the report")
    func emptyResetField() throws {
        #expect(try parse(line(reset: "")).first?.resetsAt == nil)
        #expect(try parse(line(reset: "   ")).first?.resetsAt == nil)
        expectBad(line(reset: "") + "\n" + line(group: "Claude and GPT models", reset: "soon"))
    }

    @Test("Used percent is 100 minus the remaining percent")
    func usedIsComplement() throws {
        let windows = try parse(line(percent: "37.5%"))
        #expect(windows.first?.percent == 62.5)
        #expect(try parse(line(percent: "0%")).first?.percent == 100)
        #expect(try parse(line(percent: "100%")).first?.percent == 0)
    }

    @Test("A real reset date is kept; fraction digits parse; the epoch is unknown")
    func resetDates() throws {
        #expect(try parse(line(reset: "1970-01-01T00:00:00Z")).first?.resetsAt == nil)
        #expect(try parse(line(reset: "1999-12-31T23:59:59Z")).first?.resetsAt == nil)
        let fractional = try parse(line(reset: "2033-05-18T04:00:00.123456Z")).first?.resetsAt
        #expect(fractional != nil)
        #expect(
            try parse(line(reset: "2033-05-18T04:00:00Z")).first?.resetsAt
                == UsageDateParsing.parseISO8601Fractional("2033-05-18T04:00:00Z"))
    }

    @Test(
        "A bad percent is bad output",
        arguments: ["101%", "-1%", "abc%", "40", "1000%", "%", "4 0%", "40.%", ".5%"])
    func badPercent(_ percent: String) {
        expectBad(line(percent: percent))
    }

    @Test("A wrong field count, spaces for tabs, a limit name or a date is bad output")
    func badFields() {
        expectBad(["Gemini Models", "Weekly Limit Remaining", "40%"].joined(separator: "\t"))
        expectBad(line() + "\textra")
        expectBad("Gemini Models    Weekly Limit Remaining    40%    2033-05-18T04:00:00Z")
        expectBad(line(limit: "Monthly Limit Remaining"))
        expectBad(line(limit: "weekly limit remaining"))
        expectBad(line(reset: "tomorrow"))
        expectBad(line(reset: "2026-13-40T12:01:26Z"))
        expectBad(line(group: ""))
    }

    @Test("One good line and one bad line show no part of the report")
    func partialReportIsRefused() {
        expectBad(line() + "\nUsage is about to change\n")
        expectBad(line() + "\n" + line(group: "Claude and GPT models", percent: "x%"))
    }

    @Test("Duplicates, too many lines, too many bytes and empty output are bad output")
    func limits() {
        expectBad(line() + "\n" + line(percent: "10%"))
        let nine = (1...9).map { line(group: "Group \($0)") }.joined(separator: "\n")
        expectBad(nine)
        let eight = (1...8).map { line(group: "Group \($0)") }.joined(separator: "\n")
        #expect((try? parse(eight))?.count == 8)
        #expect(throws: AntigravityCLIUsageError.badOutput) {
            _ = try AntigravityUsageReport.windows(
                from: Data(repeating: 0x20, count: AntigravityUsageReport.maximumBytes + 1))
        }
        expectBad("")
        expectBad("\n\n  \n")
        #expect(throws: AntigravityCLIUsageError.badOutput) {
            _ = try AntigravityUsageReport.windows(from: Data([0xFF, 0xFE, 0x00]))
        }
    }

    @Test("ANSI colour codes and CRLF line ends parse")
    func ansiAndCRLF() throws {
        let coloured =
            "\u{1B}[1mGemini Models\u{1B}[0m\tWeekly Limit Remaining\t\u{1B}[32m40%\u{1B}[0m\t2033-05-18T04:00:00Z\r\n"
            + "\u{1B}]0;title\u{07}" + line(limit: "Five Hour Limit Remaining") + "\r\n"
        let windows = try parse(coloured)
        #expect(windows.map(\.label) == ["Gemini 5h", "Gemini 7d"])
        #expect(windows.map(\.percent) == [60, 60])
    }

    @Test("A group name is checked and an unknown one shows as its cleaned text")
    func groupNames() throws {
        expectBad(line(group: String(repeating: "a", count: 41)))
        #expect((try? parse(line(group: String(repeating: "a", count: 40))))?.count == 1)
        expectBad(line(group: "Gemini\u{07}Models"))
        expectBad(line(group: "Gemini\u{01}Models"))
        let windows = try parse(line(group: "  Gemini Flash  "))
        #expect(windows.first?.label == "Gemini Flash 7d")
    }

    @Test("Signed-out text with no usage line is not signed in")
    func notSignedIn() {
        #expect(throws: AntigravityCLIUsageError.notSignedIn) {
            _ = try parse("Error: Authentication required. Run agy to sign in.\n")
        }
        #expect(throws: AntigravityCLIUsageError.notSignedIn) {
            _ = try parse("You are not logged in to Antigravity.\n")
        }
        expectBad(line() + "\nPlease sign in again\n")
    }
}
