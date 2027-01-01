import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// Apple speech, as the test plays it. It keeps the sound that it got.
private final class RecordingHearing: VoiceUtteranceHearing {
    let sound = Mutex([Data]())
    let isMissing: Bool
    /// Nil: it hangs until it is cancelled.
    let answer = Mutex<String?>("apple")

    init(isMissing: Bool = false) { self.isMissing = isMissing }

    func prepare() async throws { if isMissing { throw VoiceError.speechNotInstalled } }

    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let index = sound.withLock { sound in
            sound.append(Data())
            return sound.count - 1
        }
        for await frame in frames { sound.withLock { $0[index].append(frame) } }
        try Task.checkCancellation()
        if isMissing { throw VoiceError.speechNotInstalled }
        guard let text = answer.withLock({ $0 }) else {
            try await Task.sleep(for: TestPolling.deadline)
            return ""
        }
        await partial(text)
        return text
    }

    var sounds: [Data] { sound.withLock { $0 } }
}

/// Nemotron with a helper that the test plays. No process and no real sound.
private final class EarsRig: Sendable {
    let launcher = FakeWorkerLauncher()
    let apple: RecordingHearing
    let health = Mutex([VoiceWorkerSession.Health?]())
    let steps = Mutex([Bool]())
    let texts = Mutex([String]())

    init(isAppleMissing: Bool = false) { apple = RecordingHearing(isMissing: isAppleMissing) }

    func session() -> VoiceWorkerSession {
        VoiceWorkerSession(
            request: VoiceWorkerRequest(hear: VoiceWorkerHearRequest(modelFolder: "/tmp/ears")),
            helperURL: URL(filePath: "/tmp/fake-helper"), launcher: launcher, environment: [:],
            onHealth: { [self] _, value in health.withLock { $0.append(value) } })
    }

    func hearing(
        finalLimit: Duration = TestPolling.deadline, lookLimit: Duration = TestPolling.deadline
    ) -> VoiceFallbackHearing {
        VoiceFallbackHearing(
            apple: apple, session: session(), finalLimit: finalLimit, lookLimit: lookLimit)
    }

    func helper(_ index: Int = 0) async -> FakeWorkerConnection {
        await launcher.waitForLaunches(index + 1)
        let helper = await launcher.connection(index)
        await helper.waitForRequest()
        return helper
    }

    func ready(_ hearing: VoiceFallbackHearing) async throws -> FakeWorkerConnection {
        try await hearing.prepare()
        let helper = await helper()
        helper.send([.ears])
        try await until("ready") { self.health.withLock { $0.last } == .ready }
        return helper
    }

    /// One utterance in a task, and where its frames go in.
    func hear(_ hearing: VoiceFallbackHearing) -> (
        text: Task<VoiceHeard, any Error>, input: AsyncStream<Data>.Continuation
    ) {
        let (frames, input) = AsyncStream.makeStream(of: Data.self)
        let task = Task {
            try await hearing.hear(
                frames, isStepped: { value in self.steps.withLock { $0.append(value) } },
                partial: { text in self.texts.withLock { $0.append(text) } })
        }
        return (task, input)
    }

    /// 20 ms of sound; each frame is another one.
    static func frame(_ index: Int) -> Data {
        Data(
            (0..<480).flatMap { _ in withUnsafeBytes(of: Int16(index + 1).littleEndian, Array.init)
            })
    }

    /// 20 ms that count as loud.
    static let loud = Data((0..<480).flatMap { _ in [UInt8(0x00), 0x20] })

    static func sound(_ frames: Range<Int>) -> Data { frames.reduce(Data()) { $0 + frame($1) } }
}

extension VoiceWorkerMessage {
    fileprivate static let ears = VoiceWorkerMessage.ready(
        part: .ears, loadMilliseconds: 1, warmUpMilliseconds: 1)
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

    fileprivate var opened: [UInt32] {
        messages.compactMap { if case .openUtterance(let id) = $0 { id } else { nil } }
    }

    fileprivate func has(_ message: VoiceWorkerMessage) -> Bool { messages.contains(message) }

