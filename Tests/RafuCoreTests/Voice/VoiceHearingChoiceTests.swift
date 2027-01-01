import Testing

@testable import RafuCore

@Suite("The recognition of the local engine")
struct VoiceHearingChoiceTests {
    @Test("Nemotron hears when it is installed, unless the user selected Apple")
    func listener() {
        for isInstalled in [false, true] {
            #expect(VoiceHearingChoice.apple.listener(isNemotronInstalled: isInstalled) == .apple)
        }
        for choice in [VoiceHearingChoice.automatic, .nemotron] {
            #expect(choice.listener(isNemotronInstalled: true) == .nemotron)
            #expect(choice.listener(isNemotronInstalled: false) == .apple)
        }
    }

    @Test("The saved words are fixed, and an unknown one is automatic")
    func saved() {
        #expect(VoiceHearingChoice(saved: nil) == .automatic)
        #expect(VoiceHearingChoice(saved: "whisper") == .automatic)
        #expect(VoiceHearingChoice(saved: "nemotron") == .nemotron)
        #expect(VoiceHearingChoice(saved: "apple") == .apple)
    }
}

/// A recognition that gives its text only for whole chunks of 1,120 ms.
@Suite("Voice text turns with text in steps")
struct VoiceTextTurnSteppedTests {
    private typealias Bench = VoiceTextTurnBench
    private static let steps = Duration.milliseconds(1_120)

    @Test("Only the loudness ends the turn; a late change of the text does not")
    func pause() {
        func end(_ text: String, isStepped: Bool) -> Duration? {
            VoiceTextPause.end(
                lastLoud: .seconds(2), textChanged: .seconds(3), text: text, joins: 0,
                isStepped: isStepped)
        }
        #expect(end("Open the board", isStepped: false) == .milliseconds(3_600))
        #expect(end("Open the board", isStepped: true) == .milliseconds(2_600))
        #expect(end("Tell Codex to", isStepped: true) == .milliseconds(3_200))
        #expect(end("", isStepped: true) == nil)
    }

    @Test("The request starts 600 ms after the last loud frame, with every word")
    func wholeRequest() throws {
        var bench = Bench()
        bench.textSteps = Self.steps
        let end = bench.say("Rename the first note to Ideas please", at: .milliseconds(100))
        bench.microphone(.latched)
        bench.run(until: .seconds(6))
        #expect(bench.requestItems == [[.user("Rename the first note to Ideas please")]])
        let asked = try #require(
            bench.log.first { if case .request = $0.effect { true } else { false } }?.at)
        #expect(asked <= end + .milliseconds(680), "\(asked)")
    }

    @Test("A pause and more words stay one request with one tool", arguments: [350, 650, 1_050])
    func goesOn(gap: Int) {
        var bench = Bench()
        bench.textSteps = Self.steps
        bench.answer = { request in
            // Only a pause of more than 600 ms makes a first request that is dropped.
            request < (gap > 600 ? 2 : 1)
                ? Bench.call("ensemble_edit", id: "call_\(request)") : Bench.text("Done.")
        }
        let pause = bench.say("Rename the first note please", at: .milliseconds(100))
        bench.say("to Ideas", at: pause + .milliseconds(gap))
        bench.microphone(.latched)
        bench.run(until: .seconds(12))
        #expect(bench.requestItems.contains([.user("Rename the first note please to Ideas")]))
        #expect(bench.calls.count == 1)
    }

    @Test("A held key asks right after the release, also for a word shorter than a step")
    func shortWord() {
        var bench = Bench()
        bench.textSteps = Self.steps
        let end = bench.say("Stop", at: .milliseconds(100))
        bench.microphone(.held)
        bench.run(until: end + .milliseconds(20))
        bench.microphone(.off)
        bench.run(until: .seconds(2))
        #expect(bench.requestItems == [[.user("Stop")]])
    }

    /// Rafu starts to speak while a sound is open that has no word until now.
    private static func soundWithNoWord(isStepped: Bool) -> (
        machine: VoiceTextTurnMachine, effects: [VoiceTextTurnMachine.Effect]
    ) {
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.latched), at: .zero)
        for index in 1...140 {
            _ = machine.handle(.frame(isLoud: true), at: .milliseconds(20 * index))
        }
        _ = machine.handle(.hearing(utterance: 1, isStepped: isStepped), at: .milliseconds(2_810))
        let effects = machine.handle(.commentary("Codex finished"), at: .milliseconds(2_820))
        return (machine, effects)
    }

    @Test("A sound with no word gives its final text before Rafu forgets it")
    func lateWord() {
        #expect(Self.soundWithNoWord(isStepped: false).effects.contains(.dropHearing(utterance: 1)))
        var (machine, effects) = Self.soundWithNoWord(isStepped: true)
        #expect(effects.contains(.finishHearing(utterance: 1)))
        #expect(!effects.contains(.dropHearing(utterance: 1)))
        #expect(effects.contains { if case .speak = $0 { true } else { false } })
        // There was a word in the last step: Rafu stops and asks.
        effects = machine.handle(.final(utterance: 1, VoiceHeard("Wait")), at: .milliseconds(2_840))
        #expect(effects.contains(.stopSpeaking))
        #expect(
            effects.contains {
                if case .request(_, let items) = $0 { items.last == .user("Wait") } else { false }
            })
        // There was none: only the numbers of it.
        machine = Self.soundWithNoWord(isStepped: true).machine
        effects = machine.handle(.final(utterance: 1, VoiceHeard("")), at: .milliseconds(2_840))
        #expect(effects.count == 1)
        guard case .emit(.hearingFacts(let facts)) = effects.first else {
            Issue.record("no numbers")
            return
        }
        #expect(facts.decision == .noText && !facts.isBargeIn && facts.loudMS == 2_800)
    }

    @Test("Back to Apple speech in an utterance: a change of the text counts again")
    func changesBack() {
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.latched), at: .zero)
        for index in 1...10 {
            _ = machine.handle(.frame(isLoud: true), at: .milliseconds(20 * index))
        }
        _ = machine.handle(.hearing(utterance: 1, isStepped: true), at: .milliseconds(200))
        _ = machine.handle(.partial(utterance: 1, text: "Open"), at: .milliseconds(600))
        #expect(machine.nextDeadline == .milliseconds(800))
        _ = machine.handle(.hearing(utterance: 1, isStepped: false), at: .milliseconds(610))
        #expect(machine.nextDeadline == .milliseconds(1_200))
    }
}
