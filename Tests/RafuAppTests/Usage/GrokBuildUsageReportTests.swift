import Foundation
import Testing

@testable import RafuApp

// Synthetic JSON only. No test here starts `grok` or reads `~`.

/// The form that `grok usage --json` printed on 2026-12-07 (grok 2.0.13).
let grokUsageFixture = """
    {"status":"ok","plan":"Premium","period":"weekly","usedPercent":2.34,\
    "resetsAt":"2026-12-13T21:17:12Z",\
    "payAsYouGo":{"mode":"limited","usedCents":0,"limitCents":500},"partialFailure":null}
    """

private func parse(_ text: String) throws -> GrokBuildUsageReading {
    try GrokBuildUsageReport.reading(from: Data(text.utf8))
}

private func expectBad(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(throws: GrokBuildCLIUsageError.badOutput, sourceLocation: sourceLocation) {
        _ = try GrokBuildUsageReport.reading(from: Data(text.utf8))
    }
}

@Suite("Grok Build grok usage --json report")
struct GrokBuildUsageReportTests {
    @Test("The checked form gives one weekly window and one cost line")
    func goodForm() throws {
        let reading = try parse(grokUsageFixture)
        let window = try #require(reading.windows.first)
        #expect(reading.windows.count == 1)
        #expect(window.label == "weekly")
        #expect(window.percent == 2.34)
        #expect(window.windowMinutes == 10_080)
        #expect(window.resetsAt == UsageDateParsing.parseISO8601Fractional("2026-12-13T21:17:12Z"))
        #expect(reading.costLine == "Premium · pay-as-you-go $0.00 of $5.00")
    }

    @Test("The weekly window reads as the 7-day ring")
    func weeklyRing() throws {
        let reading = try parse(grokUsageFixture)
        let snapshot = UsageSnapshot(
            providerID: .grokBuild, windows: reading.windows, costLine: reading.costLine,
            identity: nil, source: .localReport)
        let value = AgentRowUsage.value(snapshot: snapshot)
        #expect(value?.weeklyUsedPercent == 2.34)
        #expect(value?.fiveHourUsedPercent == nil)
    }

    @Test("Period maps to a label; another period reads as usage")
    func periods() throws {
        func label(_ period: String) throws -> String? {
            try parse(#"{"status":"ok","period":"\#(period)","usedPercent":10}"#)
                .windows.first?.label
        }
        #expect(try label("weekly") == "weekly")
        #expect(try label("monthly") == "monthly")
        #expect(try label("daily") == "daily")
        #expect(try label("hourly") == "usage")
        let none = try parse(#"{"status":"ok","usedPercent":10}"#)
        #expect(none.windows.first?.label == "usage")
        #expect(none.windows.first?.resetsAt == nil)
        #expect(none.costLine == nil)
    }

    @Test("A status other than ok is bad output")
    func statusNotOK() {
        expectBad(#"{"status":"error","usedPercent":10}"#)
        expectBad(#"{"usedPercent":10}"#)
        expectBad(#"{"status":true,"usedPercent":10}"#)
    }

    @Test("A percent outside 0 to 100, or not a number, is bad output")
    func percentRange() throws {
        expectBad(#"{"status":"ok","usedPercent":101}"#)
        expectBad(#"{"status":"ok","usedPercent":-1}"#)
        expectBad(#"{"status":"ok","usedPercent":"10"}"#)
        expectBad(#"{"status":"ok","usedPercent":null}"#)
        expectBad(#"{"status":"ok"}"#)
        expectBad(#"{"status":"ok","usedPercent":true}"#)
        #expect(try parse(#"{"status":"ok","usedPercent":0}"#).windows.first?.percent == 0)
        #expect(try parse(#"{"status":"ok","usedPercent":100}"#).windows.first?.percent == 100)
    }

    @Test("A reset time that is not ISO-8601 is bad output; null is absent")
    func resetTime() throws {
        expectBad(#"{"status":"ok","usedPercent":5,"resetsAt":"soon"}"#)
        expectBad(#"{"status":"ok","usedPercent":5,"resetsAt":1797000000}"#)
        let absent = try parse(#"{"status":"ok","usedPercent":5,"resetsAt":null}"#)
        #expect(absent.windows.first?.resetsAt == nil)
    }

    @Test("Output over 4 KB, empty output, and text that is not JSON are bad output")
    func shape() {
        let padding = String(repeating: " ", count: GrokBuildUsageReport.maximumBytes)
        expectBad(grokUsageFixture + padding)
        expectBad("")
        expectBad("Not logged in: run grok login")
        expectBad("[1,2]")
        expectBad(grokUsageFixture + " trailing")
        expectBad("{\"status\":\"ok\",\"usedPercent\":5")
    }

    @Test("Exactly 4 KB is read")
    func exactlyFourKB() throws {
        let body = #"{"status":"ok","usedPercent":5}"#
        let padded = body + String(repeating: " ", count: 4_096 - body.utf8.count)
        #expect(padded.utf8.count == 4_096)
        #expect(try parse(padded).windows.first?.percent == 5)
    }

    @Test("A plan with control characters, no text or more than 32 characters has no label")
    func planCleaning() throws {
        func line(plan: String) throws -> String? {
            try parse(#"{"status":"ok","usedPercent":5,"plan":"\#(plan)"}"#).costLine
        }
        #expect(try line(plan: #"Pre\u0007mium"#) == nil)
        #expect(try line(plan: #"Pre\nmium"#) == nil)
        #expect(try line(plan: "  ") == nil)
        #expect(try line(plan: String(repeating: "P", count: 33)) == nil)
        let limit = String(repeating: "P", count: 32)
        #expect(try line(plan: limit) == limit)
        #expect(GrokBuildUsageReport.cleanedPlan(nil) == nil)
        #expect(GrokBuildUsageReport.cleanedPlan(" Heavy ") == "Heavy")
    }

    @Test("Pay-as-you-go cents show as one cost line; bad cents give no cost line")
    func payAsYouGo() throws {
        func line(_ block: String) throws -> String? {
            try parse(#"{"status":"ok","usedPercent":5,"payAsYouGo":\#(block)}"#).costLine
        }
        #expect(
            try line(#"{"mode":"limited","usedCents":1234,"limitCents":5000}"#)
                == "pay-as-you-go $12.34 of $50.00")
        #expect(try line(#"{"usedCents":5,"limitCents":500}"#) == "pay-as-you-go $0.05 of $5.00")
        #expect(try line(#"{"usedCents":-1,"limitCents":500}"#) == nil)
        #expect(try line(#"{"usedCents":1,"limitCents":-500}"#) == nil)
        #expect(try line(#"{"usedCents":1.5,"limitCents":500}"#) == nil)
        #expect(try line(#"{"usedCents":"1","limitCents":500}"#) == nil)
        #expect(try line(#"{"usedCents":1}"#) == nil)
        #expect(try line("null") == nil)
        #expect(try line("[]") == nil)
    }

    @Test("A name or email in the output is ignored")
    func noIdentity() throws {
        let reading = try parse(
            #"{"status":"ok","usedPercent":5,"name":"A B","email":"a@b.example"}"#)
        #expect(reading.costLine == nil)
        #expect(reading.windows.count == 1)
    }
}
