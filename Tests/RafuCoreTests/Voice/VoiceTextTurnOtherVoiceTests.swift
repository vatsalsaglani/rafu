import Foundation
import Testing

@testable import RafuCore

/// A second voice in the room: a TV, or people. The user is at level 8,000; the
/// other voice at 800 is 20 dB below, and at 2,530 it is 10 dB below.
@Suite("Turns of the local engine with another voice in the room")
struct VoiceTextTurnOtherVoiceTests {
    private typealias Bench = VoiceTextTurnBench

    private static let user = 8_000
    private static let near = 2_530
    private static let far = 800

    /// A latched bench with the text steps of Nemotron.
    private static func room(_ answer: String = "Hello there.") -> Bench {
        var bench = Bench()
        bench.machine.stopsByVoice = true
        bench.textSteps = .milliseconds(1_120)
        bench.recognizer = .both
        bench.answer = { _ in Bench.text(answer) }
        bench.microphone(.latched)
        return bench
    }

    /// One utterance of each level. Returns the level of the user after it.
    private static func learned(_ levels: Int...) -> Int {
        var bench = room("Yes.")
        for (index, level) in levels.enumerated() {
            bench.say("Show the board", at: .seconds(5 * index), level: level)
        }
        bench.run(until: .seconds(5 * levels.count))
        #expect(bench.requestItems.count == levels.count)
        return bench.machine.userLevel
    }

    @Test(
        "A quiet TV after \"Hey\": one request, one answer, and no delay",
        arguments: [Duration.milliseconds(1_120), nil])
    func quietVoiceAfter(steps: Duration?) throws {
        var alone = Self.room()
        var bench = Self.room()
        bench.textSteps = steps
        alone.textSteps = steps
        let end = alone.say("Hey", at: .seconds(1), level: Self.user)
        bench.say("Hey", at: .seconds(1), level: Self.user)
        bench.talk(from: end + .milliseconds(300), to: .seconds(16), level: Self.far)
        alone.run(until: .seconds(16))
        bench.run(until: .seconds(16))
        #expect(bench.requestItems.count == 1 && bench.cancelledRequests == 0)
        #expect(bench.hearings == 1)
        #expect(bench.said.map(\.text) == ["Hello there."])
        #expect(try #require(bench.said.first).at <= #require(alone.said.first).at)
        #expect(bench.count(.stopSpeaking) == 0 && bench.count(.holdSpeaking) == 0)
    }

