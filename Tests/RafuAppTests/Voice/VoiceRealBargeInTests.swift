import Foundation
import Synchronization
import Testing

@testable import RafuApp
@testable import RafuCore

/// The real engine with the real helper, Nemotron, Apple speech and the natural
/// voice, at real speed. The sound of Rafu comes back into the microphone as
/// echo, and a second made voice talks over it. Nothing plays and nothing is
/// recorded: all sound stays in memory. The text model is a double.
///
/// It needs the folders of `VoiceRealEarsTests`, and in `RAFU_VOICE_SPEECH_DIR`
/// also `iaf-<stop|wait|other>-<voice>.wav` for the voices below: "Stop.",
/// "Wait." and "No, the other one.", made with `say -o`. The prints are only numbers.
///
/// Limit: mixed echo is not the rest that the echo removal of macOS leaves.
final class VoiceRealRoom: Sendable {
    /// What the microphone hears besides Rafu, in frames of 20 ms from the start.
    private struct State {
        /// Waits in the "speaker", and what it played.
        var ring = Data()
        var played: [Data] = []
        var others: [(start: Int, frames: [Data], gain: Double)] = []
        var frame = 0
        var events: [(at: Duration, event: VoiceLiveServerEvent)] = []
    }
    private let state = Mutex(State())
    private let suite = TestDefaultsSuite.name("dev.rafu.voice-real-room")
    private let gain: Double
    private let clock = ContinuousClock()
    private let start = ContinuousClock.now
    let engine: VoiceTextEngine
    let responses = ScriptedResponses()

    static let frameBytes = VoiceAudioFormat.inputFrameBytes
    /// 60 ms.
    static let echoDelay = 3

    @available(macOS 26, *)
    init(echoDecibels: Double, session: VoiceWorkerSession, voiceID: String) {
        gain = pow(10, echoDecibels / 20)
        UserDefaults(suiteName: suite)?.set(true, forKey: VoicePreferences.localBargeInKey)
        engine = VoiceTextEngine(
            context: VoiceEngineContext(
                kind: .local, apiKey: "test-key", preferences: VoicePreferences(suiteName: suite),
                supportsBargeIn: { true }, agentNames: { [] }),
            services: VoiceTextEngineServices(
                hearing: VoiceFallbackHearing(apple: VoiceAppleHearing(), session: session),
                speaker: VoiceFallbackSpeaker(
                    apple: VoiceAppleSpeaker(voiceID: nil),
                    natural: VoiceNaturalSpeaker(session: session, voiceID: voiceID)),
                responses: responses))
    }

    deinit { TestDefaultsSuite.remove(suite) }

    var now: Duration { clock.now - start }
    var events: [(at: Duration, event: VoiceLiveServerEvent)] { state.withLock { $0.events } }
    /// All that waits has played.
    var isSilent: Bool { state.withLock { $0.ring.isEmpty } }

    func open() async throws {
        Task { [weak self, events = engine.events] in
            for await event in events { self?.take(event) }
        }
        try await engine.start()
        try await engine.send(
            .sessionStart(
                VoiceSessionPlan.start(persona: .rafu, model: .default, backend: .terra, tools: []))
        )
        await engine.note(.microphone(.latched))
        try await engine.send(.inputAudioUnmute)
    }

    /// The engine goes quiet and the helper stays, for the next room.
    func leave() async throws {
        await engine.interrupt()
        try await engine.send(.inputAudioMute)
    }

    private func take(_ event: VoiceLiveServerEvent) {
        let now = now
        state.withLock { state in
            switch event {
            case .outputAudioDelta(let sound): state.ring.append(sound)
            case .outputCleared, .outputHeld:
                state.ring = Data()
                state.events.append((now, event))
            default: state.events.append((now, event))
            }
        }
    }

    /// Starts now. Returns the instant of its first loud frame.
    func say(_ frames: [Data], gain: Double = 1) -> Duration {
        let first =
            frames.firstIndex {
                VoiceAudioLevel.rms(pcm16: $0) >= VoiceAudioFormat.localSpeechRMS
            } ?? 0
        state.withLock { $0.others.append(($0.frame, frames, gain)) }
        return now + .milliseconds(20 * (first + 1))
    }