    /// 16 kHz PCM16 of one utterance.
    fileprivate func sound(_ id: UInt32) -> Data {
        messages.reduce(Data()) {
            if case .utteranceSound(id, let samples) = $1 { $0 + samples } else { $0 }
        }
    }
}

@Suite("Nemotron English in a voice session, and its fallback")
struct VoiceNemotronHearingTests {
    @Test("Each frame reaches the helper in order, and its text comes back")
    func hears() async throws {
        let rig = EarsRig()
        let hearing = rig.hearing()
        let helper = try await rig.ready(hearing)
        let (text, input) = rig.hear(hearing)
        for index in 0..<100 { input.yield(EarsRig.frame(index * 100)) }
        try await until("sound") { helper.opened.count == 1 && helper.sound(1).count > 60_000 }
        helper.send([.partialText(id: 1, text: "open the")])
        try await until("partial") { rig.texts.withLock { $0 } == ["open the"] }
        #expect(!helper.has(.finishUtterance(id: 1)))
        input.finish()
        try await until("finish") { helper.has(.finishUtterance(id: 1)) }
        // 2 s at 16 kHz; the converter can lose a few samples.
        let sound = helper.sound(1)
        #expect(abs(sound.count - 64_000) < 200)
        // The frames get louder, so the order shows.
        let levels = stride(from: 320, to: sound.count - 640, by: 640).map {
            Int(Int16(truncatingIfNeeded: Int(sound[$0]) | Int(sound[$0 + 1]) << 8))
        }
        #expect(levels == levels.sorted() && levels.last! > 9_000)
        helper.send([.finalText(id: 1, text: "open the board")])
        #expect(try await text.value.text == "open the board")
        #expect(rig.steps.withLock { $0 } == [true] && rig.apple.sounds.isEmpty)
        #expect(!helper.has(.dropUtterance(id: 1)))
        await hearing.close()
        #expect(helper.isInputClosed)
        #expect(rig.health.withLock { $0 } == [.preparing, .ready, nil])
    }

    @Test("Two open utterances each get their own text")
    func two() async throws {
        let rig = EarsRig()
        let hearing = rig.hearing()
        let helper = try await rig.ready(hearing)
        let first = rig.hear(hearing)
        try await until("first") { helper.opened == [1] }
        let second = rig.hear(hearing)
        try await until("second") { helper.opened == [1, 2] }
        for utterance in [first, second] {
            utterance.input.yield(EarsRig.frame(1))
            utterance.input.finish()
        }
        try await until("ends") {
            helper.has(.finishUtterance(id: 1)) && helper.has(.finishUtterance(id: 2))
        }
        helper.send([.finalText(id: 2, text: "two"), .finalText(id: 1, text: "one")])
        #expect(try await first.text.value.text == "one")
        #expect(try await second.text.value.text == "two")
    }

    @Test("A cancelled utterance tells the helper, and nobody hears it again")
    func cancel() async throws {
        let rig = EarsRig()
        let hearing = rig.hearing()
        let helper = try await rig.ready(hearing)
        let (text, input) = rig.hear(hearing)
        input.yield(EarsRig.frame(1))
        try await until("open") { helper.opened.count == 1 }
        text.cancel()
        await #expect(throws: CancellationError.self) { try await text.value }
        #expect(helper.has(.dropUtterance(id: 1)) && !helper.has(.finishUtterance(id: 1)))
        // Late answers find nobody.
        helper.send([.partialText(id: 1, text: "late"), .finalText(id: 1, text: "late")])
        #expect(rig.apple.sounds.isEmpty && rig.texts.withLock { $0.isEmpty })
    }

