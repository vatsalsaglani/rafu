import AVFoundation
import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// The voice and the recognition of this Mac, with sound in memory only: no
/// microphone, no speaker and no download. They skip themselves on a Mac with
/// no English speech files, and on CI, where the speech services of a hosted
/// Mac are not known.
private enum MacSpeech {
    static let isHosted = ProcessInfo.processInfo.environment["CI"] != nil

    static func canSpeak() -> Bool { !isHosted && VoiceAppleSpeaker.voice(nil) != nil }

    static func canHear() async -> Bool {
        guard canSpeak(), #available(macOS 26, *) else { return false }
        return (try? await VoiceAppleHearing().prepare()) != nil
    }

    /// The sound comes on the main thread, and a full test run keeps that busy
    /// for a long time.
    static func speaker(_ voiceID: String? = nil) -> VoiceAppleSpeaker {
        VoiceAppleSpeaker(voiceID: voiceID, limit: TestPolling.deadline)
    }

    static func sound(_ text: String, _ speaker: VoiceAppleSpeaker) async -> Data {
        let sound = Mutex(Data())
        await speaker.speak(VoiceSentence(text)) { piece in sound.withLock { $0.append(piece) } }
        return sound.withLock { $0 }
    }

    static func frames(_ sound: Data) -> [Data] {
        let size = VoiceAudioFormat.inputFrameBytes
        return stride(from: 0, to: sound.count - size + 1, by: size).map {
            Data(sound[$0..<$0 + size])
        }
    }

    static func seconds(_ sound: Data) -> Double {
        Double(sound.count / 2) / VoiceAudioFormat.sampleRate
    }
}

@Suite("Voice and recognition of this Mac", .serialized)
struct VoiceAppleSpeechTests {
    @Test(
        "Each sentence has its whole sound, also when two come together",
        .enabled(if: MacSpeech.canSpeak()))
    func sentences() async {
        let speaker = MacSpeech.speaker()
        let first = "There are three agents on the board."
        let second = "Codex runs the tests now."
        async let one = MacSpeech.sound(first, speaker)
        async let two = MacSpeech.sound(second, speaker)
        let sounds = await [one, two]
        for sound in sounds {
            // `write` alone gives nothing for a text that comes during another.
            #expect(MacSpeech.seconds(sound) > 0.8 && MacSpeech.seconds(sound) < 6)
            #expect(VoiceAudioLevel.rms(pcm16: sound) > VoiceAudioFormat.audibleOutputRMS)
        }
        // The same text gives the same length: no piece is lost.
        let again = await MacSpeech.sound(first, speaker)
        #expect(abs(MacSpeech.seconds(again) - MacSpeech.seconds(sounds[0])) < 0.2)
        #expect(MacSpeech.seconds(await MacSpeech.sound("***", speaker)) < 0.5)
    }

    @Test(
        "A stopped sentence does not take the next one with it", .enabled(if: MacSpeech.canSpeak()))
    func stop() async throws {
        let speaker = MacSpeech.speaker("no.such.voice")
        let long = String(repeating: "This is a long sentence about the board. ", count: 20)
        let pieces = Mutex(0)
        let task = Task {
            await speaker.speak(VoiceSentence(long)) { _ in pieces.withLock { $0 += 1 } }
        }
        try await until("first sound") { pieces.withLock { $0 } > 0 }
        task.cancel()
        let next = await MacSpeech.sound("The new answer is here.", speaker)
        #expect(MacSpeech.seconds(next) > 0.8)
        await task.value
    }

    @Test(
        "Rafu understands made speech, with partial text on the way",
        .enabled { await MacSpeech.canHear() })
    func hear() async throws {
        guard #available(macOS 26, *) else { return }
        let speaker = MacSpeech.speaker()
        let sound = await MacSpeech.sound(
            "How many agent requests are waiting for approval?", speaker)
        let (frames, input) = AsyncStream.makeStream(of: Data.self)
        for frame in MacSpeech.frames(sound) { input.yield(frame) }
        input.finish()
        let partials = Mutex<[String]>([])
        let text = try await VoiceAppleHearing().hear(frames) { text in
            partials.withLock { $0.append(text) }
        }
        let words = text.lowercased()
        #expect(words.contains("requests") && words.contains("waiting"), "\(text)")
        #expect(partials.withLock { $0.last } == text)
        #expect(partials.withLock { $0.count } > 1)
    }

