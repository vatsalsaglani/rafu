import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// The natural voice with a helper that the test plays, and a voice of macOS
/// that only writes down what it gets. No process and no sound.
private final class NaturalRig: Sendable {
    let launcher = FakeWorkerLauncher()
    let apple = ScriptedSpeaker()
    let sound = Mutex([Data]())
    let health = Mutex([VoiceNaturalSpeaker.Health]())

    func speaker(helperURL: URL? = URL(filePath: "/tmp/fake-helper")) -> VoiceNaturalSpeaker {
        VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "M2", helperURL: helperURL,
            launcher: launcher, environment: [:],
            onHealth: { [self] value in health.withLock { $0.append(value) } })
    }

    func fallback() -> VoiceFallbackSpeaker {
        VoiceFallbackSpeaker(apple: apple, natural: speaker())
    }

    var piece: @Sendable (Data) async -> Void {
        { data in self.sound.withLock { $0.append(data) } }
    }

    var sounds: [Data] { sound.withLock { $0 } }

    func helper(_ index: Int = 0) async -> FakeWorkerConnection {
        await launcher.waitForLaunches(index + 1)
        let helper = await launcher.connection(index)
        await helper.waitForRequest()
        return helper
    }

    func ready(_ speaker: VoiceNaturalSpeaker) async -> FakeWorkerConnection {
        await speaker.start()
        let helper = await helper()
        helper.send([.ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)])
        #expect(await speaker.waitUntilReady())
        return helper
    }

    func ready(_ speaker: VoiceFallbackSpeaker) async throws -> FakeWorkerConnection {
        await speaker.prepare()
        let helper = await helper()
        helper.send([.ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)])
        try await until("ready") { self.health.withLock { $0.contains(.ready) } }
        return helper
    }
}

extension FakeWorkerConnection {
    fileprivate func send(_ messages: [VoiceWorkerMessage]) {
        for message in messages { emitRaw(try! VoiceWorkerFrameReader.encode(message)) }
    }

    /// The frames after the request line.
    fileprivate var messages: [VoiceWorkerMessage] {
        var reader = VoiceWorkerFrameReader()
        return writes.dropFirst().flatMap { (try? reader.append($0)) ?? [] }
    }

    fileprivate var speaks: [(id: UInt32, text: String)] {
        messages.compactMap { if case .speak(let id, let text) = $0 { (id, text) } else { nil } }
    }

    fileprivate var cancels: [UInt32] {
        messages.compactMap { if case .cancelSpeak(let id) = $0 { id } else { nil } }
    }

    /// 100 ms of sound, and the end of the piece.
    fileprivate func make(_ id: UInt32, _ result: VoiceWorkerMessage.PieceResult = .made) {
        let samples = Data(
            (0..<4_410).flatMap { _ in
                withUnsafeBytes(of: Float(0.25).bitPattern.littleEndian, Array.init)
            })
        send([.sound(id: id, samples: samples), .pieceEnd(id: id, result: result)])
    }

    /// Answers the newest `speak` as soon as `count` of them are there.
    fileprivate func answer(_ count: Int) async throws {
        try await until("piece \(count)") { self.speaks.count == count }
        make(speaks[count - 1].id)
    }
}

/// The real helper and the real files, when a developer names the folder that
/// holds `supertonic-3/`. Sound in memory only.
private enum RealVoice {
    static let folder = ProcessInfo.processInfo.environment["RAFU_VOICE_MODEL_DIR"]
    static let helper = URL(filePath: FileManager.default.currentDirectoryPath)
        .appending(path: ".build/debug/RafuMeetingsWorker")
    static var isThere: Bool {
        folder != nil && FileManager.default.isExecutableFile(atPath: helper.path)
    }
}

@Suite("The natural voice and its fallback")
struct VoiceNaturalSpeakerTests {
    /// Two pieces: `VoiceSpeechChunker` cuts it at a space.
    private static let long =
        "one two three four five six seven eight nine ten eleven twelve thirteen fourteen"

