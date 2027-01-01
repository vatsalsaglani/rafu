import Foundation
import Synchronization
import Testing

@testable import RafuApp
@testable import RafuCore

/// The real engine with written recognition, answers and voice, and with time
/// that the test moves.
private final class EngineRig: Sendable {
    let clock = VoiceStepClock()
    let hearing: ScriptedHearing
    let speaker: ScriptedSpeaker
    let responses = ScriptedResponses()
    let engine: VoiceTextEngine
    private let log = Mutex<[VoiceLiveServerEvent]>([])
    private let isOver = Mutex(false)
    private let suite = TestDefaultsSuite.name("dev.rafu.voice-text-engine")

    static let config = VoiceSessionPlan.start(
        persona: .rafu, model: .default, backend: .terra, tools: VoiceToolSchema.tools(for: .rafu))
    static let loud = ScriptedSpeaker.loud(milliseconds: 20)
    static let quiet = Data(count: VoiceAudioFormat.inputFrameBytes)

    init(
        problem: VoiceError? = nil, bargeIn: Bool = false, removesEcho: Bool = true,
        effects: Bool = false, fills: [VoiceFill] = [], fillSound: Data? = nil
    ) {
        speaker = ScriptedSpeaker(fillSound: fillSound)
        hearing = ScriptedHearing(problem: problem)
        UserDefaults(suiteName: suite)?.set(bargeIn, forKey: VoicePreferences.localBargeInKey)
        engine = VoiceTextEngine(
            context: VoiceEngineContext(
                kind: .local, apiKey: "test-key", preferences: VoicePreferences(suiteName: suite),
                supportsBargeIn: { removesEcho }, agentNames: { ["Terra", "Codex"] }),
            services: VoiceTextEngineServices(
                hearing: hearing, speaker: speaker, responses: responses, clock: clock.clock,
                hasSoundEffects: effects, fills: fills, turnsWithoutFills: 0))
    }

    deinit {
        engine.cancelNow()
        TestDefaultsSuite.remove(suite)
    }

    var events: [VoiceLiveServerEvent] { log.withLock { $0 } }
    var isEnded: Bool { isOver.withLock { $0 } }

    func open(_ mode: VoiceMicMode = .latched) async throws {
        Task { [weak self, events = engine.events] in
            for await event in events { self?.log.withLock { $0.append(event) } }
            self?.isOver.withLock { $0 = true }
        }
        try await engine.start()
        try await engine.send(.sessionStart(Self.config))
        try await engine.send(.inputAudioMute)
        if mode != .off { try await openMicrophone(mode) }
    }

    func openMicrophone(_ mode: VoiceMicMode) async throws {
        await engine.note(.microphone(mode))
        try await engine.send(.inputAudioUnmute)
    }

    /// Time goes on, and the engine does all that is due on the way.
    func pass(_ duration: Duration) async throws {
        let end = clock.now + duration
        while let next = await engine.nextTimer, next <= end {
            clock.move(to: next)
            try await until("timer") { await self.engine.nextTimer.map { $0 > next } ?? true }
        }
        clock.move(to: end)
    }

    /// Frames of 20 ms at real speed.
    func frames(_ frame: Data, _ count: Int) async throws {
        for _ in 0..<count {
            try await pass(.milliseconds(20))
            try await engine.send(.inputAudioAppend(frame))
        }
    }

    /// A latched request: loud frames, then silence until the pause ends it.
    func say(_ text: String, frames count: Int = 60) async throws {
        let index = hearing.frames.count
        hearing.next(text)
        try await frames(Self.loud, count)
        try await until("hearing") { self.hearing.frames.count == index + 1 }
        await hearing.partial(text)
        try await frames(Self.quiet, 31)
        try await until("the final text") { self.hearing.ended == index + 1 }
    }

    func request(_ count: Int) async throws {
        try await until("request \(count)") { self.responses.count == count }
    }

    /// The events are in the log a moment after the engine made them.
    func wait(_ label: String, _ condition: @Sendable ([VoiceLiveServerEvent]) -> Bool)
        async throws
    {
        try await until(label) { condition(self.events) }
    }

    var callNames: [String] {
        events.compactMap { if case .functionCall(_, let name, _) = $0 { name } else { nil } }
    }

    var sounds: [Data] {
        events.compactMap { if case .outputAudioDelta(let data) = $0 { data } else { nil } }
    }

    var fills: [Data] {
        events.compactMap { if case .outputFill(let data) = $0 { data } else { nil } }
    }

    var spoken: String {
        events.compactMap {
            if case .outputTranscriptDelta(let text, _, _) = $0 { text } else { nil }
        }.joined()
    }