    @Test(
        "Silence has no words, and a cancelled recognition ends",
        .enabled { await MacSpeech.canHear() })
    func silenceAndCancel() async throws {
        guard #available(macOS 26, *) else { return }
        let (quiet, input) = AsyncStream.makeStream(of: Data.self)
        for _ in 0..<50 { input.yield(Data(count: VoiceAudioFormat.inputFrameBytes)) }
        input.finish()
        #expect(try await VoiceAppleHearing().hear(quiet) { _ in } == "")
        let (open, openInput) = AsyncStream.makeStream(of: Data.self)
        openInput.yield(Data(count: VoiceAudioFormat.inputFrameBytes))
        let task = Task { try await VoiceAppleHearing().hear(open) { _ in } }
        task.cancel()
        _ = await task.result
    }

    @Test(
        "The whole engine: made speech in, a text request, and the voice of this Mac out",
        .enabled { await MacSpeech.canHear() })
    func wholeEngine() async throws {
        guard #available(macOS 26, *) else { return }
        let question = await MacSpeech.sound(
            "Show me the open boards.", MacSpeech.speaker())
        let responses = ScriptedResponses()
        let engine = VoiceTextEngine(
            context: VoiceEngineContext(
                kind: .local, apiKey: "test-key",
                preferences: VoicePreferences(
                    suiteName: TestDefaultsSuite.name("dev.rafu.voice-apple")),
                supportsBargeIn: { false }, agentNames: { ["Terra"] }),
            services: VoiceTextEngineServices(
                hearing: VoiceAppleHearing(), speaker: MacSpeech.speaker(),
                responses: responses))
        let audible = Mutex(0)
        let reply = Mutex("")
        let reader = Task {
            for await event in engine.events {
                switch event {
                case .outputAudioDelta(let pcm)
                where VoiceAudioLevel.rms(pcm16: pcm) > VoiceAudioFormat.audibleOutputRMS:
                    audible.withLock { $0 += 1 }
                case .outputTranscriptDelta(let text, _, _):
                    reply.withLock { $0 += text }
                default: break
                }
            }
        }
        try await engine.start()
        try await engine.send(
            .sessionStart(
                VoiceSessionPlan.start(
                    persona: .rafu, model: .default, backend: .terra, tools: [])))
        await engine.note(.microphone(.held))
        try await engine.send(.inputAudioUnmute)
        for frame in MacSpeech.frames(question) { try await engine.send(.inputAudioAppend(frame)) }
        try await engine.send(.inputAudioMute)
        try await until("request") { responses.count == 1 }
        #expect(responses.text(0).lowercased().contains("open boards"), "\(responses.text(0))")
        responses.say("Two boards are open.")
        try await until("the end of the reply") {
            let timer = await engine.nextTimer
            let isMaking = await engine.isMakingSound
            return audible.withLock { $0 } > 5 && timer == nil && !isMaking
        }
        #expect(reply.withLock { $0 } == "Two boards are open.")
        await engine.close(timeout: nil)
        await reader.value
        #expect(await engine.isIdle)
    }
}

@Suite("Voice sound formats")
struct VoicePCMConverterTests {
    @Test("Small pieces give the same length as the whole sound, and a tone stays a tone")
    func pieces() throws {
        let input = try #require(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1,
                interleaved: false))
        let output = try #require(VoicePCMConverter.voiceFormat)
        let converter = try #require(VoicePCMConverter(from: input, to: output))
        let step = 440.0 * 2 * Double.pi / 22_050
        let samples: [Float] = (0..<22_050).map { index in Float(0.5 * sin(step * Double(index))) }
        var sound = Data()
        for start in stride(from: 0, to: samples.count, by: 213) {
            let piece = samples[start..<min(samples.count, start + 213)]
            if let buffer = converter.convert(piece.withUnsafeBytes { Data($0) }) {
                sound.append(VoicePCMConverter.data(buffer))
            }
        }
        if let buffer = converter.finish() { sound.append(VoicePCMConverter.data(buffer)) }
        #expect(abs(sound.count / 2 - 24_000) < 100)
        // 0.5 of the full scale, as RMS.
        let expected = 0.5 * 32_768 / 2.0.squareRoot()
        #expect(abs(VoiceAudioLevel.rms(pcm16: sound) - expected) < 200)
    }

    @Test("Bytes that are no whole sample, and more than one channel, give no sound")
    func badInput() throws {
        let voice = try #require(VoicePCMConverter.voiceFormat)
        let same = try #require(VoicePCMConverter(from: voice, to: voice))
        #expect(same.convert(Data()) == nil && same.convert(Data([1])) == nil)
        #expect(same.convert(Data([1, 2])).map(VoicePCMConverter.data) == Data([1, 2]))
        let stereo = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        #expect(VoicePCMConverter(from: stereo, to: voice) == nil)
    }
}