    // MARK: Start and end

    @Test("The request names the folder and the voice, and the helper starts one time")
    func request() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        await speaker.start()
        await speaker.start()
        let helper = await rig.helper()
        #expect(await !speaker.isReady)
        let request = try JSONDecoder().decode(
            VoiceWorkerRequest.self, from: #require(helper.writes.first).dropLast())
        #expect(request.speak?.modelFolder == "/tmp/voice-model" && request.speak?.voice == "M2")
        #expect(rig.launcher.specs.count == 1)
        #expect(rig.launcher.specs[0].arguments == VoiceWorkerArguments.make())
        #expect(rig.health.withLock { $0 } == [.preparing])

        let bare = rig.speaker(helperURL: nil)
        await bare.start()
        #expect(await !bare.waitUntilReady())
        #expect(rig.launcher.specs.count == 1)
    }

    @Test("The end closes the helper, and nothing holds the voice")
    func close() async throws {
        let rig = NaturalRig()
        var speaker: VoiceNaturalSpeaker? = rig.speaker()
        weak let weakSpeaker = speaker
        let helper = await rig.ready(try #require(speaker))
        await speaker?.close()
        #expect(helper.isInputClosed)
        #expect(await speaker?.isReady == false)
        await speaker?.start()
        #expect(rig.launcher.specs.count == 1)
        speaker = nil
        try await until("the voice is gone") { weakSpeaker == nil }
    }

    @Test("A voice that nobody closed ends its helper too")
    func dropped() async throws {
        let rig = NaturalRig()
        var speaker: VoiceNaturalSpeaker? = rig.speaker()
        weak let weakSpeaker = speaker
        let helper = await rig.ready(try #require(speaker))
        speaker = nil
        try await until("the voice is gone") { weakSpeaker == nil }
        #expect(helper.isInputClosed)
    }

    @Test(
        "The end of the engine closes the helper and frees the voice",
        .enabled(if: VoicePreferences.isLocalEngineSupported, "The local engine needs macOS 26"))
    func engineEnds() async throws {
        let rig = NaturalRig()
        let suite = TestDefaultsSuite.name("dev.rafu.voice-natural-engine")
        defer { TestDefaultsSuite.remove(suite) }
        var speaker: VoiceFallbackSpeaker? = rig.fallback()
        weak let weakSpeaker = speaker
        var engine: VoiceTextEngine? = VoiceTextEngine(
            context: VoiceEngineContext(
                kind: .local, apiKey: "test-key", preferences: VoicePreferences(suiteName: suite),
                supportsBargeIn: { false }, agentNames: { [] }),
            services: VoiceTextEngineServices(
                hearing: ScriptedHearing(), speaker: try #require(speaker),
                responses: ScriptedResponses(), clock: VoiceStepClock().clock))
        speaker = nil
        try await engine?.start()
        let helper = await rig.helper()
        #expect(!helper.isInputClosed)
        await engine?.close(timeout: nil)
        try await until("the helper is closed") { helper.isInputClosed }
        engine = nil
        try await until("the voice is gone") { weakSpeaker == nil }
    }

    // MARK: Sound

    @Test("Pieces go out one at a time, and their sound comes in order as 24 kHz PCM16")
    func pieces() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let helper = await rig.ready(speaker)
        let texts = VoiceSpokenText.piecesToSpeak(Self.long, for: .natural)
        #expect(texts.count == 2)
        let task = Task { await speaker.speak(VoiceSentence(Self.long), piece: rig.piece) }
        try await until("the first piece") { helper.speaks.count == 1 }
        #expect(helper.speaks[0].text == texts[0])
        helper.make(helper.speaks[0].id)
        try await helper.answer(2)
        #expect(helper.speaks[1].text == texts[1])
        #expect(await task.value == nil)
        // 100 ms each. The converter can keep a few samples.
        #expect(rig.sounds.count == 2)
        for sound in rig.sounds { #expect(abs(sound.count - 4_800) < 200) }
        // Nothing to say: no frame.
        #expect(await speaker.speak(VoiceSentence("<laugh>"), piece: rig.piece) == nil)
        #expect(helper.speaks.count == 2)
    }

    @Test("A cancel in a piece returns at once, tells the helper and drops the sound")
    func cancel() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let helper = await rig.ready(speaker)
        let first = Task { await speaker.speak(VoiceSentence(Self.long), piece: rig.piece) }
        try await until("the first piece") { helper.speaks.count == 1 }
        let id = helper.speaks[0].id
        helper.send([.sound(id: id, samples: Data(count: 4_000))])
        first.cancel()
        #expect(await first.value == nil)
        #expect(helper.cancels == [id])

        // A new sentence directly after it. The old piece ends late, as a real
        // helper does it, and nobody takes it for the new one.
        let second = Task { await speaker.speak(VoiceSentence("The new one."), piece: rig.piece) }
        try await until("the new piece") { helper.speaks.count == 2 }
        helper.make(id, .cancelled)
        helper.make(id)
        #expect(helper.speaks[1].text == "The new one." && helper.speaks[1].id != id)
        helper.make(helper.speaks[1].id)
        #expect(await second.value == nil)
        #expect(rig.sounds.count == 1)

        // Cancelled before it starts: no frame at all.
        let third = Task {
            while !Task.isCancelled { await Task.yield() }
            return await speaker.speak(VoiceSentence("Never."), piece: rig.piece)
        }
        third.cancel()
        #expect(await third.value == nil)
        #expect(helper.speaks.count == 2)
    }

    @Test("Two calls at the same time each get their own sound")
    func twoCalls() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let helper = await rig.ready(speaker)
        async let one = speaker.speak(VoiceSentence("One."), piece: rig.piece)
        async let two = speaker.speak(VoiceSentence("Two."), piece: rig.piece)
        try await until("both") { helper.speaks.count == 2 }
        for speak in helper.speaks.reversed() { helper.make(speak.id) }
        #expect(await one == nil)
        #expect(await two == nil)
        #expect(rig.sounds.count == 2)
    }