    @Test("A quiet TV from before the first word of the user does not hold the turn open")
    func quietVoiceBefore() throws {
        var bench = Self.room()
        bench.talk(from: .milliseconds(200), to: .seconds(3), level: Self.far)
        bench.say("Hey", at: .seconds(3), level: Self.user)
        bench.talk(from: .milliseconds(3_300), to: .seconds(20), level: Self.far)
        bench.run(until: .seconds(12))
        let end = try #require(
            bench.log.first { if case .finishHearing = $0.effect { true } else { false } })
        #expect(end.at == .milliseconds(3_900))
        #expect(bench.requestItems.count == 1 && bench.cancelledRequests == 0)
        #expect(bench.said.map(\.text) == ["Hello there."])
        #expect(bench.machine.userLevel == Self.user)
    }

    @Test("The user who goes on after the commit point still gets a new request")
    func userGoesOn() {
        var bench = Self.room()
        bench.say("Hey", at: .seconds(1), level: Self.user)
        bench.talk(from: .milliseconds(1_600), to: .seconds(20), level: Self.far)
        bench.answer = { _ in
            [(.seconds(3), .textDelta("Hello there.")), (.seconds(3), .completed(Bench.usage))]
        }
        bench.say("Show me Terra", at: .milliseconds(3_100), level: Self.user)
        bench.run(until: .seconds(12))
        #expect(bench.cancelledRequests == 1 && bench.requestItems.count == 2)
        #expect(bench.said.map(\.text) == ["Hello there."])
    }

    @Test("A request that is 10 dB softer is heard when Rafu is quiet")
    func softRequest() {
        var bench = Self.room()
        bench.say("Hey", at: .seconds(1), level: Self.user)
        bench.say("Show me Terra", at: .seconds(6), level: Self.near)
        bench.run(until: .seconds(12))
        #expect(bench.requestItems.count == 2 && bench.lastWords == "Show me Terra")
    }

    @Test("The level goes up at once and down by a quarter; the key sets it")
    func level() {
        #expect(Self.learned(4_000, 8_000) == 8_000)
        #expect(Self.learned(8_000, 4_000) == 7_000)
        // One loud click is no voice.
        var bench = Self.room()
        bench.say("Show the board", at: .seconds(1), level: 4_000)
        bench.words.append(
            .init(text: "", start: .milliseconds(1_400), end: .milliseconds(1_420), level: 30_000))
        bench.run(until: .seconds(5))
        #expect(bench.machine.userLevel < 10_000)
        bench.say("Hey", at: .seconds(6), level: Self.user)
        bench.run(until: .seconds(10))
        bench.microphone(.held)
        bench.say("Stop Codex", at: .seconds(10), level: 1_500)
        bench.run(until: .seconds(11))
        bench.microphone(.off)
        bench.run(until: .seconds(12))
        #expect(bench.machine.userLevel == 1_500)
    }

    @Test("A quiet TV that makes the first request lifts nothing for the user")
    func requestOfQuietVoice() {
        var bench = Self.room()
        bench.say("The news of today", at: .seconds(1), level: Self.far)
        bench.run(until: .seconds(6))
        #expect(bench.machine.userLevel == Self.far)
        #expect(Double(bench.machine.gate) < VoiceAudioFormat.localSpeechRMS)
    }

    /// A TV at 12,000 makes a request while the user is silent.
    private static func afterLoudVoice() -> Bench {
        var bench = room("Yes.")
        bench.say("The news of today", at: .seconds(1), level: 12_000)
        bench.run(until: .seconds(8))
        #expect(bench.requestItems.count == 1 && bench.machine.userLevel == 12_000)
        return bench
    }

    @Test("After a request of a loud TV the user is heard, and the level comes back")
    func requestOfLoudVoice() {
        var bench = Self.afterLoudVoice()
        for index in 0..<3 {
            bench.say("Show me Terra", at: .seconds(10 + 6 * index), level: 4_000)
        }
        bench.run(until: .seconds(28))
        #expect(bench.requestItems.count == 4 && bench.said.count == 4)
        // 12,000, then 10,000, 8,500 and 7,375.
        #expect(bench.machine.userLevel == 7_375)
    }

    @Test("A user more than 14 dB below a loud TV is not heard until the key sets the level")
    func farBelowLoudVoice() {
        var bench = Self.afterLoudVoice()
        bench.say("Show me Terra", at: .seconds(10), level: 2_000)
        bench.run(until: .seconds(16))
        #expect(bench.requestItems.count == 1)
        bench.microphone(.held)
        bench.say("Show me Terra", at: .seconds(16), level: 2_000)
        bench.run(until: .seconds(17))
        bench.microphone(.off)
        bench.run(until: .seconds(21))
        bench.microphone(.latched)
        bench.say("Hey", at: .seconds(22), level: 2_000)
        bench.run(until: .seconds(28))
        #expect(bench.requestItems.count == 3 && bench.machine.userLevel == 2_000)
    }

    @Test("The numbers: each utterance with words, and quiet sound one time in 5 s")
    func numbers() throws {
        var bench = Self.room()
        bench.say("Hey", at: .seconds(1), level: Self.user)
        bench.run(until: .seconds(5))
        let heard = try #require(bench.facts.first)
        #expect(bench.facts.count == 1 && heard.decision == .heard && !heard.isBargeIn)
        #expect(heard.level == Self.user && heard.maxRMS == Self.user)
        #expect(heard.userLevel == Self.user && heard.gate == 1_600 && heard.words == 1)
        bench.talk(from: .seconds(5), to: .seconds(17), level: Self.far)
        bench.run(until: .seconds(17))
        let quiet = bench.facts.dropFirst()
        #expect(quiet.count == 3 && quiet.allSatisfy { $0.decision == .quietSound })
        #expect(quiet.allSatisfy { $0.level == Self.far && $0.loudMS == 1_000 })
    }
}