    @Test("Apple hears until Nemotron is ready, and the change comes only between utterances")
    func startsWithApple() async throws {
        let rig = EarsRig()
        let hearing = rig.hearing()
        // It returns with no helper that is ready.
        try await hearing.prepare()
        let helper = await rig.helper()
        let (text, input) = rig.hear(hearing)
        input.yield(EarsRig.frame(0))
        try await until("apple") { rig.apple.sounds.first?.isEmpty == false }
        helper.send([.ears])
        try await until("ready") { rig.health.withLock { $0.last } == .ready }
        input.yield(EarsRig.frame(1))
        input.finish()
        #expect(try await text.value.text == "apple")
        #expect(rig.apple.sounds == [EarsRig.sound(0..<2)] && helper.opened.isEmpty)
        #expect(rig.steps.withLock { $0 } == [false])
        let next = rig.hear(hearing)
        try await until("nemotron") { helper.opened.count == 1 }
        next.text.cancel()
        _ = await next.text.result
    }

    @Test("The helper ends in an utterance: Apple gets all of its sound, from the first frame on")
    func helperEnds() async throws {
        let rig = EarsRig()
        let hearing = rig.hearing()
        let helper = try await rig.ready(hearing)
        let (text, input) = rig.hear(hearing)
        for index in 0..<100 { input.yield(EarsRig.frame(index)) }
        try await until("2 s of sound") { helper.sound(1).count > 60_000 }
        helper.send([.partialText(id: 1, text: "open")])
        helper.end(.signalled(9))
        try await until("apple") { rig.apple.sounds.first?.count == 96_000 }
        for index in 100..<120 { input.yield(EarsRig.frame(index)) }
        input.finish()
        #expect(try await text.value.text == "apple")
        #expect(rig.apple.sounds == [EarsRig.sound(0..<120)])
        #expect(rig.steps.withLock { $0 } == [true, false])
        // The next utterance: the second helper, when it is ready.
        let second = await rig.helper(1)
        second.send([.ears])
        try await until("ready again") {
            rig.health.withLock { $0.filter { $0 == .ready }.count } == 2
        }
        let next = rig.hear(hearing)
        try await until("nemotron") { second.opened.count == 1 }
        second.end(.exited(70))
        next.input.finish()
        #expect(try await next.text.value.text == "apple")
        try await until("stopped") { rig.health.withLock { $0.last } == .stopped }
        #expect(rig.launcher.specs.count == 2)
    }

    @Test("A helper that has no free recognizer, or that hangs, gives the utterance to Apple")
    func helperFails() async throws {
        for hangs in [false, true] {
            let rig = EarsRig()
            let hearing = rig.hearing(finalLimit: hangs ? .zero : TestPolling.deadline)
            let helper = try await rig.ready(hearing)
            let (text, input) = rig.hear(hearing)
            input.yield(EarsRig.frame(0))
            input.yield(EarsRig.frame(1))
            try await until("open") { helper.opened.count == 1 }
            if !hangs { helper.send([.utteranceFailed(id: 1, reason: .noFreeRecognizer)]) }
            input.finish()
            #expect(try await text.value.text == "apple")
            #expect(rig.apple.sounds == [EarsRig.sound(0..<2)])
            #expect(rig.launcher.specs.count == 1 && !helper.wasTerminated)
        }
    }

    @Test("Nemotron finds no word: Apple hears the sound too, so a short answer is not lost")
    func findsNoWord() async throws {
        for isAppleMissing in [false, true] {
            let rig = EarsRig(isAppleMissing: isAppleMissing)
            let hearing = rig.hearing()
            let start = Task { try await hearing.prepare() }
            let helper = await rig.helper()
            helper.send([.ears])
            try await start.value
            try await until("ready") { rig.health.withLock { $0.last } == .ready }
            let (text, input) = rig.hear(hearing)
            input.yield(EarsRig.frame(0))
            input.finish()
            try await until("finish") { helper.has(.finishUtterance(id: 1)) }
            helper.send([.finalText(id: 1, text: "")])
            #expect(try await text.value.text == (isAppleMissing ? "" : "apple"))
            #expect(rig.apple.sounds == (isAppleMissing ? [] : [EarsRig.sound(0..<1)]))
        }
    }

    /// One utterance of `frames`, in which Nemotron hears `text`.
    private func short(
        _ rig: EarsRig, _ hearing: VoiceFallbackHearing, _ helper: FakeWorkerConnection,
        frames: [Data], text: String
    ) async throws -> VoiceHeard {
        let id = UInt32(helper.opened.count + 1)
        let (heard, input) = rig.hear(hearing)
        for frame in frames { input.yield(frame) }
        input.finish()
        try await until("finish") { helper.has(.finishUtterance(id: id)) }
        helper.send([.finalText(id: id, text: text)])
        return try await heard.value
    }

