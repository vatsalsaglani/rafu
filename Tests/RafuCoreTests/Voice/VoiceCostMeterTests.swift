import Foundation
import Testing

@testable import RafuCore

@Suite("Voice cost meter")
struct VoiceCostMeterTests {
    @Test("Keeps the largest reported seconds per session")
    func maximumPerSession() {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "a", seconds: 15.5, month: "2026-11")
        meter.recordUsage(sessionID: "a", seconds: 30, month: "2026-11")
        meter.recordUsage(sessionID: "a", seconds: 12, month: "2026-11")
        meter.recordUsage(sessionID: "b", seconds: 60, month: "2026-11")
        #expect(meter.monthlySeconds(month: "2026-11") == 90)
        meter.finish(sessionID: "a")
        meter.finish(sessionID: "a")
        #expect(meter.monthlySeconds(month: "2026-11") == 90)
    }

    @Test("Cost is $0.05 a minute and months roll over")
    func costAndMonths() {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "a", seconds: 600, month: "2026-11")
        meter.finish(sessionID: "a")
        #expect(abs(meter.monthlyCost(month: "2026-11") - 0.5) < 0.000_1)
        #expect(meter.monthlySeconds(month: "2026-12") == 0)
        meter.recordUsage(sessionID: "b", seconds: 60, month: "2026-12")
        #expect(meter.monthlySeconds(month: "2026-12") == 60)
        #expect(meter.monthlySeconds(month: "2026-11") == 600)
    }

    @Test("The cap blocks a new session once reached")
    func cap() {
        var meter = VoiceCostMeter()
        #expect(meter.allowsNewSession(cap: 5, month: "2026-11"))
        meter.recordUsage(sessionID: "a", seconds: 100 * 60, month: "2026-11")
        #expect(!meter.allowsNewSession(cap: 5, month: "2026-11"))
        #expect(meter.allowsNewSession(cap: 6, month: "2026-11"))
        #expect(meter.allowsNewSession(cap: 5, month: "2026-12"))
    }

    @Test("Bad values are ignored and the snapshot round-trips")
    func codable() throws {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "a", seconds: .nan, month: "2026-11")
        meter.recordUsage(sessionID: "a", seconds: -4, month: "2026-11")
        meter.recordUsage(sessionID: "b", seconds: 30, month: "2026-11")
        let decoded = try JSONDecoder().decode(
            VoiceCostMeter.self, from: JSONEncoder().encode(meter))
        #expect(decoded == meter)
        #expect(decoded.monthlySeconds(month: "2026-11") == 30)
    }

    @Test("Minutes and token dollars are one monthly cost")
    func tokenDollars() throws {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "live", seconds: 600, month: "2026-12")
        meter.recordTokens(sessionID: "local", dollars: 0.25, month: "2026-12")
        // Each request adds; it is no running total like the seconds.
        meter.recordTokens(sessionID: "local", dollars: 0.25, month: "2026-12")
        meter.recordTokens(sessionID: "local", dollars: .nan, month: "2026-12")
        meter.recordTokens(sessionID: "local", dollars: -1, month: "2026-12")
        #expect(abs(meter.monthlyCost(month: "2026-12") - 1) < 0.000_1)
        #expect(meter.monthlySeconds(month: "2026-12") == 600)
        meter.finish(sessionID: "live")
        meter.finish(sessionID: "local")
        meter.finish(sessionID: "local")
        #expect(abs(meter.monthlyTokenDollars(month: "2026-12") - 0.5) < 0.000_1)
        #expect(!meter.allowsNewSession(cap: 1, month: "2026-12"))
        #expect(meter.allowsNewSession(cap: 1.1, month: "2026-12"))
        #expect(meter.monthlyCost(month: "2027-01") == 0)
        let decoded = try JSONDecoder().decode(
            VoiceCostMeter.self, from: JSONEncoder().encode(meter))
        #expect(decoded == meter)
    }

    @Test("Data from a Rafu with minutes only still decodes")
    func oldData() throws {
        let old = #"{"totals":{"2026-12":120},"open":{"a":{"month":"2026-12","seconds":60}}}"#
        var meter = try JSONDecoder().decode(VoiceCostMeter.self, from: Data(old.utf8))
        #expect(meter.monthlySeconds(month: "2026-12") == 180)
        #expect(abs(meter.monthlyCost(month: "2026-12") - 0.15) < 0.000_1)
        meter.recordTokens(sessionID: "a", dollars: 0.1, month: "2026-12")
        meter.finish(sessionID: "a")
        #expect(abs(meter.monthlyCost(month: "2026-12") - 0.25) < 0.000_1)
    }

    @Test("The price of the measured mix is the measured cost")
    func price() throws {
        let terra = try #require(VoiceTextPrice.price(for: "gpt-6.1-terra"))
        #expect(
            abs(terra.dollars(input: 580_617, cached: 571_149, output: 1_123) - 0.043_640)
                < 0.000_01)
        #expect(VoiceTextPrice.price(for: "gpt-6.1-terra-2026-12-01") == .terra)
        #expect(VoiceTextPrice.price(for: "gpt-6-luna") == nil)
        // Recorded on 2026-12-31. A token that OpenAI writes to its cache has its own
        // price in place of the normal one.
        #expect(
            abs(
                terra.dollars(input: 8_601, cached: 0, written: 8_598, output: 20)
                    - (3 * 1 + 8_598 * 1.25 + 20 * 5) / 1_000_000) < 0.000_000_1)
        #expect(terra.dollars(input: 10, cached: 4, written: 99, output: 0) == 7.7 / 1_000_000)
        // Cached tokens can never be more than the input.
        #expect(terra.dollars(input: 10, cached: 99, output: -4) == 10 * 0.05 / 1_000_000)
    }

    @Test("Many open sessions are folded, not lost")
    func folding() {
        var meter = VoiceCostMeter()
        for index in 0..<40 {
            meter.recordUsage(sessionID: "s\(index)", seconds: 10, month: "2026-11")
        }
        #expect(meter.monthlySeconds(month: "2026-11") == 400)
    }

    @Test("Month keys are year and month")
    func monthKey() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_793_000_000)
        #expect(VoiceCostMeter.monthKey(for: date, calendar: calendar) == "2026-10")
    }
}
