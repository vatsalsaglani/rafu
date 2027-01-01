import Foundation
import Testing

@testable import RafuCore

@Suite("Voice text turns")
struct VoiceTextTurnMachineTests {
    private typealias Bench = VoiceTextTurnBench

    /// One tool call for the whole request, then a short answer.
    private static func toolThenText(_ request: Int) -> [(
        after: Duration, event: VoiceResponsesEvent
    )] {
        request == 0 ? Bench.call("terminal_send", id: "call_1") : Bench.text("Codex runs them.")
    }

    private static let gaps = [200, 350, 450, 550, 650, 750, 850, 1_050]

    // MARK: Pause, join and commit

    @Test("A pause after an open word never splits the request", arguments: gaps)
    func gapAfterOpenWord(gap: Int) throws {
        var bench = Bench()
        bench.answer = Self.toolThenText
        let pause = bench.say("Tell Codex to", at: .milliseconds(100))
        let end = bench.say("run the tests", at: pause + .milliseconds(gap))
        bench.microphone(.latched)
        bench.run(until: .seconds(12))
        #expect(bench.requestItems.first == [.user("Tell Codex to run the tests")])
        #expect(bench.requestItems.count == 2)
        #expect(bench.cancelledRequests == 0)
        let call = try #require(bench.calls.first)
        #expect(bench.calls.count == 1)
        #expect(call.at >= end + VoiceTextTurnMachine.commitWait)
        #expect(bench.said.map(\.text) == ["Codex runs them."])
        #expect(bench.machine.phase == .quiet)
    }