    @Test("A short utterance: Apple hears it too, and a long one only when it is a yes")
    func secondLook() async throws {
        let rig = EarsRig()
        rig.apple.answer.withLock { $0 = "Send it." }
        let hearing = rig.hearing()
        let helper = try await rig.ready(hearing)
        // Silence before and after the sound does not count.
        let quiet = Array(repeating: EarsRig.frame(0), count: 20)
        func sound(_ milliseconds: Int) -> [Data] {
            var loud = Array(repeating: EarsRig.loud, count: milliseconds / 20)
            loud[loud.count / 2] = EarsRig.frame(1)
            return quiet + loud + quiet
        }
        var heard = try await short(rig, hearing, helper, frames: sound(700), text: "Send")
        #expect(heard.text == "Send it." && heard.other == "Send")
        #expect(heard.secondLook == .longer && heard.recognizer == .both)
        // All of the sound, and its words are no partial text of the utterance.
        #expect(rig.apple.sounds == [sound(700).reduce(Data(), +)])
        #expect(rig.texts.withLock { $0.isEmpty } && rig.steps.withLock { $0 } == [true])

        heard = try await short(rig, hearing, helper, frames: sound(900), text: "Send")
        #expect(heard == VoiceHeard("Send", recognizer: .nemotron))
        #expect(rig.apple.sounds.count == 1)

        heard = try await short(rig, hearing, helper, frames: sound(900), text: "Yes, go ahead")
        #expect(heard.secondLook == .differs && rig.apple.sounds.count == 2)
    }

    @Test("With no Apple speech, or when it hangs, the text of Nemotron counts")
    func noSecondLook() async throws {
        for isAppleMissing in [false, true] {
            let rig = EarsRig(isAppleMissing: isAppleMissing)
            rig.apple.answer.withLock { $0 = nil }
            let hearing = rig.hearing(lookLimit: isAppleMissing ? TestPolling.deadline : .zero)
            let start = Task { try await hearing.prepare() }
            let helper = await rig.helper()
            helper.send([.ears])
            try await start.value
            try await until("ready") { rig.health.withLock { $0.last } == .ready }
            let heard = try await short(
                rig, hearing, helper, frames: Array(repeating: EarsRig.loud, count: 20),
                text: "Stop")
            #expect(heard == VoiceHeard("Stop", recognizer: .nemotron))
        }
    }

    @Test("Without Apple speech: no session before Nemotron is ready, and none when it cannot load")
    func onlyNemotron() async throws {
        let rig = EarsRig(isAppleMissing: true)
        let hearing = rig.hearing()
        let start = Task { try await hearing.prepare() }
        let helper = await rig.helper()
        helper.send([.ears])
        try await start.value
        // The second helper hears the utterance in which the first one ended.
        let (text, input) = rig.hear(hearing)
        for index in 0..<10 { input.yield(EarsRig.frame(index)) }
        try await until("sound") { helper.sound(1).count > 5_000 }
        helper.end(.exited(70))
        input.finish()
        let second = await rig.helper(1)
        second.send([.ears])
        try await until("again") { second.has(.finishUtterance(id: 2)) }
        #expect(abs(second.sound(2).count - 6_400) < 200)
        second.send([.finalText(id: 2, text: "all of it")])
        #expect(try await text.value.text == "all of it")

        let broken = EarsRig(isAppleMissing: true)
        let deaf = broken.hearing()
        let failed = Task { try await deaf.prepare() }
        await broken.helper().send([.partUnavailable(part: .ears, reason: .loadFailed)])
        await #expect(throws: VoiceError.speechNotInstalled) { try await failed.value }
        #expect(broken.health.withLock { $0 } == [.preparing, .stopped])
    }