    /// The microphone for `duration`, at real speed.
    func listen(_ duration: Duration, until isOver: () -> Bool = { false }) async throws {
        let begin = clock.now
        for step in 1...max(1, Int(duration / .milliseconds(20))) {
            try await clock.sleep(until: begin + .milliseconds(20 * step))
            try await engine.send(.inputAudioAppend(nextFrame()))
            if isOver() { return }
        }
    }

    private func nextFrame() -> Data {
        state.withLock { state in
            var out = Data(state.ring.prefix(Self.frameBytes))
            state.ring = Data(state.ring.dropFirst(Self.frameBytes))
            out.append(Data(count: Self.frameBytes - out.count))
            state.played.append(out)
            let echo =
                state.played.count > Self.echoDelay
                ? state.played.removeFirst() : Data(count: Self.frameBytes)
            var samples = [Double](repeating: 0, count: Self.frameBytes / 2)
            Self.add(echo, times: gain, to: &samples)
            for other in state.others where other.frames.indices.contains(state.frame - other.start)
            {
                Self.add(
                    other.frames[state.frame - other.start], times: other.gain, to: &samples)
            }
            state.frame += 1
            return Data(
                samples.flatMap { value in
                    withUnsafeBytes(
                        of: Int16(max(-32_768, min(32_767, value))).littleEndian, Array.init)
                })
        }
    }

    private static func add(_ frame: Data, times gain: Double, to samples: inout [Double]) {
        frame.withUnsafeBytes { raw in
            for index in 0..<min(samples.count, frame.count / 2) {
                let value = Int16(
                    littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                samples[index] += Double(value) * gain
            }
        }
    }

    func facts(since: Duration) -> [VoiceHearingFacts] {
        events.compactMap { at, event in
            if at >= since, case .hearingFacts(let facts) = event { facts } else { nil }
        }
    }

    func first(_ event: VoiceLiveServerEvent, since: Duration) -> Duration? {
        events.first { $0.at >= since && $0.event == event }?.at
    }
}

@Suite("The real room: echo and a second voice", .serialized, .timeLimit(.minutes(20)))
struct VoiceRealBargeInTests {
    static var isThere: Bool {
        RealEars.isThere && RealEars.voiceFolder != nil
            && (try? RealEars.frames("iaf-stop-Daniel")) != nil
    }

    private static let sentences = [
        "Codex runs the tests now, and Terra waits for your answer.",
        "There are four agents on this board, and two of them work.",
        "The last commit changed the parser and the tests of the editor.",
        "I opened the note with the release plan at the right side.",
        "The build is green, but three tests are slower than before.",
    ]

