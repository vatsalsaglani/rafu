import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// `VoiceSession` with the real engine of this Mac. Only the recognition, the
/// voice and OpenAI are written by the test, and the test moves the time.
@MainActor
private final class SessionRig {
    let clock = VoiceStepClock()
    let hearing = ScriptedHearing()
    let speaker = ScriptedSpeaker()
    let responses = ScriptedResponses()
    let audio = FakeVoiceAudio()
    let confirm = ConfirmProbe()
    let voice: VoiceSession
    private(set) var engine: VoiceTextEngine?
    private let suite = TestDefaultsSuite.name("dev.rafu.voice-text-session")

    init() {
        UserDefaults(suiteName: suite)?.set("local", forKey: VoicePreferences.engineKey)
        let (audio, clock) = (audio, clock)
        let services = VoiceTextEngineServices(
            hearing: hearing, speaker: speaker, responses: responses, clock: clock.clock)
        let box = Box()
        var dependencies = VoiceSession.Dependencies(
            makeEngine: {
                let engine = VoiceTextEngine(context: $0, services: services)
                box.rig?.engine = engine
                return engine
            },
            openAIKey: { "test-key" }, requestMicrophone: { true },
            makeAudio: { (audio, audio) }, preferences: VoicePreferences(suiteName: suite),
            costSuiteName: suite)
        dependencies.target = { nil }
        dependencies.workspaces = { [] }
        dependencies.runsClock = false
        dependencies.startTimeout = TestPolling.deadline
        dependencies.closeTimeout = TestPolling.deadline
        dependencies.presentConfirm = confirm.presenter
        dependencies.refreshModels = { _ in }
        dependencies.meetingBlocksVoice = { false }
        let base = ContinuousClock.now
        dependencies.now = { base + clock.now }
        voice = VoiceSession(dependencies: dependencies)
        box.rig = self
    }

    deinit { TestDefaultsSuite.remove(suite) }

    private final class Box { weak var rig: SessionRig? }

    /// Holds the key for one utterance.
    func hold(_ text: String) async throws {
        let count = hearing.ended
        hearing.next(text)
        voice.beginHold()
        try await until("the microphone") { self.voice.isMicOpen && self.audio.isCapturing }
        for _ in 0..<10 { audio.push(ScriptedSpeaker.loud(milliseconds: 20)) }
        voice.endHold()
        try await until("heard") { self.hearing.ended == count + 1 }
    }

    func pass(_ duration: Duration) async throws {
        let engine = try #require(engine)
        let end = clock.now + duration
        while let next = await engine.nextTimer, next <= end {
            // The session reads the same clock when it gets a block of sound.
            clock.move(to: min(end, max(next, clock.now)))
            try await until("timer") { await engine.nextTimer.map { $0 > next } ?? true }
        }
        clock.move(to: end)
    }
}

@Suite(
    "Voice session with the engine of this Mac",
    .enabled(if: VoicePreferences.isLocalEngineSupported, "The local engine needs macOS 26"))
@MainActor
struct VoiceTextEngineSessionTests {
    @Test("A spoken request runs a tool, speaks the answer, costs dollars and leaves nothing")
    func wholeTurn() async throws {
        let rig = SessionRig()
        let voice = rig.voice
        try await rig.hold("What is the state of my voice session?")
        try await until("request") { rig.responses.count == 1 }
        try await until("thinking") { voice.blobState == .thinking }
        rig.responses.call("voice_status", id: "call_1")
        // The session runs the real tool and sends the result.
        try await until("second request") { rig.responses.count == 2 }
        #expect(rig.responses.text(1).contains("speech on this Mac"))
        #expect(voice.timeline.events.contains { $0.title == "voice_status" })
        rig.responses.say("The voice session is open.")
        try await until("speaking") { voice.blobState == .speaking }
        try await until("sound") { await rig.engine?.isMakingSound == false }
        try await until("caption") { voice.liveCaption?.text == "The voice session is open." }
        try await rig.pass(.seconds(2))
        // The time of the test can be faster than the events, so all of the
        // silence can come at one instant. The clock of the session ends the
        // reply then, as on a busy Mac.
        try await until("the end of the reply") {
            voice.tick(at: voice.sessionElapsed + .milliseconds(1_100))
            return voice.blobState != .speaking && rig.audio.enqueued == 5 + 7
        }
        // Two requests of 100 new, 900 cached and 10 output tokens.
        let dollars = VoiceTextPrice.terra.dollars(input: 1_000, cached: 900, output: 10)
        #expect(abs(voice.costStore.monthlyCost - 2 * dollars) < 0.000_001)
        let engine = try #require(rig.engine)
        await voice.close()
        #expect(await engine.isIdle)
        #expect(!voice.hasOpenSession && rig.responses.isClosed)
    }

    @Test("A spoken yes confirms the card, and other words keep it")
    func spokenConfirm() async throws {
        let rig = SessionRig()
        let voice = rig.voice
        try await rig.hold("Start Codex.")
        try await until("request") { rig.responses.count == 1 }
        let request = VoiceConfirmRequest(appTool: "test", title: "Start Codex?", summary: ["One"])
        let answer = Task { await voice.confirm(request) }
        try await until("card") { voice.pendingConfirm != nil }
        // The note to the engine and the words of the user come in this order.
        try await until("note") { await rig.engine?.isCardWaiting == true }
        rig.clock.move(to: rig.clock.now + .seconds(2))
        try await rig.hold("What is this?")
        try await until("tip") { voice.hint == VoiceEngineProblem.answerCard.words }
        #expect(voice.pendingConfirm != nil)
        rig.clock.move(to: rig.clock.now + .seconds(2))
        try await rig.hold("Yes.")
        #expect(await answer.value == .allowOnce)
        // Nothing of it went to OpenAI.
        #expect(rig.responses.count == 1)
        await voice.close()
    }

    @Test("A reply with no sound for a second is over, also with no silent block")
    func silentReply() async throws {
        let rig = SessionRig()
        try await rig.hold("Tell me a story.")
        try await until("request") { rig.responses.count == 1 }
        rig.responses.answer(.textDelta("Two words. "))
        try await until("sound") { rig.audio.enqueued == 2 && rig.voice.blobState == .speaking }
        rig.voice.tick(at: rig.voice.sessionElapsed + .milliseconds(900))
        #expect(rig.voice.blobState == .speaking)
        rig.voice.tick(at: rig.voice.sessionElapsed + .milliseconds(1_100))
        #expect(rig.voice.blobState != .speaking)
        await rig.voice.close()
    }

    @Test("Stop Speaking ends the answer and empties the ring")
    func stopSpeaking() async throws {
        let rig = SessionRig()
        try await rig.hold("Tell me a story.")
        try await until("request") { rig.responses.count == 1 }
        rig.responses.answer(.textDelta("Once there was a board. And then "))
        try await until("speaking") { rig.voice.blobState == .speaking }
        rig.voice.stopSpeaking()
        try await until("cancelled") { rig.responses.cancelled == [0] }
        try await until("quiet") { await rig.engine?.nextTimer == nil }
        // A block that was on its way can start the reply again for a moment.
        // The engine clears it.
        try await until("cleared") { rig.voice.blobState != .speaking }
        #expect(rig.audio.flushes >= 2)
        await rig.voice.close()
    }
}