    @Test("Rafu keeps at least the last five minutes of a long utterance, and not all of it")
    func keptFrames() async {
        let kept = VoiceKeptFrames()
        let second = Data(count: 48_000)
        for _ in 0..<800 { kept.add(second) }
        let (frames, input) = AsyncStream.makeStream(of: Data.self)
        input.finish()
        await kept.keep(frames)
        var count = 0
        for await piece in kept.stream() { count += piece.count }
        #expect(count >= VoiceKeptFrames.maximumBytes)
        #expect(count <= VoiceKeptFrames.maximumBytes + 61 * 48_000)
    }

    // MARK: One helper

    @available(macOS 26, *)
    private func parts(
        _ rig: EarsRig, voice: Bool = true, _ choice: VoiceHearingChoice = .nemotron,
        installed: Bool = true, helper: Bool = true
    ) -> (hearing: any VoiceUtteranceHearing, speaker: any VoiceTextSpeaking) {
        VoiceTextEngineServices.parts(
            voiceID: voice ? "supertonic3:F1" : nil, voiceFolder: URL(filePath: "/tmp/voice"),
            hearing: choice, hearingFolder: installed ? URL(filePath: "/tmp/ears") : nil,
            helperURL: helper ? URL(filePath: "/tmp/fake-helper") : nil, launcher: rig.launcher,
            onHealth: { part, value in
                if part == .ears { rig.health.withLock { $0.append(value) } }
            })
    }

    @Test("Nemotron needs the choice, the files and the helper; the voice does not matter")
    func selection() {
        guard #available(macOS 26, *) else { return }
        let rig = EarsRig()
        #expect(parts(rig).hearing is VoiceFallbackHearing)
        #expect(parts(rig).speaker is VoiceFallbackSpeaker)
        #expect(parts(rig, voice: false).hearing is VoiceFallbackHearing)
        #expect(parts(rig, voice: false).speaker is VoiceAppleSpeaker)
        #expect(parts(rig, .automatic).hearing is VoiceFallbackHearing)
        #expect(parts(rig, .apple).hearing is VoiceAppleHearing)
        #expect(parts(rig, .apple).speaker is VoiceFallbackSpeaker)
        #expect(parts(rig, installed: false).hearing is VoiceAppleHearing)
        #expect(parts(rig, helper: false).hearing is VoiceAppleHearing)
        #expect(rig.launcher.specs.isEmpty)
    }

    @Test(
        "The voice and the ears share one helper, and the end closes it", arguments: [true, false])
    func oneHelper(voice: Bool) async throws {
        guard #available(macOS 26, *) else { return }
        let rig = EarsRig()
        let (hearing, speaker) = parts(rig, voice: voice)
        // The answer of Apple speech does not matter: it depends on this Mac.
        let prepare = Task { try? await hearing.prepare() }
        let helper = await rig.helper()
        let line = try #require(helper.writes.first).dropLast()
        let request = try JSONDecoder().decode(VoiceWorkerRequest.self, from: line)
        #expect(request.hear?.modelFolder.hasPrefix("/tmp/ears") == true)
        #expect((request.speak != nil) == voice)
        helper.send([.ears])
        await prepare.value
        if voice {
            await speaker.prepare()
            // The voice cannot load; the ears go on.
            helper.send([.partUnavailable(part: .voice, reason: .loadFailed)])
        }
        #expect(rig.launcher.specs.count == 1)
        #expect(rig.health.withLock { $0 } == [.preparing, .ready])
        await speaker.close()
        await hearing.close()
        #expect(helper.isInputClosed)
        try await hearing.prepareAgain()
        #expect(rig.launcher.specs.count == 1)
    }

    @Test(
        "The end of the engine closes a helper that only hears",
        .enabled(if: VoicePreferences.isLocalEngineSupported, "The local engine needs macOS 26"))
    func engineEnds() async throws {
        let rig = EarsRig()
        let engine = VoiceTextEngine(
            context: VoiceEngineContext(
                kind: .local, apiKey: "test-key",
                preferences: VoicePreferences(suiteName: TestDefaultsSuite.name("dev.rafu.ears")),
                supportsBargeIn: { false }, agentNames: { [] }),
            services: VoiceTextEngineServices(
                hearing: rig.hearing(), speaker: ScriptedSpeaker(), responses: ScriptedResponses(),
                clock: VoiceStepClock().clock))
        try await engine.start()
        let helper = await rig.helper()
        #expect(!helper.isInputClosed)
        await engine.close(timeout: nil)
        try await until("the helper is closed") { helper.isInputClosed }
    }