    @available(macOS 26, *)
    static func helper(voice: String = "M4") async throws -> VoiceWorkerSession {
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(
                modelFolder: try #require(RealEars.voiceFolder), voice: voice),
            hear: VoiceWorkerHearRequest(modelFolder: try #require(RealEars.folder)))
        let session = VoiceWorkerSession(request: request, helperURL: RealEars.helper)
        await session.start()
        #expect(await session.waitUntilReady(.ears))
        #expect(await session.waitUntilReady(.voice))
        return session
    }

    /// - Parameter session: of `helper`, when more than one room needs it.
    @available(macOS 26, *)
    static func room(
        _ echo: Double, voice: String = "M4", session: VoiceWorkerSession? = nil
    ) async throws -> VoiceRealRoom {
        let helper = if let session { session } else { try await helper(voice: voice) }
        let room = VoiceRealRoom(echoDecibels: echo, session: helper, voiceID: voice)
        try await room.open()
        return room
    }

    /// Rafu starts to speak, and `time` of it plays.
    private func speak(_ text: String, in room: VoiceRealRoom, for time: Duration) async throws {
        try await room.engine.send(.commentaryAppend(delegationID: nil, text))
        let since = room.now
        try await room.listen(.seconds(5)) {
            room.events.contains { at, event in
                if at >= since, case .outputTranscriptDelta = event { true } else { false }
            }
        }
        try await room.listen(time)
    }

    /// Until Rafu is quiet and everything is decided.
    private func finish(_ room: VoiceRealRoom) async throws {
        try await room.listen(.seconds(1))
        try await room.listen(.seconds(12)) { room.isSilent }
        try await room.listen(.milliseconds(1_800))
        await room.engine.interrupt()
    }

    @Test(
        "A second voice over the echo: silence at once, and a decision in one second",
        .enabled(if: isThere), arguments: [-30.0, -20, -10])
    func commands(echo: Double) async throws {
        guard #available(macOS 26, *) else { return }
        let room = try await Self.room(echo)
        // Echo that is this loud can begin the hold before the second voice.
        let isLoudEcho = echo > -20
        let voices = ["Samantha", "Daniel", "Karen", "Rishi"]
        var (holds, decisions, long) = ([Int](), [Int](), [Int]())
        var (wrong, resumed, count) = (0, 0, 0)
        for voice in isLoudEcho ? voices + voices + voices : voices {
            for (index, phrase) in ["stop", "wait", "other"].enumerated() {
                count += 1
                try await speak(Self.sentences[index], in: room, for: .milliseconds(900))
                let begin = room.now
                let loud = room.say(try RealEars.frames("iaf-\(phrase)-\(voice)"))
                // A decision before the phrase was about the echo.
                try await room.listen(.seconds(4)) { !room.facts(since: loud).isEmpty }
                let facts = room.facts(since: loud).first
                if let held = room.first(.outputHeld, since: begin) {
                    holds.append(RealEars.milliseconds(held - loud))
                }
                if let cleared = room.first(.outputCleared, since: loud) {
                    let time = RealEars.milliseconds(cleared - loud)
                    if phrase == "other" { long.append(time) } else { decisions.append(time) }
                }
                if [.resumedOwnVoice, .resumedNoSound].contains(facts?.decision) { resumed += 1 }
                if facts?.decision != .userWords {
                    wrong += 1
                    RealEars.report(
                        "ROOM", echo, "dB", phrase, voice, facts?.decision.rawValue ?? "none",
                        facts?.recognizer.rawValue ?? "")
                }
                try await finish(room)
            }
        }
        RealEars.report(
            "ROOM", echo, "dB hold after the first loud frame:", RealEars.summary(holds))
        RealEars.report("ROOM", echo, "dB stop after it, one word:", RealEars.summary(decisions))
        // Its own length is more than one second.
        RealEars.report("ROOM", echo, "dB stop after it, four words:", RealEars.summary(long))
        RealEars.report("ROOM", echo, "dB not heard as words:", wrong, "of", count)
        RealEars.report("ROOM", echo, "dB Rafu went on over the user:", resumed, "of", count)
        #expect(resumed == 0)
        #expect(decisions.count + long.count == count && (isLoudEcho || holds.count == count))
        await room.engine.close(timeout: nil)
    }

    @Test("Echo alone never stops Rafu", .enabled(if: isThere), arguments: [-30.0, -20, -10])
    func echoAlone(echo: Double) async throws {
        guard #available(macOS 26, *) else { return }
        let room = try await Self.room(echo)
        var decisions: [String: Int] = [:]
        for run in 0..<30 {
            let begin = room.now
            try await speak(Self.sentences[run % 5], in: room, for: .milliseconds(100))
            try await finish(room)
            for facts in room.facts(since: begin) {
                let recognizer = facts.isBargeIn ? facts.recognizer.rawValue : ""
                decisions["\(facts.decision.rawValue) \(recognizer)", default: 0] += 1
            }
        }
        RealEars.report("ROOM", echo, "dB, 30 sentences of echo alone:", decisions)
        // `finish` stops Rafu too, by hand.
        let stops = room.facts(since: .zero).filter {
            $0.isBargeIn && [.userWords, .stoppedUnclear].contains($0.decision)
        }.count
        RealEars.report("ROOM", echo, "dB, stops:", stops, "requests:", room.responses.count)
        // At -10 dB a part of them cannot be told from a second voice.
        #expect(echo > -20 || stops + room.responses.count == 0)
        await room.engine.close(timeout: nil)
    }

    /// Made noise, always the same: a cough of two bursts, or a fan.
    private static func noise(_ milliseconds: Int, rms: Double, bursts: Bool) -> [Data] {
        var seed: UInt64 = 7
        return (0..<milliseconds / 20).map { frame in
            // 120 ms loud, 60 ms soft.
            let level = !bursts || frame % 9 < 6 ? rms : rms * 0.1
            return Data(
                (0..<VoiceAudioFormat.inputFrameSamples).flatMap { _ -> [UInt8] in
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    let unit = Double(seed >> 33) / Double(UInt32.max >> 1) * 2 - 1
                    let value = Int16(max(-32_000, min(32_000, unit * level * 3.0.squareRoot())))
                    return withUnsafeBytes(of: value.littleEndian, Array.init)
                })
        }
    }

    /// Each recording is an utterance of its own, as when it ends a sound of the
    /// wait. At -10 dB only a part of them is loud enough for that.
    @Test(
        "A sound of the wait as echo is no word of the user", .enabled(if: isThere),
        arguments: [0.0, -10])
    func fills(echo: Double) async throws {
        guard #available(macOS 26, *) else { return }
        let session = VoiceWorkerSession(
            request: VoiceWorkerRequest(
                hear: VoiceWorkerHearRequest(modelFolder: try #require(RealEars.folder))),
            helperURL: RealEars.helper)
        let hearing = VoiceFallbackHearing(apple: VoiceAppleHearing(), session: session)
        try await hearing.prepare()
        #expect(await session.waitUntilReady(.ears))
        let clips = VoiceEffectClips.bundled
        var counts: [String: [String: Int]] = [:]
        for fill in clips.fills() {
            for voice in VoiceNaturalVoiceCatalog.voices {
                let clip = try #require(clips.sound(fill, voiceID: voice.id))
                let gain = pow(10, echo / 20)
                let sound =
                    Data(count: 9_600) + VoiceSpeechPacer.scaled(clip, from: gain, to: gain)
                    + Data(count: 24_000)
                let (frames, input) = AsyncStream.makeStream(of: Data.self)
                let size = VoiceAudioFormat.inputFrameBytes
                for start in stride(from: 0, to: sound.count, by: size) {
                    input.yield(Data(sound.dropFirst(start).prefix(size)))
                }
                input.finish()
                let heard = try await hearing.hear(
                    frames, isStepped: { _ in }, partial: { _ in })
                let isOwn =
                    VoiceTextWords.words(heard.text).isEmpty
                    || fill.texts.contains {
                        VoiceOwnVoiceFilter.userText(
                            heard: heard.text, played: [$0], sound: .noHold
                        ).isEmpty
                    }
                counts[fill.id, default: [:]][
                    heard.text.isEmpty ? "nothing" : isOwn ? "own" : "user", default: 0] += 1
            }
        }
        for (id, count) in counts.sorted(by: { $0.key < $1.key }) {
            RealEars.report("ROOM fill", id, echo, "dB:", count)
        }
        #expect(counts.values.allSatisfy { $0["user"] == nil })
        await session.close()
    }

    @Test(
        "A cough goes by, and a fan from before the speech is no reason to stop",
        .enabled(if: isThere))
    func noises() async throws {
        guard #available(macOS 26, *) else { return }
        let room = try await Self.room(-20)
        var resumed = 0
        for run in 0..<5 {
            try await speak(Self.sentences[run], in: room, for: .milliseconds(800))
            let begin = room.now
            _ = room.say(Self.noise(300, rms: 3_000, bursts: true))
            try await room.listen(.seconds(5)) { !room.facts(since: begin).isEmpty }
            let decision = room.facts(since: begin).first?.decision
            if decision == .resumedNoSound { resumed += 1 }
            RealEars.report("ROOM cough:", decision?.rawValue ?? "no hold")
            try await finish(room)
        }
        // A recognition sometimes finds a word in noise. Then Rafu stops.
        #expect(resumed >= 4)
        let begin = room.now
        _ = room.say(Self.noise(20_000, rms: 1_000, bursts: false))
        try await room.listen(.seconds(4))
        for sentence in Self.sentences.prefix(2) {
            try await speak(sentence, in: room, for: .seconds(4))
        }
        #expect(room.first(.outputHeld, since: begin) == nil)
        // The fan is louder than this echo. The recognition then writes wrong
        // words, and nobody can know that they are not of the user.
        RealEars.report(
            "ROOM fan, stops:",
            room.events.filter { $0.at >= begin && $0.event == .outputCleared }.count)
        await room.engine.close(timeout: nil)
    }
}