    var errors: [String?] {
        events.compactMap { if case .error(let code, _) = $0 { code } else { nil } }
    }
}

@Suite("Voice engine of this Mac")
struct VoiceTextEngineTests {
    @Test("The start gives a session, and a Mac with no speech files gives the reason")
    func start() async throws {
        let rig = EngineRig()
        try await rig.open(.off)
        try await rig.wait("start") { !$0.isEmpty }
        guard case .sessionStarted(let id, nil, nil) = rig.events[0] else {
            Issue.record("no session")
            return
        }
        #expect(id.hasPrefix("local_"))
        #expect(rig.responses.count == 0 && rig.hearing.frames.isEmpty)
        let bare = EngineRig(problem: .speechNotInstalled)
        await #expect(throws: VoiceError.speechNotInstalled) { try await bare.engine.start() }
    }

    @Test("A held turn: the words go out as text, and the answer comes as sound and words")
    func heldTurn() async throws {
        let rig = EngineRig()
        try await rig.open(.held)
        try await rig.frames(EngineRig.loud, 40)
        rig.hearing.next("How many agents are there?")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(1)
        // Only this utterance: a held one takes no frames from before.
        #expect(rig.hearing.frames == [40])
        let body = rig.responses.text(0)
        #expect(body.contains(#""model":"gpt-6.1-terra""#) && body.contains(#""store":false"#))
        let names = try #require(VoiceResponsesRequest.namesLine(["Terra", "Codex"]))
        #expect(body.contains("How many agents are there?\\n" + names))

        rig.responses.say("There are four agents. Two of them work now.")
        try await until("both sentences") {
            let isMaking = await rig.engine.isMakingSound
            return rig.speaker.texts.count == 2 && !isMaking
        }
        #expect(rig.speaker.texts == ["There are four agents.", "Two of them work now."])
        #expect(Set(rig.speaker.sentences.map(\.reply)).count == 1)
        try await rig.pass(.seconds(3))
        try await rig.wait("silence") { _ in rig.sounds.count == 9 + 7 }
        // Nine words of 100 ms, then 700 ms of silence, at real speed.
        let audible = rig.sounds.filter { VoiceAudioLevel.rms(pcm16: $0) > 0 }
        #expect(audible.count == 9 && Array(rig.sounds.prefix(9)) == audible)
        #expect(rig.spoken == "There are four agents. Two of them work now.")
        let events = rig.events
        #expect(
            events.contains(
                .tokenUsage(input: 1_000, cached: 900, output: 10, model: "gpt-6.1-terra")))
        #expect(events.contains(.responseCompleted(inputTokens: 1_000, outputTokens: 10)))
        #expect(await rig.engine.nextTimer == nil)