    // MARK: Settings

    private typealias Words = VoiceSettingsPresentation

    @Test("The text names who listens now, in each state")
    func words() {
        func text(
            _ choice: VoiceHearingChoice, _ state: MeetingModelInstallState?,
            _ health: VoiceWorkerSession.Health? = nil, isAppleMissing: Bool = false
        ) -> String {
            Words.hearing(choice, state: state, health: health, isAppleMissing: isAppleMissing)
        }
        let missing = MeetingModelInstallState.notInstalled(bytes: 1)
        let installed = MeetingModelInstallState.installed(revision: "r")
        #expect(text(.automatic, installed) == "Nemotron English listens, on this Mac.")
        #expect(text(.automatic, missing).hasPrefix("Apple speech listens until"))
        #expect(text(.apple, installed) == "Apple speech listens, on this Mac.")
        #expect(text(.nemotron, missing).hasPrefix("Apple speech listens until"))
        #expect(text(.nemotron, missing).contains("626.2 MB"))
        #expect(text(.nemotron, installed) == "Nemotron English listens, on this Mac.")
        #expect(text(.nemotron, installed, .preparing).contains("Until then, Apple speech"))
        #expect(
            text(.nemotron, installed, isAppleMissing: true).contains("no second recognition"))
        #expect(text(.nemotron, installed, .stopped).contains("again in the next voice session"))
        #expect(text(.nemotron, .downloading(fraction: 0.43)).hasPrefix("Downloading. 43%"))
        #expect(Words.offersHearingDownload(.automatic, state: missing))
        #expect(Words.offersHearingDownload(.nemotron, state: missing))
        #expect(Words.offersHearingDownload(.nemotron, state: .failed(.downloadFailed)))
        for (choice, state) in [
            (VoiceHearingChoice.automatic, installed), (.apple, missing), (.nemotron, installed),
            (.nemotron, .verifying),
        ] { #expect(!Words.offersHearingDownload(choice, state: state)) }
        #expect(Words.hearingWarning(.nemotron, state: installed, health: .stopped) != nil)
        #expect(Words.hearingWarning(.nemotron, state: installed, health: .ready) == nil)
        #expect(Words.hearingWarning(.apple, state: installed, health: .stopped) == nil)
    }

    @Test("Only the button downloads, through the installer of Meetings")
    @MainActor
    func download() async {
        let installer = FakeSettingsInstaller()
        let files = VoiceNemotronFiles { installer }
        #expect(files.state == nil)
        await files.follow()
        #expect(files.state?.isInstalled == false && installer.installCount == 0)
        await files.startDownload()?.value
        #expect(installer.installedModels == [.nemotronEnglish1120])
        #expect(
            VoiceNemotronFiles.installedFolder(modelsRoot: URL(filePath: "/tmp/no-models")) == nil)
    }

    @Test("Meetings does not remove Nemotron while a voice session listens with it")
    @MainActor
    func removal() {
        let files = VoiceNemotronFiles { nil }
        for (health, isInUse) in [
            (VoiceWorkerSession.Health.preparing, true), (.ready, true), (.stopped, false),
        ] {
            files.health = health
            #expect(files.isInUse == isInUse)
        }
        let block = MeetingsSettingsPresentation.removeBlock
        #expect(block(.nemotronEnglish1120, true, true) == "End the voice session first.")
        #expect(block(.nemotronEnglish1120, true, false) == nil)
        #expect(block(.whisperLargeV3, true, true) == nil)
        #expect(block(.whisperLargeV3, false, false)?.contains("recording") == true)
    }
}

extension VoiceUtteranceHearing {
    /// After the end nothing starts.
    fileprivate func prepareAgain() async throws { _ = try? await prepare() }
}