    @Test("A request that goes on before the commit point runs one tool, not two", arguments: gaps)
    func gapAfterWholeRequest(gap: Int) throws {
        var bench = Bench()
        // Each request that is not cancelled would run its tool.
        bench.answer = { request in
            request < 2 ? Bench.call("ensemble_edit", id: "call_\(request)") : Bench.text("Done.")
        }
        let pause = bench.say("Rename the first note please", at: .milliseconds(100))
        let end = bench.say("Ideas", at: pause + .milliseconds(gap))
        bench.microphone(.latched)
        bench.run(until: .seconds(12))
        let whole: [VoiceTextItem] = [.user("Rename the first note please Ideas")]
        #expect(bench.requestItems.contains(whole))
        // The text is complete 300 ms after the last word, and 600 ms later the
        // pause splits the request. The join repairs it.
        let isSplit = gap > 900
        #expect(
            bench.requestItems.first == (isSplit ? [.user("Rename the first note please")] : whole))
        // The first answer was complete before the new words came: it is held,
        // and the join drops it.
        #expect(bench.cancelledRequests == 0)
        let beforeEnd = bench.calls.filter { $0.at < end + VoiceTextTurnMachine.commitWait }
        #expect(beforeEnd.isEmpty)
        #expect(!bench.calls.contains { $0.at < pause + .milliseconds(gap) })
        // Only the request with all the words ran.
        let ran = bench.emitted.compactMap { event -> String? in
            if case .functionCall(let id, _, _) = event { id } else { nil }
        }
        #expect(ran.first == (isSplit ? "call_1" : "call_0"))
        #expect(isSplit ? ran == ["call_1"] : ran.first == "call_0")
    }

    @Test("Words after the commit point are a new turn; the tool that ran stays")
    func afterCommit() throws {
        var bench = Bench()
        bench.toolTime = .seconds(3)
        bench.answer = { $0 == 0 ? Bench.call("node_create", id: "call_1") : Bench.text("Yes.") }
        let end = bench.say("Add a note", at: .milliseconds(100))
        bench.say("Is Codex busy", at: end + .milliseconds(1_900))
        bench.microphone(.latched)
        bench.run(until: .seconds(5))
        #expect(bench.calls.map(\.name) == ["node_create"])
        #expect(bench.count(.emit(.outputCleared)) == 1)
        // The call has no result yet, so the new request says that it runs.
        let second = try #require(bench.requestItems.last)
        #expect(
            second == [
                .user("Add a note"),
                .call(callID: "call_1", name: "node_create", argumentsJSON: "{}"),
                .output(callID: "call_1", output: VoiceTextHistory.stillRuns),
                .user("Is Codex busy"),
            ])
        bench.run(until: .seconds(10))
        bench.say("Thanks a lot", at: .milliseconds(10_100))
        bench.run(until: .seconds(13))
        #expect(
            bench.requestItems.last == [
                .user("Add a note"),
                .call(callID: "call_1", name: "node_create", argumentsJSON: "{}"),
                .output(callID: "call_1", output: #"{"status":"ok"}"#),
                .user("Is Codex busy"), .assistant("Yes."), .user("Thanks a lot"),
            ])
    }

    @Test("After two joins the pause becomes long")
    func longPauseAfterJoins() {
        #expect(VoiceTextPause.wait(after: "open the board", joins: 0) == .milliseconds(600))
        #expect(VoiceTextPause.wait(after: "open the board", joins: 1) == .milliseconds(600))
        #expect(VoiceTextPause.wait(after: "open the board", joins: 2) == .milliseconds(1_200))
        #expect(VoiceTextPause.wait(after: "Tell Codex TO…", joins: 0) == .milliseconds(1_200))
        #expect(
            VoiceTextPause.end(lastLoud: .zero, textChanged: .zero, text: " … ", joins: 0) == nil)
        #expect(
            VoiceTextPause.end(
                lastLoud: .seconds(1), textChanged: .seconds(2), text: "open", joins: 0)
                == .milliseconds(2_600))
    }

    @Test("Key release: one utterance, no pause rule, no wait for the commit point")
    func keyRelease() throws {
        var bench = Bench()
        bench.answer = Self.toolThenText
        bench.microphone(.held)
        #expect(bench.machine.phase == .hearing)
        let pause = bench.say("Tell Codex please", at: .milliseconds(100))
        let end = bench.say("run it", at: pause + .seconds(2))
        bench.run(until: end + .milliseconds(100))
        #expect(bench.requestItems.isEmpty)
        bench.microphone(.off)
        bench.run(until: .seconds(8))
        #expect(bench.requestItems.first == [.user("Tell Codex please run it")])
        #expect(bench.count(.startHearing(utterance: 1, earlier: .zero)) == 1)
        let released = end + .milliseconds(100)
        let requested = released + Bench.finalDelay
        #expect(try #require(bench.calls.first).at == requested + .milliseconds(1_020))
    }

    @Test("A held key with no word gives a tip and no request")
    func noWords() {
        var bench = Bench()
        bench.noises = [.milliseconds(100)..<Duration.milliseconds(400)]
        bench.microphone(.held)
        bench.run(until: .milliseconds(700))
        bench.microphone(.off)
        bench.run(until: .seconds(3))
        #expect(bench.errors == ["no_words"])
        #expect(bench.requestItems.isEmpty)
        #expect(bench.machine.phase == .quiet)
    }

    @Test("A held key that becomes latched ends with the pause rule")
    func heldThenLatched() {
        var bench = Bench()
        bench.answer = { _ in Bench.text("Hello.") }
        bench.microphone(.held)
        let end = bench.say("Stay with me", at: .milliseconds(100))
        bench.run(until: .milliseconds(500))
        bench.microphone(.latched)
        bench.run(until: end + .milliseconds(2_000))
        #expect(bench.requestItems == [[.user("Stay with me")]])
        #expect(
            bench.log.filter { if case .startHearing = $0.effect { true } else { false } }.count
                == 1)
    }

    @Test("The recognition gets the 400 ms before the loud frames")
    func earlierFrames() throws {
        var bench = Bench()
        bench.say("Open the board", at: .seconds(1))
        bench.microphone(.latched)
        bench.run(until: .seconds(2))
        let start = try #require(
            bench.first(.startHearing(utterance: 1, earlier: .milliseconds(400))))
        #expect(start <= .milliseconds(1_080))
    }

    @Test("A cough starts no request, and it cancels none")
    func cough() {
        var bench = Bench()
        bench.answer = { _ in Bench.text("Two notes.") }
        bench.noises = [.milliseconds(200)..<Duration.milliseconds(500)]
        bench.microphone(.latched)
        bench.run(until: .seconds(4))
        #expect(bench.requestItems.isEmpty)
        #expect(bench.machine.phase == .quiet)
        // One more in the wait for the commit point.
        let end = bench.say("How many notes", at: .seconds(4))
        bench.noises.append(end + .milliseconds(1_000)..<end + .milliseconds(1_150))
        bench.run(until: .seconds(12))
        #expect(bench.requestItems == [[.user("How many notes")]])
        #expect(bench.cancelledRequests == 0)
        #expect(bench.said.map(\.text) == ["Two notes."])
        #expect(bench.errors.isEmpty)
    }

    @Test("A sound with no word that does not stop cannot hold an answer back for ever")
    func fan() throws {
        var bench = Bench()
        bench.answer = { _ in Bench.text("Two notes.") }
        let end = bench.say("How many notes", at: .milliseconds(100))
        bench.noises = [end + .milliseconds(1_000)..<Duration.seconds(30)]
        bench.microphone(.latched)
        bench.run(until: .seconds(8))
        #expect(bench.said.map(\.text) == ["Two notes."])
    }

    @Test("A recognition that never answers gives its last partial text")
    func lateFinal() {
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.held), at: .zero)
        _ = machine.handle(.partial(utterance: 1, text: "Fit everything"), at: .seconds(1))
        _ = machine.handle(.microphone(.off), at: .seconds(2))
        #expect(machine.nextDeadline == .seconds(5))
        let effects = machine.handle(.tick, at: .seconds(5))
        #expect(effects.first == .dropHearing(utterance: 1))
        #expect(effects.contains(.request(id: 3, items: [.user("Fit everything")])))
        // The real one comes too late.
        #expect(machine.handle(.final(utterance: 1, VoiceHeard("Fit it")), at: .seconds(6)).isEmpty)
    }

    // MARK: Tools and rounds

    @Test("Two calls in one response: the next request waits for both results")
    func twoCalls() throws {
        var bench = Bench()
        bench.toolTime = nil
        bench.answer = { request in
            guard request == 0 else { return Bench.text("Done.") }
            return [
                (.milliseconds(900), .call(callID: "a", name: "view_zoom", argumentsJSON: "{}")),
                (.milliseconds(950), .call(callID: "b", name: "voice_status", argumentsJSON: "{}")),
                (.milliseconds(990), .completed(Bench.usage)),
            ]
        }
        bench.microphone(.held)
        bench.say("Zoom in and tell me the cost", at: .zero)
        bench.run(until: .seconds(3))
        bench.microphone(.off)
        bench.run(until: .seconds(5))
        #expect(bench.calls.map(\.name) == ["view_zoom", "voice_status"])
        bench.send(.toolOutput(callID: "b", output: "B"))
        // The session repeats a result only in an error; it changes nothing.
        bench.send(.toolOutput(callID: "b", output: "again"))
        #expect(bench.requestItems.count == 1)
        bench.send(.toolOutput(callID: "a", output: "A"))
        #expect(
            bench.requestItems.last == [
                .user("Zoom in and tell me the cost"),
                .call(callID: "a", name: "view_zoom", argumentsJSON: "{}"),
                .call(callID: "b", name: "voice_status", argumentsJSON: "{}"),
                .output(callID: "b", output: "B"), .output(callID: "a", output: "A"),
            ])
    }

    @Test("Eight rounds, then one fixed sentence")
    func rounds() {
        var bench = Bench()
        bench.answer = { Bench.call("ensemble_describe", id: "call_\($0)") }
        bench.microphone(.held)
        bench.say("Do everything", at: .zero)
        bench.run(until: .seconds(1))
        bench.microphone(.off)
        bench.run(until: .seconds(40))
        #expect(bench.requestItems.count == VoiceTextTurnMachine.maximumRounds)
        #expect(bench.calls.count == VoiceTextTurnMachine.maximumRounds)
        #expect(bench.said.map(\.text) == [VoiceTextTurnMachine.roundsText])
        #expect(bench.machine.phase == .quiet)
    }

    @Test("The arguments of show_view stream after the commit point")
    func viewStream() {
        var bench = Bench()
        bench.answer = { request in
            guard request == 0 else { return Bench.text("Here it is.") }
            return [
                (.milliseconds(700), .callStarted(itemID: "fc", callID: "c", name: "show_view")),
                (.milliseconds(710), .callArgumentsDelta(itemID: "fc", delta: #"{"title":"#)),
                (.milliseconds(720), .callArgumentsDelta(itemID: "fc", delta: #""A"}"#)),
                (.milliseconds(730), .call(callID: "c", name: "show_view", argumentsJSON: "{}")),
                (.milliseconds(740), .completed(Bench.usage)),
            ]
        }
        bench.microphone(.held)
        bench.say("Show a table", at: .zero)
        bench.run(until: .seconds(1))
        bench.microphone(.off)
        bench.run(until: .seconds(2))
        let kinds = bench.emitted.map(\.kind)
        #expect(
            kinds == [
                "session.input_transcript.delta", "session.delegation.created",
                "function_call.started", "function_call.delta", "function_call.delta",
                "function_call", "local.token_usage", "response.completed",
            ])
        #expect(
            bench.emitted.contains(
                .tokenUsage(input: 1_000, cached: 900, output: 10, model: "gpt-6.1-terra")))
    }

    // MARK: Limits and problems

    @Test("Time limits: 10 s to the first event, 30 s for a round")
    func timeLimits() throws {
        for hasFirstEvent in [false, true] {
            var bench = Bench()
            bench.answer = { _ in hasFirstEvent ? [(.seconds(1), .ignored("response.created"))] : []
            }
            bench.microphone(.held)
            bench.say("Fit everything", at: .zero)
            bench.run(until: .seconds(1))
            bench.microphone(.off)
            bench.run(until: .seconds(40))
            #expect(bench.errors == ["timeout"])
            #expect(bench.cancelledRequests == 1)
            let failed = try #require(bench.first(.emit(.error(code: "timeout", message: nil))))
            #expect(failed == .seconds(1) + Bench.finalDelay + .seconds(hasFirstEvent ? 30 : 10))
            #expect(bench.machine.phase == .quiet)
        }
    }

    @Test("A problem before the commit point waits for it, and going on forgets it")
    func problemBeforeCommit() {
        var bench = Bench()
        bench.answer = {
            $0 == 0 ? [(.milliseconds(50), .failed(.serverError))] : Bench.text("Done.")
        }
        let pause = bench.say("Open the board", at: .milliseconds(100))
        bench.say("Ideas", at: pause + .milliseconds(950))
        bench.microphone(.latched)
        bench.run(until: .seconds(8))
        #expect(bench.errors.isEmpty)
        #expect(bench.requestItems.last == [.user("Open the board Ideas")])
        #expect(bench.said.map(\.text) == ["Done."])
    }

    @Test("A failed request is not in the history; the user says it again")
    func failedRequestForgotten() {
        var bench = Bench()
        bench.answer = {
            $0 == 0 ? [(.milliseconds(50), .failed(.rateLimited))] : Bench.text("Done.")
        }
        for start in [Duration.zero, .seconds(5)] {
            bench.run(until: start)
            bench.microphone(.held)
            bench.say("Fit everything", at: start)
            bench.run(until: start + .seconds(1))
            bench.microphone(.off)
        }
        bench.run(until: .seconds(10))
        #expect(bench.errors == ["rate_limited"])
        #expect(bench.requestItems == [[.user("Fit everything")], [.user("Fit everything")]])
    }

    @Test("A cut answer is spoken and says so; an empty answer is an error")
    func cutAndEmpty() {
        let cases: [([VoiceResponsesEvent], String, [String])] = [
            (
                [.textDelta("There are 12 no"), .incomplete(Bench.usage)], "answer_cut",
                ["There are 12 no"]
            ),
            ([.completed(Bench.usage)], "server_error", []),
        ]
        for (events, code, said) in cases {
            var bench = Bench()
            bench.answer = { _ in events.map { (.milliseconds(500), $0) } }
            bench.microphone(.held)
            bench.say("How many notes", at: .zero)
            bench.run(until: .seconds(1))
            bench.microphone(.off)
            bench.run(until: .seconds(6))
            #expect(bench.errors == [code])
            #expect(bench.said.map(\.text) == said)
            #expect(bench.machine.phase == .quiet)
        }
    }

    // MARK: Speech and interruption

    private static let longText =
        "The first agent is Codex and it runs the tests now. Terra waits for you."

    /// A bench that speaks `text` from about 2 s on, with the microphone latched.
    private static func speaking(_ text: String = longText, stopsByVoice: Bool) -> Bench {
        var bench = Bench()
        bench.machine.stopsByVoice = stopsByVoice
        bench.answer = { _ in Bench.text(text) }
        bench.say("Who works", at: .milliseconds(100))
        bench.microphone(.latched)
        bench.run(until: .milliseconds(3_100))
        return bench
    }

    @Test("The first piece stops at ten words; each piece is one caption")
    func sentences() {
        var bench = Self.speaking(stopsByVoice: false)
        bench.run(until: .seconds(12))
        #expect(
            bench.said.map(\.text) == [
                "The first agent is Codex and it runs the tests", "now.", "Terra waits for you.",
            ])
        let captions = bench.emitted.compactMap { event -> String? in
            if case .outputTranscriptDelta(let text, _, _) = event { text } else { nil }
        }
        #expect(captions.joined() == Self.longText)
        #expect(bench.machine.phase == .quiet)
    }

    @Test("Stop Speaking stops the voice; the history has only what the user heard")
    func interrupt() {
        var bench = Self.speaking(stopsByVoice: false)
        #expect(bench.machine.phase == .committed)
        bench.send(.interrupt)
        #expect(bench.count(.stopSpeaking) == 1)
        #expect(bench.count(.emit(.outputCleared)) == 1)
        #expect(bench.machine.phase == .quiet)
        bench.say("Go on please", at: .seconds(4))
        bench.run(until: .seconds(7))
        #expect(
            bench.requestItems.last == [
                .user("Who works"), .assistant("The first agent is Codex and it runs the tests"),
                Bench.user(
                    "Go on please", afterHearing: "The first agent is Codex and it runs the tests"),
            ])
        // Nothing to stop: nothing happens.
        var quiet = VoiceTextTurnMachine()
        #expect(quiet.handle(.interrupt, at: .seconds(1)).isEmpty)
    }

    @Test("The key stops the voice at once, before any word")
    func keyInterrupts() {
        var bench = Bench()
        bench.answer = { _ in Bench.text(Self.longText) }
        bench.microphone(.held)
        bench.say("Who works", at: .zero)
        bench.run(until: .seconds(1))
        bench.microphone(.off)
        bench.run(until: .seconds(4))
        bench.microphone(.held)
        #expect(bench.first(.stopSpeaking) == .seconds(4))
        #expect(bench.first(.emit(.outputCleared)) == .seconds(4))
        #expect(bench.machine.phase == .hearing)
    }

    @Test("With no stop by voice, a latched microphone is deaf while Rafu speaks")
    func halfDuplex() throws {
        var bench = Self.speaking(stopsByVoice: false)
        // The echo of Rafu, and words of the user.
        bench.say("stop now please", at: .milliseconds(3_100))
        bench.run(until: .seconds(12))
        #expect(bench.count(.stopSpeaking) == 0)
        #expect(bench.requestItems.count == 1)
        #expect(
            bench.log.filter { if case .startHearing = $0.effect { true } else { false } }.count
                == 1)
        // It hears again 300 ms after the last sound, and no earlier sound.
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.latched), at: .zero)
        _ = machine.handle(.commentary("Codex finished"), at: .zero)
        _ = machine.handle(.sentenceStarted(1), at: .milliseconds(100))
        _ = machine.handle(.sentenceEnded(1), at: .seconds(1))
        var starts: [(Duration, VoiceTextTurnMachine.Effect)] = []
        for time in stride(from: 1_000, to: 1_500, by: 20) {
            let now = Duration.milliseconds(time)
            starts += machine.handle(.frame(isLoud: true), at: now).map { (now, $0) }
        }
        #expect(starts.count == 1)
        #expect(starts.first?.0 == .milliseconds(1_340))
        #expect(starts.first?.1 == .startHearing(utterance: 2, earlier: .milliseconds(40)))
    }

    @Test("Stop by voice: Rafu is silent after ten loud frames, and words stop it")
    func bargeIn() throws {
        var bench = Self.speaking(stopsByVoice: true)
        bench.say("Wait show me Terra", at: .milliseconds(3_200))
        bench.answer = { _ in Bench.text("Here is Terra.") }
        bench.run(until: .seconds(10))
        // The first loud frame is at 3,220 ms.
        #expect(bench.first(.holdSpeaking) == .milliseconds(3_400))
        // The first partial text comes 1.1 s after the first sound.
        #expect(bench.first(.stopSpeaking) == .milliseconds(4_300))
        #expect(bench.count(.resumeSpeaking) == 0)
        #expect(bench.lastWords == "Wait show me Terra")
        #expect(bench.said.last?.text == "Here is Terra.")
        #expect(bench.facts.map(\.decision) == [.userWords])
        #expect(bench.facts.first?.holdAfterMS == 180)
        #expect(bench.facts.first?.decidedAfterMS == 900)
    }

    @Test("Stop by voice: a short word stops Rafu within one second, and it does not go on")
    func bargeInStop() throws {
        // No text before the end of the sound, and the final one 20 ms after it.
        var bench = Self.speaking(stopsByVoice: true)
        bench.textSteps = .seconds(3)
        bench.finalDelay = .milliseconds(20)
        bench.recognizer = .nemotron
        bench.words.append(
            .init(text: "Stop", start: .milliseconds(3_200), end: .milliseconds(3_600)))
        bench.answer = { _ in Bench.text("All right.") }
        bench.run(until: .seconds(10))
        #expect(bench.first(.holdSpeaking) == .milliseconds(3_400))
        // 500 ms after the last loud frame, and the time of the final text.
        #expect(bench.first(.stopSpeaking) == .milliseconds(4_120))
        #expect(bench.first(.emit(.outputCleared)) == .milliseconds(4_120))
        #expect(bench.count(.resumeSpeaking) == 0)
        #expect(bench.lastWords == "Stop")
        #expect(
            bench.said.map(\.text) == [
                "The first agent is Codex and it runs the tests", "now.", "Terra waits for you.",
                "All right.",
            ])
    }

    @Test("Stop by voice: after a short noise that both recognitions find empty, Rafu goes on")
    func bargeInNoise() throws {
        var bench = Self.speaking(stopsByVoice: true)
        bench.recognizer = .both
        bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(3_400)]
        bench.run(until: .seconds(14))
        #expect(bench.first(.holdSpeaking) == .milliseconds(3_380))
        // The last loud frame is at 3,380 ms.
        #expect(bench.first(.resumeSpeaking) == .milliseconds(3_880) + Bench.finalDelay)
        #expect(bench.count(.stopSpeaking) == 0 && bench.count(.emit(.outputCleared)) == 0)
        #expect(bench.requestItems.count == 1)
        #expect(bench.machine.phase == .quiet)
        let facts = try #require(bench.facts.first)
        #expect(bench.facts.count == 1 && facts.isBargeIn)
        #expect(facts.decision == .resumedNoSound && facts.recognizer == .both)
        #expect(facts.loudMS == 200 && facts.loudAfterHoldMS == 0)
        #expect(facts.decidedAfterMS == 554 && facts.words == 0)
    }

    @Test("Stop by voice: sound that goes on with no words stops Rafu, and it stays silent")
    func bargeInUnclear() throws {
        var bench = Self.speaking(stopsByVoice: true)
        bench.recognizer = .both
        bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(4_400)]
        bench.run(until: .seconds(14))
        #expect(bench.first(.stopSpeaking) == .milliseconds(4_880) + Bench.finalDelay)
        #expect(bench.count(.emit(.outputCleared)) == 1)
        #expect(bench.count(.resumeSpeaking) == 0)
        #expect(bench.requestItems.count == 1)
        #expect(bench.said.count == 3 && bench.machine.phase == .quiet)
        #expect(bench.facts.map(\.decision) == [.stoppedUnclear])
        // The limit is 300 ms after the 150 ms of the echo.
        for (end, decision) in [
            (3_840, VoiceHearingFacts.Decision.resumedNoSound), (3_860, .stoppedUnclear),
        ] {
            var bench = Self.speaking(stopsByVoice: true)
            bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(end)]
            bench.run(until: .seconds(6))
            #expect(bench.facts.map(\.decision) == [decision])
        }
    }

    @Test("Stop by voice: with Nemotron alone, no text is no proof, so Rafu stays silent")
    func bargeInOneRecognizer() {
        for recognizer in [VoiceHeard.Recognizer.nemotron, .none] {
            var bench = Self.speaking(stopsByVoice: true)
            bench.recognizer = recognizer
            bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(3_400)]
            bench.run(until: .seconds(6))
            #expect(bench.facts.map(\.decision) == [.stoppedUnclear])
            #expect(bench.count(.resumeSpeaking) == 0 && bench.count(.stopSpeaking) == 1)
        }
    }

    @Test("Stop by voice: a sound that does not end is decided 2.5 s after the hold")
    func bargeInNoEnd() {
        var bench = Self.speaking("word " + Self.longText + Self.longText, stopsByVoice: true)
        bench.noises = [.milliseconds(3_200)..<Duration.seconds(12)]
        bench.run(until: .seconds(8))
        #expect(bench.first(.holdSpeaking) == .milliseconds(3_380))
        #expect(bench.first(.stopSpeaking) == .milliseconds(5_880) + Bench.finalDelay)
        #expect(bench.count(.resumeSpeaking) == 0 && bench.count(.holdSpeaking) == 1)
    }

    @Test("Stop by voice: a second sound before the decision is a part of it")
    func bargeInSecondSound() {
        // A click, and a word that begins before the text of the click is here.
        var bench = Self.speaking(stopsByVoice: true)
        bench.finalDelay = .milliseconds(300)
        bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(3_400)]
        bench.words.append(
            .init(text: "Wait", start: .milliseconds(3_940), end: .milliseconds(4_240)))
        bench.run(until: .seconds(8))
        #expect(bench.count(.holdSpeaking) == 1 && bench.count(.resumeSpeaking) == 0)
        #expect(bench.facts.map(\.decision) == [.userWords])
        #expect(bench.lastWords == "Wait")
    }

    @Test("Stop by voice: more words after the stop join the request")
    func bargeInLongRequest() {
        var bench = Self.speaking(stopsByVoice: true)
        bench.say("Stop", at: .milliseconds(3_200))
        bench.say("show me Terra", at: .milliseconds(4_150))
        bench.answer = { _ in Bench.text("Here is Terra.") }
        bench.run(until: .seconds(10))
        #expect(bench.count(.stopSpeaking) == 1)
        #expect(bench.lastWords == "Stop show me Terra")
        #expect(bench.said.map(\.text).filter { $0 == "Here is Terra." }.count == 1)
    }

    @Test("Stop by voice: a fan from before the speech makes no hold")
    func bargeInFan() {
        var bench = Bench()
        bench.machine.stopsByVoice = true
        bench.answer = { _ in Bench.text(Self.longText) }
        let end = bench.say("How many notes", at: .milliseconds(100))
        bench.noises = [end + .milliseconds(1_000)..<Duration.seconds(90)]
        bench.microphone(.latched)
        // The utterance of the fan ends after one minute, and a new one starts.
        bench.run(until: .seconds(62))
        bench.send(.commentary("Codex finished the work and it waits for you now."))
        bench.run(until: .seconds(80))
        #expect(bench.said.count == 4)
        #expect(bench.count(.holdSpeaking) == 0 && bench.count(.stopSpeaking) == 0)
    }

    @Test("The key and Stop Speaking end a hold at once")
    func holdByHand() {
        for event in [VoiceTextTurnMachine.Event.interrupt, .microphone(.held)] {
            var bench = Self.speaking(stopsByVoice: true)
            bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(3_400)]
            bench.run(until: .milliseconds(3_500))
            #expect(bench.count(.holdSpeaking) == 1)
            bench.send(event)
            #expect(bench.first(.stopSpeaking) == .milliseconds(3_500))
            #expect(bench.facts.map(\.decision) == [.stoppedByHand])
            bench.send(.interrupt)
            bench.run(until: .seconds(8))
            #expect(bench.count(.resumeSpeaking) == 0)
        }
    }

    @Test("Stop by voice: the echo of Rafu's own words stops nothing and asks nothing")
    func ownVoice() throws {
        // "tests" ends 90 ms after the hold: Rafu is silent from then on.
        var bench = Self.speaking(stopsByVoice: true)
        bench.words = [
            .init(text: "the", start: .milliseconds(3_200), end: .milliseconds(3_340)),
            .init(text: "tests", start: .milliseconds(3_340), end: .milliseconds(3_490)),
        ]
        bench.run(until: .seconds(12))
        #expect(bench.count(.stopSpeaking) == 0 && bench.count(.resumeSpeaking) == 1)
        #expect(bench.requestItems.count == 1)
        let facts = try #require(bench.facts.last)
        #expect(facts.decision == .resumedOwnVoice && facts.words == 2 && facts.ownWords == 2)
    }

    @Test("Stop by voice: own words, and then sound that goes on, are not surely Rafu")
    func ownVoiceAndMore() {
        var bench = Self.speaking(stopsByVoice: true)
        bench.say("codex and it runs the tests", at: .milliseconds(3_200))
        bench.run(until: .seconds(12))
        #expect(bench.facts.map(\.decision) == [.stoppedUnclear])
        #expect(bench.count(.resumeSpeaking) == 0 && bench.requestItems.count == 1)
    }

    @Test("Stop by voice: words of a sentence that did not play yet are the user")
    func ownVoiceOfTheQueue() {
        let answer = Self.longText + " Can you see the board? You can stop it there."
        var bench = Self.speaking(answer, stopsByVoice: true)
        #expect(bench.said.count == 5)
        bench.say("Can you stop", at: .milliseconds(3_200))
        bench.run(until: .seconds(8))
        #expect(bench.facts.map(\.decision) == [.userWords])
        #expect(bench.lastWords == "Can you stop")
    }

    @Test("Stop by voice: an echo and then a command of the user leave the command")
    func ownVoiceThenStop() {
        var bench = Self.speaking(stopsByVoice: true)
        bench.say("the tests stop please", at: .milliseconds(3_200))
        bench.run(until: .seconds(8))
        #expect(bench.lastWords == "stop please")
    }

    @Test("Stop by voice: a command that Rafu also said is the user, in each text of it")
    func ownCommand() {
        var bench = Self.speaking(
            "I can stop the agent Codex for you now and here. Terra waits.", stopsByVoice: true)
        bench.say("Stop", at: .milliseconds(3_200))
        bench.run(until: .seconds(8))
        #expect(bench.facts.map(\.decision) == [.userWords])
        #expect(bench.lastWords == "Stop")
    }

    // MARK: The note of an interruption

    private static let firstPiece = "The first agent is Codex and it runs the tests"

    @Test("The next request says what the user heard, one time")
    func interruptionNote() throws {
        var bench = Self.speaking(stopsByVoice: true)
        bench.say("Stop now", at: .milliseconds(3_200))
        bench.answer = { _ in Bench.text("All right.") }
        // The user goes on before the commit point, so the request goes again.
        bench.say("show Terra", at: .milliseconds(4_750))
        bench.run(until: .seconds(10))
        let asked = bench.requestItems.dropFirst()
        #expect(asked.count == 2)
        #expect(asked.first?.last == Bench.user("Stop now", afterHearing: Self.firstPiece))
        #expect(
            asked.last == [
                .user("Who works"), .assistant(Self.firstPiece),
                Bench.user("Stop now show Terra", afterHearing: Self.firstPiece),
            ])
        bench.say("Thanks", at: .seconds(10))
        bench.run(until: .seconds(13))
        #expect(bench.requestItems.last?.last == .user("Thanks"))
    }

    @Test("An unclear sound keeps the note for the next request, also when that one fails")
    func interruptionNoteWaits() {
        var bench = Self.speaking(stopsByVoice: true)
        bench.noises = [.milliseconds(3_200)..<Duration.milliseconds(4_400)]
        bench.run(until: .seconds(8))
        #expect(bench.facts.map(\.decision) == [.stoppedUnclear])
        #expect(bench.requestItems.count == 1)
        bench.answer = {
            $0 == 1 ? [(.milliseconds(50), .failed(.rateLimited))] : Bench.text("Done.")
        }
        for start in [8, 12] {
            bench.say("Go on", at: .seconds(start))
            bench.run(until: .seconds(start + 4))
            #expect(
                bench.requestItems.last?.last
                    == Bench.user("Go on", afterHearing: Self.firstPiece))
        }
        #expect(bench.errors == ["rate_limited"])
    }

    @Test("An interrupted update has a note too, and a stop before the first word has none")
    func interruptionNoteCases() {
        var bench = Bench()
        bench.answer = { _ in Bench.text("Here it is.") }
        bench.send(.commentary("Codex finished the work."))
        bench.run(until: .milliseconds(600))
        bench.microphone(.held)
        bench.say("Show it", at: .milliseconds(600))
        bench.run(until: .seconds(2))
        bench.microphone(.off)
        bench.run(until: .milliseconds(2_500))
        #expect(
            bench.requestItems == [
                [
                    .assistant("Codex finished the work."),
                    Bench.user("Show it", afterHearing: "Codex finished the work."),
                ]
            ])
        // Nothing of the answer was heard yet.
        bench.send(.interrupt)
        bench.microphone(.held)
        bench.say("No, wait", at: .milliseconds(2_500))
        bench.run(until: .seconds(4))
        bench.microphone(.off)
        bench.run(until: .seconds(5))
        #expect(bench.requestItems.last?.last == .user("No, wait"))
    }

    // MARK: Commentary

    @Test("Commentary is spoken with no request, and the next request knows it")
    func commentary() {
        var bench = Bench()
        bench.answer = { _ in Bench.text("Here it is.") }
        bench.send(.commentary("Codex finished."))
        #expect(bench.count(.emit(.commentaryAppended)) == 1)
        #expect(bench.said.map(\.text) == ["Codex finished."])
        bench.run(until: .seconds(2))
        #expect(bench.requestItems.isEmpty)
        bench.microphone(.held)
        // Not while the user talks.
        bench.send(.commentary("Terra needs you."))
        #expect(bench.said.count == 1)
        bench.say("Show it", at: .seconds(2))
        bench.run(until: .seconds(3))
        bench.microphone(.off)
        bench.run(until: .seconds(9))
        #expect(bench.requestItems == [[.assistant("Codex finished."), .user("Show it")]])
        #expect(
            bench.said.map(\.text) == ["Codex finished.", "Here it is.", "Terra needs you."])
    }

    // MARK: Card

    /// A tool call that waits on a card since about 2.3 s.
    private static func cardBench() -> Bench {
        var bench = Bench()
        bench.toolTime = nil
        bench.answer = {
            $0 == 0 ? Bench.call("terminal_send", id: "call_1") : Bench.text("It is done.")
        }
        bench.say("Stop Codex", at: .milliseconds(100))
        bench.microphone(.latched)
        bench.run(until: .seconds(3))
        bench.send(.confirmCard(isWaiting: true))
        return bench
    }

    @Test("A spoken yes or no answers the card on the Mac, after the commit point")
    func cardAnswers() throws {
        for (words, name) in [("yes go ahead", "voice_confirm"), ("no cancel", "voice_cancel")] {
            var bench = Self.cardBench()
            #expect(bench.machine.phase == .cardWaits)
            let end = bench.say(words, at: .milliseconds(3_500))
            bench.run(until: .seconds(8))
            let answer = try #require(bench.calls.last)
            #expect(answer.name == name)
            #expect(answer.at >= end + VoiceTextTurnMachine.commitWait)
            #expect(bench.requestItems.count == 1)
            // A new delegation after the words, so the session accepts it.
            let kinds = bench.emitted.map(\.kind)
            #expect(
                kinds.suffix(3) == [
                    "session.input_transcript.delta", "session.delegation.created",
                    "function_call",
                ])
            // The answer of the local call never goes to OpenAI.
            guard case .functionCall(let localID, _, _)? = bench.emitted.last else {
                Issue.record("no call")
                return
            }
            bench.send(.toolOutput(callID: localID, output: "{}"))
            bench.send(.confirmCard(isWaiting: false))
            bench.send(.toolOutput(callID: "call_1", output: "sent"))
            #expect(
                bench.requestItems.last == [
                    .user("Stop Codex"),
                    .call(callID: "call_1", name: "terminal_send", argumentsJSON: "{}"),
                    .output(callID: "call_1", output: "sent"),
                ])
        }
    }

    @Test("Other words leave the card and give a tip")
    func cardOtherWords() {
        var bench = Self.cardBench()
        bench.say("what does it do", at: .milliseconds(3_500))
        bench.run(until: .seconds(8))
        #expect(bench.errors == ["answer_card"])
        #expect(bench.calls.map(\.name) == ["terminal_send"])
        #expect(bench.requestItems.count == 1)
        #expect(bench.machine.phase == .cardWaits)
    }

    @Test("Yes, and then a second thought before the commit point, is no yes")
    func cardSecondThought() {
        var bench = Self.cardBench()
        let end = bench.say("yes", at: .milliseconds(3_500))
        bench.say("but wait", at: end + .milliseconds(1_000))
        bench.run(until: .seconds(9))
        #expect(bench.calls.map(\.name) == ["terminal_send"])
        #expect(bench.errors == ["answer_card"])
    }

    @Test("The key answers a card: the voice stops, the turn stays")
    func cardByKey() {
        var bench = Self.cardBench()
        bench.microphone(.off)
        bench.run(until: .seconds(4))
        bench.microphone(.held)
        bench.say("yes", at: .milliseconds(4_100))
        bench.run(until: .milliseconds(4_600))
        bench.microphone(.off)
        bench.run(until: .seconds(5))
        #expect(bench.calls.map(\.name) == ["terminal_send", "voice_confirm"])
        #expect(bench.cancelledRequests == 0)
    }

    @Test("A yes that began before the card, or too soon after Rafu's voice, does not count")
    func cardEarlyYes() {
        // The key was down before the card came.
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.held), at: .seconds(1))
        _ = machine.handle(.confirmCard(isWaiting: true), at: .milliseconds(1_500))
        _ = machine.handle(.microphone(.off), at: .seconds(2))
        var effects = machine.handle(.final(utterance: 1, VoiceHeard("Yes.")), at: .seconds(2))
        #expect(effects.contains(.emit(.error(code: "answer_card", message: nil))))
        // A no is safe at any time.
        _ = machine.handle(.microphone(.held), at: .seconds(3))
        _ = machine.handle(.microphone(.off), at: .seconds(4))
        effects = machine.handle(.final(utterance: 2, VoiceHeard("No.")), at: .seconds(4))
        #expect(
            effects.contains {
                if case .emit(.functionCall(_, "voice_cancel", _)) = $0 { true } else { false }
            })
        // 400 ms after Rafu spoke, with the microphone open.
        for (start, counts) in [(400, false), (600, true)] {
            var machine = VoiceTextTurnMachine()
            machine.stopsByVoice = true
            _ = machine.handle(.microphone(.latched), at: .zero)
            _ = machine.handle(.commentary("Start Codex?"), at: .zero)
            _ = machine.handle(.sentenceEnded(1), at: .seconds(1))
            _ = machine.handle(.confirmCard(isWaiting: true), at: .seconds(1))
            for step in 0..<3 {
                _ = machine.handle(
                    .frame(isLoud: true), at: .milliseconds(1_000 + start + step * 20))
            }
            _ = machine.handle(.partial(utterance: 2, text: "Yes"), at: .milliseconds(2_500))
            _ = machine.handle(.tick, at: .milliseconds(3_200))
            let effects = machine.handle(
                .final(utterance: 2, VoiceHeard("Yes")), at: .milliseconds(3_250))
            let isAnswer = effects.contains {
                if case .emit(.functionCall(_, "voice_confirm", _)) = $0 { true } else { false }
            }
            #expect(isAnswer == counts)
        }
    }

    @Test("A card: the question of Rafu as echo never approves it")
    func cardEcho() {
        for (delay, words) in [(0, "say yes"), (0, "yes"), (200, "yes"), (440, "yes")] {
            var machine = VoiceTextTurnMachine()
            machine.stopsByVoice = true
            _ = machine.handle(.microphone(.latched), at: .zero)
            _ = machine.handle(.commentary("Shall I start Codex? Say yes."), at: .zero)
            _ = machine.handle(.sentenceStarted(1), at: .milliseconds(100))
            _ = machine.handle(.confirmCard(isWaiting: true), at: .milliseconds(500))
            _ = machine.handle(.sentenceEnded(1), at: .seconds(1))
            var effects: [VoiceTextTurnMachine.Effect] = []
            for step in 0..<15 {
                effects += machine.handle(
                    .frame(isLoud: true), at: .milliseconds(1_000 + delay + step * 20))
            }
            _ = machine.handle(.tick, at: .seconds(5))
            effects += machine.handle(.final(utterance: 2, VoiceHeard(words)), at: .seconds(5))
            effects += machine.handle(.tick, at: .seconds(9))
            #expect(
                !effects.contains {
                    if case .emit(.functionCall) = $0 { true } else { false }
                })
        }
    }

    @Test("A yes that ends after a click on the card starts no request")
    func cardClickedMeanwhile() {
        var bench = Self.cardBench()
        bench.say("yes", at: .milliseconds(3_500))
        bench.run(until: .milliseconds(3_700))
        bench.send(.confirmCard(isWaiting: false))
        bench.run(until: .seconds(8))
        #expect(bench.requestItems.count == 1)
        #expect(bench.calls.map(\.name) == ["terminal_send"])
        #expect(bench.count(.emit(.outputCleared)) == 0)
    }

    @Test("Stop Speaking while a card waits keeps the turn")
    func interruptWithCard() {
        var bench = Bench()
        bench.toolTime = nil
        bench.answer = { request in
            guard request == 0 else { return Bench.text("It is done.") }
            return [
                (.milliseconds(1_000), .textDelta("I stop Codex now and I tell you then. ")),
                (
                    .milliseconds(1_020),
                    .call(callID: "c", name: "agents_stop", argumentsJSON: "{}")
                ),
                (.milliseconds(1_040), .completed(Bench.usage)),
            ]
        }
        bench.microphone(.held)
        bench.say("Stop Codex", at: .zero)
        bench.run(until: .seconds(1))
        bench.microphone(.off)
        bench.run(until: .milliseconds(2_500))
        bench.send(.confirmCard(isWaiting: true))
        bench.send(.interrupt)
        #expect(bench.count(.stopSpeaking) == 1)
        bench.send(.confirmCard(isWaiting: false))
        bench.send(.toolOutput(callID: "c", output: "stopped"))
        bench.run(until: .seconds(8))
        #expect(bench.said.last?.text == "It is done.")
        #expect(bench.machine.phase == .quiet)
    }

    @Test("A sound over the question of a card keeps the turn, and no yes counts in it")
    func holdWithCard() {
        for words in ["", "yes"] {
            var bench = Bench()
            bench.machine.stopsByVoice = true
            bench.toolTime = nil
            bench.answer = { request in
                guard request == 0 else { return Bench.text("It is done.") }
                return [
                    (.milliseconds(1_000), .textDelta("I send it to the agent Codex now. ")),
                    (
                        .milliseconds(1_020),
                        .call(callID: "c", name: "agent_send", argumentsJSON: "{}")
                    ),
                    (.milliseconds(1_040), .completed(Bench.usage)),
                ]
            }
            bench.say("Ask Codex", at: .milliseconds(100))
            bench.microphone(.latched)
            bench.run(until: .milliseconds(3_400))
            bench.send(.confirmCard(isWaiting: true))
            if words.isEmpty {
                bench.noises = [.milliseconds(3_500)..<Duration.milliseconds(4_800)]
            } else {
                bench.say(words, at: .milliseconds(3_500))
            }
            bench.run(until: .seconds(8))
            #expect(bench.count(.holdSpeaking) == 1 && bench.count(.stopSpeaking) == 1)
            #expect(bench.calls.map(\.name) == ["agent_send"], "no answer to the card")
            #expect(bench.errors == (words.isEmpty ? [] : ["answer_card"]))
            bench.send(.confirmCard(isWaiting: false))
            bench.send(.toolOutput(callID: "c", output: "sent"))
            bench.run(until: .seconds(13))
            #expect(bench.said.last?.text == "It is done.")
        }
    }

    // MARK: Close

    @Test("Close in each state drops everything, and nothing comes after it")
    func close() {
        let times: [Duration] = [
            .milliseconds(50), .milliseconds(400), .milliseconds(1_500), .milliseconds(1_800),
            .milliseconds(2_400), .milliseconds(3_000), .seconds(12),
        ]
        for time in times {
            var bench = Bench()
            bench.answer = { _ in Bench.text(Self.longText) }
            bench.say("Who works", at: .milliseconds(100))
            bench.microphone(.latched)
            bench.run(until: time)
            bench.send(.close)
            #expect(bench.machine.phase == .closed)
            #expect(bench.machine.nextDeadline == nil)
            let open = bench.log.reduce(into: Set<String>()) { open, entry in
                switch entry.effect {
                case .startHearing(let id, _): open.insert("hear \(id)")
                case .finishHearing(let id), .dropHearing(let id): open.remove("hear \(id)")
                case .request(let id, _): open.insert("request \(id)")
                case .cancelRequest(let id): open.remove("request \(id)")
                case .emit(.responseCompleted): open = open.filter { !$0.hasPrefix("request") }
                default: break
                }
            }
            #expect(open.isEmpty, "at \(time)")
            #expect(bench.machine.handle(.frame(isLoud: true), at: .seconds(20)).isEmpty)
            #expect(bench.machine.handle(.commentary("Hello"), at: .seconds(20)).isEmpty)
        }
    }

    @Test("A deadline is always later than the event before it")
    func deadlines() {
        var bench = Bench()
        bench.answer = Self.toolThenText
        bench.say("Tell Codex to run the tests", at: .milliseconds(100))
        bench.microphone(.latched)
        for step in 1...600 {
            bench.run(until: .milliseconds(step * 20))
            if let deadline = bench.machine.nextDeadline {
                #expect(deadline > bench.now - .milliseconds(20))
            }
        }
    }
}