        // The next request knows this one, and the start is the same bytes.
        try await rig.openMicrophone(.held)
        rig.hearing.next("Show them.")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(2)
        #expect(rig.responses.text(1).contains("There are four agents. Two of them work now."))
        rig.responses.say("Here they are.")
        try await until("the next answer") { rig.speaker.sentences.count == 3 }
        #expect(rig.speaker.sentences[2].reply == rig.speaker.sentences[0].reply + 1)
        let start = try #require(body.range(of: #""instructions""#))
        #expect(
            rig.responses.text(1).contains(
                body[start.lowerBound...].prefix(20_000)))
    }

    @Test("A sound effect goes to the voice, and no tag to the user, the history or a tool")
    func soundEffect() async throws {
        for effects in [true, false] {
            let rig = EngineRig(effects: effects)
            try await rig.open(.held)
            rig.hearing.next("Tell me a joke.")
            try await rig.engine.send(.inputAudioMute)
            try await rig.request(1)
            #expect(rig.responses.text(0).contains("Your voice can make three sounds") == effects)
            rig.responses.say("<laugh> That is a good one. <sigh> And that was it.")
            try await until("both sentences") {
                let isMaking = await rig.engine.isMakingSound
                return rig.speaker.texts.count == 2 && !isMaking
            }
            #expect(rig.speaker.texts == ["That is a good one.", "And that was it."])
            #expect(rig.speaker.sentences.map(\.effect) == [effects ? .laugh : nil, nil])
            try await rig.pass(.seconds(3))
            try await rig.wait("words") { _ in
                rig.spoken == "That is a good one. And that was it."
            }
            try await rig.openMicrophone(.held)
            rig.hearing.next("Another one.")
            try await rig.engine.send(.inputAudioMute)
            try await rig.request(2)
            #expect(rig.responses.text(1).contains("That is a good one. And that was it."))
            #expect(!rig.responses.text(1).contains("<laugh> That"))
        }
    }

    @Test("A latched turn: 400 ms from before, and no tool before the commit point")
    func commitPoint() async throws {
        let rig = EngineRig()
        try await rig.open()
        try await rig.frames(EngineRig.quiet, 50)
        #expect(rig.hearing.frames.isEmpty)
        try await rig.say("Tell Codex to run the tests.")
        // 17 frames of silence, 3 loud ones that started it, 57 more, and the
        // pause until its 600 ms are over.
        #expect(rig.hearing.frames == [20 + 57 + 29])
        try await rig.request(1)
        rig.responses.call("agent_send", id: "call_1")
        try await rig.frames(EngineRig.quiet, 25)
        #expect(rig.callNames.isEmpty && rig.spoken.isEmpty)
        try await rig.frames(EngineRig.quiet, 6)
        try await rig.wait("call") { _ in rig.callNames == ["agent_send"] }
        #expect(rig.responses.count == 1)
        try await rig.engine.send(
            .responseItemCreateFunctionOutput(callID: "call_1", output: #"{"status":"sent"}"#))
        try await rig.engine.send(.responseCreate)
        try await rig.request(2)
        let body = rig.responses.text(1)
        #expect(body.contains(#""type":"function_call_output""#) && body.contains("sent"))
        // Rafu speaks, so a latched microphone hears nothing.
        rig.responses.say("Codex runs the tests.")
        try await until("speech") { !rig.sounds.isEmpty }
        try await rig.frames(EngineRig.loud, 10)
        #expect(rig.hearing.frames.count == 1)
    }

    @Test("The user goes on before the commit point: one request ends, and one tool runs")
    func goesOn() async throws {
        let rig = EngineRig()
        try await rig.open()
        try await rig.say("Tell Codex")
        try await rig.request(1)
        rig.responses.call("agent_send", id: "wrong")
        try await rig.say("to run the tests")
        try await rig.request(2)
        #expect(rig.responses.text(1).contains(#"Tell Codex to run the tests\n"#))
        rig.responses.call("agent_send", id: "right")
        try await rig.frames(EngineRig.quiet, 40)
        try await rig.wait("call") { _ in rig.callNames.count == 1 }
        #expect(
            rig.events.contains(
                .functionCall(callID: "right", name: "agent_send", argumentsJSON: "{}")))
    }

    @Test("Words after the first request cancel its connection")
    func cancelsRequest() async throws {
        let rig = EngineRig()
        try await rig.open()
        try await rig.say("Tell Codex")
        try await rig.request(1)
        rig.hearing.next("to run the tests")
        try await rig.frames(EngineRig.loud, 5)
        try await until("hearing") { rig.hearing.frames.count == 2 }
        await rig.hearing.partial("to run")
        try await until("cancelled") { rig.responses.cancelled == [0] }
    }

    @Test("Stop: no sound of the old answer follows, also when the voice still makes it")
    func interrupt() async throws {
        let rig = EngineRig()
        try await rig.open(.held)
        rig.hearing.next("Tell me a story.")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(1)
        rig.responses.answer(
            .textDelta("Once there was a board with many agents on it. And then "))
        try await until("speech") { !rig.sounds.isEmpty }
        try await rig.pass(.milliseconds(500))
        await rig.engine.interrupt()
        try await rig.wait("cleared") { $0.contains(.outputCleared) }
        try await until("cancelled") { rig.responses.cancelled == [0] }
        await rig.speaker.lateSound()
        rig.responses.answer(.textDelta("more words. "), .completed(ScriptedResponses.usage))
        try await rig.pass(.seconds(5))
        #expect(rig.events.last == .outputCleared)
        #expect(await rig.engine.nextTimer == nil)
        #expect(rig.speaker.texts.count == 1)
    }

    @Test("The key goes down while Rafu speaks: silence at once, and a new turn")
    func keyStopsSpeech() async throws {
        let rig = EngineRig()
        try await rig.open(.off)
        try await rig.engine.send(.commentaryAppend(delegationID: nil, "Codex finished the work."))
        try await rig.wait("speech") { !$0.filter { $0 == .commentaryAppended }.isEmpty }
        try await until("sound") { !rig.sounds.isEmpty }
        #expect(rig.responses.count == 0, "an update is no request")
        try await rig.openMicrophone(.held)
        try await rig.wait("cleared") { $0.last == .outputCleared }
        rig.hearing.next("Show it.")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(1)
        #expect(rig.responses.text(0).contains("Codex finished the work."))
    }

    @Test("Stop by voice: the switch and echo removal are both necessary")
    func stopByVoice() async throws {
        for (switchOn, removesEcho) in [(false, true), (true, false), (true, true)] {
            let rig = EngineRig(bargeIn: switchOn, removesEcho: removesEcho)
            try await rig.open()
            let words = Array(repeating: "word", count: 28).joined(separator: " ") + "."
            try await rig.engine.send(.commentaryAppend(delegationID: nil, words))
            try await until("sound") { rig.sounds.count == 4 }
            try await rig.frames(EngineRig.loud, 40)
            guard switchOn, removesEcho else {
                #expect(rig.hearing.frames.isEmpty)
                #expect(!rig.events.contains(.outputCleared))
                continue
            }
            try await until("hearing") { rig.hearing.frames.count == 1 }
            // After ten loud frames Rafu is silent, and the reply is not over.
            try await rig.wait("held") { $0.contains(.outputHeld) }
            #expect(!rig.events.contains(.outputCleared))
            let heldAt = try #require(rig.events.firstIndex(of: .outputHeld))
            #expect(
                !rig.events[heldAt...].contains {
                    if case .outputAudioDelta = $0 { true } else { false }
                })
            // Rafu hears itself, and then the user.
            await rig.hearing.partial("word word")
            #expect(!rig.events.contains(.outputCleared))
            await rig.hearing.partial("word stop please now")
            try await rig.wait("cleared") { $0.last == .outputCleared }
        }
    }

    @Test("A short noise: no sound in the hold, and then the rest of the sentence")
    func noiseOverSpeech() async throws {
        let rig = EngineRig(bargeIn: true)
        try await rig.open()
        let words = Array(repeating: "word", count: 20).joined(separator: " ") + "."
        try await rig.engine.send(.commentaryAppend(delegationID: nil, words))
        try await until("sound") {
            let isMaking = await rig.engine.isMakingSound
            return rig.sounds.count == 4 && !isMaking
        }
        try await rig.frames(EngineRig.quiet, 20)
        rig.hearing.next("")
        try await rig.frames(EngineRig.loud, 10)
        try await until("hearing") { rig.hearing.frames.count == 1 }
        try await rig.wait("held") { $0.last == .outputHeld }
        // 600 ms played, and the ring had 300 to 400 ms more.
        let before = rig.sounds.count
        #expect(before == 9 || before == 10)
        try await rig.frames(EngineRig.quiet, 24)
        #expect(rig.events.last == .outputHeld && rig.hearing.ended == 0)
        try await rig.frames(EngineRig.quiet, 1)
        try await rig.wait("numbers") {
            $0.contains {
                if case .hearingFacts(let facts) = $0 {
                    facts.decision == .resumedNoSound && facts.isBargeIn && facts.maxRMS == 8_192
                } else {
                    false
                }
            }
        }
        try await rig.pass(.seconds(4))
        try await rig.wait("silence") { _ in
            rig.sounds.filter { VoiceAudioLevel.rms(pcm16: $0) == 0 }.count == 7
        }
        #expect(!rig.events.contains(.outputCleared) && rig.responses.count == 0)
        // 2 s of words, and what was in the ring comes a second time.
        let audible = rig.sounds.filter { VoiceAudioLevel.rms(pcm16: $0) > 0 }
        #expect(audible.reduce(0) { $0 + $1.count } == (2_000 + before * 100 - 600) * 48)
        #expect(rig.spoken == words)
    }

    @Test("A sound for the wait: no reply by itself, and the answer ends it")
    func fill() async throws {
        let sound = ScriptedSpeaker.loud(milliseconds: 600)
        let fill = VoiceFill(id: "hmm", kind: .thinking, file: "hmm", texts: ["hmm"])
        for hasSound in [true, false] {
            let rig = EngineRig(fills: [fill], fillSound: hasSound ? sound : nil)
            try await rig.open(.held)
            rig.hearing.next("How many agents are there?")
            try await rig.engine.send(.inputAudioMute)
            try await rig.request(1)
            try await rig.pass(.milliseconds(1_500))
            try await until("the sound") { rig.speaker.fills == ["hmm"] }
            guard hasSound else {
                // A voice with no sounds: silence, and nothing waits for it.
                rig.responses.say("There are four agents.")
                try await rig.wait("speech") { _ in !rig.sounds.isEmpty }
                #expect(rig.fills.isEmpty)
                continue
            }
            try await rig.wait("the sound") { _ in rig.fills.count == 2 }
            try await rig.pass(.milliseconds(100))
            try await rig.wait("its steps") { _ in rig.fills.count == 4 }
            #expect(rig.sounds.isEmpty && rig.spoken.isEmpty)
            rig.responses.say("There are four agents.")
            try await rig.wait("speech") { _ in !rig.sounds.isEmpty }
            // The rest of the sound is one step that fades out.
            #expect(rig.fills.count == 5)
            try await rig.pass(.seconds(2))
            #expect(rig.fills.count == 5 && rig.spoken == "There are four agents.")
            #expect(!rig.events.contains(.outputHeld) && !rig.events.contains(.outputCleared))
            #expect(await rig.engine.nextTimer == nil)
        }
    }

    @Test("When the recognition fails, the last partial text counts")
    func recognitionFails() async throws {
        let rig = EngineRig()
        try await rig.open(.held)
        rig.hearing.next(nil, nil)
        try await until("hearing") { rig.hearing.frames.count == 1 }
        await rig.hearing.partial("Open the plan")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(1)
        #expect(rig.responses.text(0).contains(#"Open the plan\n"#))
        // With no word at all, the user gets a tip and nothing goes out.
        try await rig.openMicrophone(.held)
        try await rig.engine.send(.inputAudioMute)
        try await rig.wait("tip") { _ in rig.errors == ["no_words"] }
        #expect(rig.responses.count == 1)
    }

    @Test("A failed request gives its code and nothing of the server")
    func requestFails() async throws {
        let rig = EngineRig()
        try await rig.open(.held)
        rig.hearing.next("Hello.")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(1)
        rig.responses.answer(.failed(.keyRefused))
        try await rig.wait("error") { $0.contains(.error(code: "key_refused", message: nil)) }
        // No answer at all: the limit is 10 s.
        try await rig.openMicrophone(.held)
        rig.hearing.next("Hello again.")
        try await rig.engine.send(.inputAudioMute)
        try await rig.request(2)
        try await rig.pass(.seconds(11))
        try await rig.wait("timeout") { $0.contains(.error(code: "timeout", message: nil)) }
        try await until("cancelled") { rig.responses.cancelled == [1] }
    }

    @Test("Close, cancel and quit leave nothing: no task, no request, no sound")
    func close() async throws {
        for step in 0..<3 {
            let rig = EngineRig()
            try await rig.open(.held)
            rig.hearing.next("Tell me a story.")
            try await rig.engine.send(.inputAudioMute)
            try await rig.request(1)
            rig.responses.answer(.textDelta("Once there was a board. And then "))
            try await until("speech") { !rig.sounds.isEmpty }
            try await rig.openMicrophone(.latched)
            switch step {
            case 0: await rig.engine.close(timeout: .seconds(1))
            case 1: await rig.engine.cancel()
            default: rig.engine.cancelNow()
            }
            try await until("the end of the events") { rig.isEnded }
            try await until("idle") { await rig.engine.isIdle }
            #expect(rig.responses.isClosed)
            // The helper of the natural voice ends here, one time.
            try await until("the voice is closed") { rig.speaker.closes == 1 }
            let count = rig.events.count
            await #expect(throws: VoiceError.disconnected) {
                try await rig.engine.send(.inputAudioAppend(EngineRig.loud))
            }
            await rig.engine.note(.confirmCard(isWaiting: true))
            await rig.engine.interrupt()
            await rig.engine.close(timeout: nil)
            await rig.speaker.lateSound()
            #expect(await rig.engine.isIdle)
            #expect(rig.events.count == count)
        }
    }

    @Test("Close while the user talks stops the recognition")
    func closeWhileHearing() async throws {
        let rig = EngineRig()
        try await rig.open(.held)
        try await until("hearing") { rig.hearing.frames.count == 1 }
        await rig.engine.close(timeout: nil)
        try await until("stopped") { rig.hearing.cancelled == 1 }
        #expect(await rig.engine.isIdle)
    }

    @Test("Many small events at the commit point: the session gets each one")
    func noEventIsLost() async throws {
        let rig = EngineRig()
        try await rig.open(.latched)
        try await rig.say("Show the results in a table.")
        try await rig.request(1)
        rig.responses.answer(.callStarted(itemID: "fc_1", callID: "call_1", name: "show_view"))
        for _ in 0..<2_000 {
            rig.responses.answer(.callArgumentsDelta(itemID: "fc_1", delta: "x"))
        }
        rig.responses.answer(
            .call(callID: "call_1", name: "show_view", argumentsJSON: "{}"),
            .completed(ScriptedResponses.usage))
        try await rig.frames(EngineRig.quiet, 40)
        try await rig.wait("call") { _ in rig.callNames == ["show_view"] }
        let deltas = rig.events.filter {
            if case .functionCallArgumentsDelta = $0 { true } else { false }
        }
        #expect(deltas.count == 2_000)
    }
}
