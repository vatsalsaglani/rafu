import Foundation
import Testing

@testable import RafuCore

@Suite("The small sounds in the wait")
struct VoiceFillTests {
    private typealias Bench = VoiceTextTurnBench

    private static let fills = [
        VoiceFill(id: "breath", kind: .thinking, file: "breath"),
        VoiceFill(id: "hmm", kind: .thinking, file: "hmm", texts: ["hmm", "mm"]),
        VoiceFill(id: "okay", kind: .tool, file: "okay", texts: ["okay"], soundsLikeYes: true),
        VoiceFill(id: "see", kind: .tool, file: "see", texts: ["let me see"]),
        VoiceFill(id: "check", kind: .tool, file: "check", texts: ["let me check"]),
    ]

    /// The model needs `seconds` for the first word.
    private static func slow(
        _ seconds: Double, _ text: String = "Two notes."
    ) -> [(after: Duration, event: VoiceResponsesEvent)] {
        [
            (.seconds(seconds), .textDelta(text)),
            (.seconds(seconds + 0.02), .completed(Bench.usage)),
        ]
    }

    private static func bench(stopsByVoice: Bool = true) -> Bench {
        var bench = Bench()
        bench.machine.fills = fills
        bench.machine.stopsByVoice = stopsByVoice
        bench.machine.turnsWithoutFills = 0
        bench.answer = { _ in slow(3) }
        return bench
    }

    /// A request with the key, which ends at `start` + 1 s. Returns the commit
    /// point.
    @discardableResult
    private static func hold(_ bench: inout Bench, at start: Duration = .zero) -> Duration {
        bench.run(until: start)
        bench.microphone(.held)
        bench.say("How many notes", at: start)
        bench.run(until: start + .seconds(1))
        bench.microphone(.off)
        return start + .seconds(1) + Bench.finalDelay
    }