    @Test("The helper ends in a piece: that piece and the rest come back, with none of its sound")
    func helperEnds() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let helper = await rig.ready(speaker)
        let task = Task { await speaker.speak(VoiceSentence(Self.long), piece: rig.piece) }
        try await helper.answer(1)
        try await until("the second piece") { helper.speaks.count == 2 }
        helper.send([.sound(id: helper.speaks[1].id, samples: Data(count: 4_000))])
        helper.end(.signalled(9))
        #expect(await task.value == VoiceSpokenText.piecesToSpeak(Self.long, for: .natural)[1])
        #expect(rig.sounds.count == 1)
    }

    @Test("A helper that ends starts one more time, and then never again")
    func restart() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let first = await rig.ready(speaker)
        first.end(.exited(70))
        let second = await rig.helper(1)
        #expect(await !speaker.isReady)
        second.send([.ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)])
        #expect(await speaker.waitUntilReady())
        // Not a frame: the helper is not usable, and it must not stay.
        second.emitRaw(Data(repeating: 0xFF, count: 16))
        try await until("stopped") { rig.health.withLock { $0.last } == .stopped }
        #expect(second.wasTerminated)
        #expect(await !speaker.waitUntilReady())
        #expect(rig.launcher.specs.count == 2)
        #expect(
            rig.health.withLock { $0 } == [.preparing, .ready, .preparing, .ready, .stopped])
    }

    // MARK: Fallback

    @Test("The start waits for Apple only, and a reply before ready is spoken by Apple")
    func startsWithApple() async throws {
        let rig = NaturalRig()
        let voice = rig.fallback()
        // It returns, and no helper is ready.
        await voice.prepare()
        let helper = await rig.helper()
        await voice.speak(VoiceSentence("One.", reply: 1), piece: rig.piece)
        // Ready in the middle of a reply: the voice changes at the next one.
        helper.send([.ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)])
        try await until("ready") { rig.health.withLock { $0.last } == .ready }
        await voice.speak(VoiceSentence("Two.", reply: 1), piece: rig.piece)
        #expect(rig.apple.texts == ["One.", "Two."] && helper.speaks.isEmpty)
        let next = Task { await voice.speak(VoiceSentence("Three.", reply: 2), piece: rig.piece) }
        try await helper.answer(1)
        await next.value
        #expect(rig.apple.texts == ["One.", "Two."])
        await voice.close()
        #expect(helper.isInputClosed && rig.apple.closes == 1)
    }

    @Test("Apple speaks what a dead helper did not make, and the rest of that reply")
    func appleTakesOver() async throws {
        let rig = NaturalRig()
        let voice = rig.fallback()
        let helper = try await rig.ready(voice)
        let task = Task { await voice.speak(VoiceSentence(Self.long, reply: 1), piece: rig.piece) }
        try await helper.answer(1)
        try await until("the second piece") { helper.speaks.count == 2 }
        helper.end(.exited(70))
        await task.value
        let rest = VoiceSpokenText.piecesToSpeak(Self.long, for: .natural)[1]
        #expect(rig.apple.sentences == [VoiceSentence(rest, reply: 1)])

        let second = await rig.helper(1)
        second.send([.ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)])
        try await until("ready again") {
            rig.health.withLock { $0.filter { $0 == .ready }.count } == 2
        }
        await voice.speak(VoiceSentence("Same reply.", reply: 1), piece: rig.piece)
        #expect(rig.apple.texts == [rest, "Same reply."])
        let next = Task { await voice.speak(VoiceSentence("New.", reply: 2), piece: rig.piece) }
        try await second.answer(1)
        await next.value
        #expect(rig.apple.texts.count == 2)
    }

    @Test("A stopped sentence is not spoken again by Apple")
    func stopSpeaksNothing() async throws {
        let rig = NaturalRig()
        let voice = rig.fallback()
        let helper = try await rig.ready(voice)
        let task = Task { await voice.speak(VoiceSentence(Self.long, reply: 1), piece: rig.piece) }
        try await until("the first piece") { helper.speaks.count == 1 }
        task.cancel()
        await task.value
        #expect(rig.apple.texts.isEmpty && rig.sounds.isEmpty)
        #expect(helper.cancels.count == 1)
    }

    // MARK: Sound effects

    /// 24 kHz PCM16: the highest sample, against full scale.
    private static func peak(_ sound: Data) -> Double {
        stride(from: 0, to: sound.count - 1, by: 2).map {
            abs(Double(Int16(truncatingIfNeeded: Int(sound[$0]) | Int(sound[$0 + 1]) << 8)))
        }.max().map { $0 / 32_768 } ?? 0
    }

    @Test("Each voice has a short clip of each effect, below the level of its speech")
    func clips() throws {
        let clips = VoiceEffectClips.bundled
        let levels: [VoiceSoundEffect: Double] = [.laugh: 0.45, .sigh: 0.3, .breath: 0.18]
        let names = try FileManager.default.contentsOfDirectory(atPath: clips.folder.path)
        // Three effects and six sounds for the wait.
        #expect(names.filter { $0.hasSuffix(".wav") }.count == 90)
        for voice in VoiceNaturalVoiceCatalog.voices {
            let speech = try #require(VoiceEffectClips.speechPeaks[voice.id])
            for (effect, level) in levels {
                let sound = try #require(clips.sound(effect, voiceID: voice.id))
                let seconds = Double(sound.count / 2) / VoiceAudioFormat.sampleRate
                #expect((0.2...1.1).contains(seconds), "\(effect) \(voice.id)")
                #expect(Self.peak(sound) <= speech * level * 1.04, "\(effect) \(voice.id)")
                #expect(Self.peak(sound) >= speech * level * 0.9, "\(effect) \(voice.id)")
            }
        }
        #expect(clips.sound(.laugh, voiceID: "F9") == nil)
        #expect(
            VoiceEffectClips(folder: URL(filePath: "/dev/null")).sound(.laugh, voiceID: "F1") == nil
        )
        for bad in [Data(), Data("RIFF".utf8), Data(count: 100)] {
            #expect(VoiceEffectClips.samples(wave: bad) == nil)
        }
        let pcm = Data([1, 0, 2, 0])
        #expect(VoiceEffectClips.samples(wave: VoiceMacSampleSound.wave(pcm)) == pcm)
    }

    @Test("The list of the sounds for the wait: each has a clip in each voice")
    func fills() throws {
        let clips = VoiceEffectClips.bundled
        let fills = clips.fills()
        #expect(
            fills.filter { $0.kind == .thinking }.map(\.id) == ["breath", "hmm", "uh"])
        #expect(
            fills.filter { $0.kind == .tool }.map(\.id) == ["okay", "see", "check", "moment"])
        #expect(fills.filter(\.soundsLikeYes).map(\.id) == ["okay"])
        for fill in fills {
            for voice in VoiceNaturalVoiceCatalog.voices {
                let speech = try #require(VoiceEffectClips.speechPeaks[voice.id])
                let sound = try #require(clips.sound(fill, voiceID: voice.id))
                let seconds = Double(sound.count / 2) / VoiceAudioFormat.sampleRate
                #expect((0.2...1.0).contains(seconds), "\(fill.id) \(voice.id)")
                #expect(Self.peak(sound) <= speech * fill.level, "\(fill.id) \(voice.id)")
            }
        }
    }

    @Test("The list is data: a line less needs no code, and no list means no sound")
    func fillsAreData() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-fills-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appending(path: "fills.json")
        let clips = VoiceEffectClips(folder: folder)
        #expect(clips.fills().isEmpty)
        let text = try String(
            contentsOf: VoiceEffectClips.bundled.folder.appending(path: "fills.json"),
            encoding: .utf8)
        let lines = text.split(separator: "\n").filter { !$0.contains("\"uh\", \"kind\"") }
        try lines.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
        #expect(
            clips.fills().map(\.id) == ["breath", "hmm", "okay", "see", "check", "moment"])
        try Data("[{}]".utf8).write(to: list)
        #expect(clips.fills().isEmpty)
    }

    @Test("Only the natural voice makes a sound for the wait")
    func fillVoice() async throws {
        let rig = NaturalRig()
        let speaker = rig.fallback()
        let fill = try #require(VoiceEffectClips.bundled.fills().first { $0.id == "see" })
        #expect(await speaker.sound(of: fill) == nil)
        _ = try await rig.ready(speaker)
        #expect(
            await speaker.sound(of: fill) == VoiceEffectClips.bundled.sound(fill, voiceID: "M2"))
        #expect(await rig.apple.sound(of: fill) == nil)
        await speaker.close()
    }

    @Test("The clip comes before the words, and not in two answers that follow each other")
    func effect() async throws {
        let rig = NaturalRig()
        let speaker = rig.speaker()
        let helper = await rig.ready(speaker)
        let laugh = try #require(VoiceEffectClips.bundled.sound(.laugh, voiceID: "M2"))
        // Answer 2 follows 1. Answer 3 can laugh again; a sigh is another clip.
        for (index, (reply, effect, plays)) in [
            (1, VoiceSoundEffect.laugh, true), (2, .laugh, false), (2, .sigh, true),
            (3, .laugh, true), (4, .laugh, false),
        ].enumerated() {
            let before = rig.sounds.count
            let task = Task {
                await speaker.speak(
                    VoiceSentence("Good one.", reply: reply, effect: effect), piece: rig.piece)
            }
            try await helper.answer(index + 1)
            #expect(await task.value == nil)
            #expect(rig.sounds.count - before == (plays ? 2 : 1), "\(index)")
            if index == 0 { #expect(rig.sounds[0] == laugh) }
        }
        #expect(helper.speaks.allSatisfy { $0.text == "Good one." })
    }

    @Test("No clip with a stop, with a dead helper, or with the voice of macOS")
    func noEffect() async throws {
        let rig = NaturalRig()
        let voice = rig.fallback()
        let helper = try await rig.ready(voice)
        let funny = VoiceSentence("Good one.", reply: 1, effect: .laugh)
        let stopped = Task { await voice.speak(funny, piece: rig.piece) }
        try await until("the piece") { helper.speaks.count == 1 }
        stopped.cancel()
        await stopped.value
        #expect(rig.sounds.isEmpty)
        let failed = Task { await voice.speak(funny, piece: rig.piece) }
        try await until("the next piece") { helper.speaks.count == 2 }
        helper.end(.exited(70))
        await failed.value
        // Only the 200 ms of the scripted voice, and it gets no effect.
        #expect(rig.apple.sentences == [VoiceSentence("Good one.", reply: 1)])
        #expect(rig.sounds.count == 2)
    }

    @available(macOS 26, *)
    private func made(_ voiceID: String?, _ folder: URL?, _ rig: NaturalRig, helper: Bool = true)
        -> any VoiceTextSpeaking
    {
        VoiceTextEngineServices.parts(
            voiceID: voiceID, voiceFolder: folder, hearing: .automatic, hearingFolder: nil,
            helperURL: helper ? URL(filePath: "/tmp/fake-helper") : nil, launcher: rig.launcher
        ).speaker
    }

    @Test("The natural voice needs the selection, the files and the helper")
    func selection() {
        guard #available(macOS 26, *) else { return }
        let rig = NaturalRig()
        let folder = URL(filePath: "/tmp/voice-model")
        #expect(made("supertonic3:F1", folder, rig) is VoiceFallbackSpeaker)
        #expect(made("supertonic3:F1", nil, rig) is VoiceAppleSpeaker)
        #expect(made("supertonic3:F1", folder, rig, helper: false) is VoiceAppleSpeaker)
        #expect(made("supertonic3:F9", folder, rig) is VoiceAppleSpeaker)
        #expect(made(nil, folder, rig) is VoiceAppleSpeaker)
        #expect(made("com.apple.voice.compact.en-US.Samantha", folder, rig) is VoiceAppleSpeaker)
        #expect(rig.launcher.specs.isEmpty)
    }

    @Test(
        "The real voice speaks, stops in a sentence, speaks again and ends",
        .enabled(if: RealVoice.isThere, "only with RAFU_VOICE_MODEL_DIR"))
    func realVoice() async throws {
        let rig = NaturalRig()
        let speaker = VoiceNaturalSpeaker(
            modelFolder: try #require(RealVoice.folder), voiceID: "F1",
            helperURL: RealVoice.helper)
        await speaker.start()
        #expect(await speaker.waitUntilReady())
        #expect(
            await speaker.speak(VoiceSentence("Codex runs the tests now."), piece: rig.piece) == nil
        )
        let sound = rig.sounds.reduce(Data(), +)
        #expect(Double(sound.count / 2) / VoiceAudioFormat.sampleRate > 0.8)
        #expect(VoiceAudioLevel.rms(pcm16: sound) > VoiceAudioFormat.audibleOutputRMS)
        let stopped = Task { await speaker.speak(VoiceSentence(Self.long), piece: rig.piece) }
        try await Task.sleep(for: .milliseconds(20))
        stopped.cancel()
        _ = await stopped.value
        let count = rig.sounds.count
        #expect(
            await speaker.speak(VoiceSentence("The new answer is here."), piece: rig.piece) == nil)
        #expect(rig.sounds.count == count + 1)
        await speaker.close()
    }
}