    @Test("Thinking: 1.5 s after the commit point, one time, and not when a word is there")
    func thinking() {
        var bench = Self.bench()
        var commit = Self.hold(&bench)
        bench.run(until: .seconds(8))
        #expect(bench.filled.map(\.at) == [commit + .milliseconds(1_500)])
        #expect(bench.said.map(\.text) == ["Two notes."])
        // No caption, no history and no end of the turn by it.
        #expect(
            bench.emitted.filter {
                if case .outputTranscriptDelta = $0 { true } else { false }
            }.count == 1)
        for (delay, count) in [(1.48, 0), (1.52, 1)] {
            bench = Self.bench()
            bench.answer = { _ in Self.slow(delay) }
            Self.hold(&bench)
            bench.run(until: .seconds(6))
            #expect(bench.filled.count == count)
        }
        // With a latched microphone: 1.6 s after the last sound of the user.
        bench = Self.bench()
        commit = bench.say("How many notes", at: .milliseconds(100)) + .milliseconds(1_200)
        bench.microphone(.latched)
        bench.run(until: .seconds(8))
        #expect(bench.filled.map(\.at) == [commit + .milliseconds(1_500)])
    }

    @Test("Not in two turns that follow each other, and never the same sound two times")
    func howOften() {
        var bench = Self.bench()
        for turn in 0..<5 { Self.hold(&bench, at: .seconds(turn * 8)) }
        bench.run(until: .seconds(40))
        #expect(bench.filled.map(\.id) == ["breath", "hmm", "breath"])
        #expect(bench.filled.map { Int($0.at / .seconds(8)) } == [0, 2, 4])
    }

    @Test("No sound in the first turn of a session, and no thinking after a word or two")
    func start() {
        var bench = Self.bench()
        bench.machine.turnsWithoutFills = 1
        for turn in 0..<2 { Self.hold(&bench, at: .seconds(turn * 8)) }
        bench.run(until: .seconds(16))
        #expect(bench.filled.map { Int($0.at / .seconds(8)) } == [1])
        bench = Self.bench()
        bench.machine.turnsWithoutFills = 1
        bench.answer = {
            $0 % 2 == 1 ? Bench.call("ensemble_describe", id: "call_\($0)") : Bench.text("Done.")
        }
        for turn in 0..<2 { Self.hold(&bench, at: .seconds(turn * 8)) }
        bench.run(until: .seconds(16))
        #expect(bench.filled.map { Int($0.at / .seconds(8)) } == [1] && bench.said.count == 2)
        for text in ["Hey", "Good morning"] {
            bench = Self.bench()
            bench.microphone(.held)
            bench.say(text, at: .zero)
            bench.run(until: .seconds(1))
            bench.microphone(.off)
            bench.run(until: .seconds(8))
            #expect(bench.filled.isEmpty && bench.said.count == 1)
        }
    }

    @Test("Tool: 150 ms after the first call of a turn, when Rafu said nothing yet")
    func tool() {
        var bench = Self.bench()
        bench.answer = {
            $0 < 2 ? Bench.call("ensemble_describe", id: "call_\($0)") : Bench.text("Done.")
        }
        let commit = Self.hold(&bench)
        bench.run(until: .seconds(8))
        // Only the first call has one.
        #expect(bench.filled.map(\.at) == [commit + .milliseconds(1_170)])
        #expect(bench.filled.map(\.id) == ["okay"])
        #expect(bench.said.map(\.text) == ["Done."])

        bench = Self.bench()
        bench.answer = {
            $0 == 0
                ? [
                    (.milliseconds(300), .textDelta("I look. ")),
                    (
                        .milliseconds(320),
                        .call(callID: "a", name: "view_zoom", argumentsJSON: "{}")
                    ),
                    (.milliseconds(340), .completed(Bench.usage)),
                ] : Self.slow(3)
        }
        Self.hold(&bench)
        bench.run(until: .seconds(9))
        #expect(bench.filled.isEmpty)
    }

    @Test("Okay never follows a question, and it is not near a Confirm card")
    func okay() {
        func answer(_ text: String) -> (Int) -> [(after: Duration, event: VoiceResponsesEvent)] {
            { request in
                request == 1
                    ? Bench.call("ensemble_describe", id: "call_\(request)") : Bench.text(text)
            }
        }
        for (text, id) in [("Shall I stop it?", "see"), ("I stopped it.", "okay")] {
            var bench = Self.bench()
            bench.answer = answer(text)
            Self.hold(&bench)
            Self.hold(&bench, at: .seconds(6))
            bench.run(until: .seconds(14))
            #expect(bench.filled.last?.id == id)
        }
        // A card in the turn before.
        var bench = Self.bench()
        bench.answer = answer("It is done.")
        Self.hold(&bench)
        bench.run(until: .milliseconds(1_500))
        bench.send(.confirmCard(isWaiting: true))
        bench.send(.confirmCard(isWaiting: false))
        Self.hold(&bench, at: .seconds(6))
        bench.run(until: .seconds(14))
        #expect(bench.filled.last?.id == "see")
    }

    @Test("Never: a card, half duplex, a held key, the user, an update, Stop Speaking, no sounds")
    func never() {
        typealias Change = (name: String, apply: (inout Bench) -> Void)
        let changes: [Change] = [
            ("card", { $0.send(.confirmCard(isWaiting: true)) }),
            (
                "half duplex",
                {
                    $0.machine.stopsByVoice = false
                    $0.microphone(.latched)
                }
            ),
            ("held key", { $0.microphone(.held) }),
            ("stop", { $0.send(.interrupt) }),
            ("switch off", { $0.machine.fills = [] }),
            (
                "stop while a card waits",
                {
                    $0.send(.confirmCard(isWaiting: true))
                    $0.send(.interrupt)
                    $0.send(.confirmCard(isWaiting: false))
                }
            ),
            (
                "a loud sound",
                {
                    $0.noises = [.milliseconds(1_200)..<Duration.seconds(4)]
                    $0.microphone(.latched)
                }
            ),
        ]
        for change in changes {
            var bench = Self.bench()
            bench.answer = { _ in Self.slow(2.5) }
            Self.hold(&bench)
            bench.run(until: .milliseconds(1_200))
            change.apply(&bench)
            bench.run(until: .milliseconds(3_500))
            #expect(bench.filled.isEmpty, "\(change.name)")
        }
        var bench = Self.bench()
        bench.send(.commentary("Codex finished."))
        bench.run(until: .seconds(3))
        #expect(bench.filled.isEmpty && bench.said.count == 1)
        // With the microphone off, half duplex is no problem.
        bench = Self.bench(stopsByVoice: false)
        Self.hold(&bench)
        bench.run(until: .seconds(3))
        #expect(bench.filled.count == 1)
    }

    @Test("A card or an open microphone ends the sound, and a yes directly after it is too early")
    func dropped() {
        var bench = Self.bench()
        Self.hold(&bench)
        bench.run(until: .milliseconds(2_700))
        bench.send(.confirmCard(isWaiting: true))
        #expect(bench.count(.dropFills(isFlushed: false)) == 1)
        bench.microphone(.latched)
        bench.say("yes", at: .milliseconds(2_800))
        bench.run(until: .seconds(6))
        #expect(bench.calls.isEmpty && bench.errors == ["answer_card"])
        bench = Self.bench(stopsByVoice: false)
        Self.hold(&bench)
        bench.run(until: .milliseconds(2_700))
        bench.microphone(.latched)
        #expect(bench.count(.dropFills(isFlushed: false)) == 1)
    }

    /// The sound plays from 3.7 s: a latched request and the wait.
    private static func filling() -> Bench {
        var bench = bench()
        bench.machine.fills = [fills[1]]
        bench.say("How many notes", at: .milliseconds(100))
        bench.microphone(.latched)
        bench.run(until: .milliseconds(3_750))
        return bench
    }

    @Test("The user talks over the sound: it ends at once, with no hold and a new request")
    func userTalks() throws {
        var bench = Self.filling()
        #expect(bench.filled.map(\.at) == [.milliseconds(3_700)])
        bench.say("Stop", at: .milliseconds(3_760))
        bench.run(until: .seconds(7))
        #expect(bench.first(.dropFills(isFlushed: true)) == .milliseconds(3_960))
        #expect(bench.count(.holdSpeaking) == 0)
        let facts = try #require(bench.facts.first)
        #expect(facts.decision == .fillDropped && facts.isBargeIn && facts.loudMS == 200)
        // Nothing of an answer was heard, so there is no note.
        #expect(bench.requestItems.last == [.user("How many notes"), .user("Stop")])
    }

    @Test("The sound as echo is no word of the user, and the answer does not wait long")
    func echo() {
        for text in ["hmm", "mm"] {
            var bench = Self.filling()
            bench.words.append(
                .init(text: text, start: .milliseconds(3_760), end: .milliseconds(4_160)))
            bench.run(until: .seconds(8))
            #expect(bench.requestItems.count == 1)
            #expect(bench.facts.map(\.decision) == [.fillDropped, .ownVoice])
            // The answer comes at the same instant as with no echo.
            var quiet = Self.filling()
            quiet.run(until: .seconds(8))
            #expect(bench.said.map(\.at) == quiet.said.map(\.at) && quiet.said.count == 1)
        }
    }

    @Test("At most 24 sounds in a session")
    func limit() {
        var picker = VoiceFillPicker(fills: Self.fills)
        var ids: [String] = []
        while let fill = picker.next(.tool, mayAnswer: true) { ids.append(fill.id) }
        #expect(ids.count == 24 && ids.prefix(4) == ["okay", "see", "check", "okay"])
        picker = VoiceFillPicker(fills: [Self.fills[1]])
        #expect(picker.next(.thinking, mayAnswer: true) != nil)
        #expect(picker.next(.thinking, mayAnswer: true) == nil && picker.count == 1)
    }
}
