import AVFoundation
import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// The real helper with the real model of Nemotron English, only when a
/// developer names the folders. It downloads nothing, and no sound goes in or
/// out: made speech from files, in memory.
///
/// - `RAFU_VOICE_EARS_DIR`: the installed model folder, `nemotron-en-1120ms/<revision>`.
/// - `RAFU_VOICE_SPEECH_DIR`: `prompts.txt` with a sentence in each line, and
///   `<line>.wav` from 0. `yes.wav`, `no.wav`, `stop.wav`, `cancel.wav` for the
///   short words.
/// - `RAFU_VOICE_MODEL_DIR`: the folder of the natural voice, for one test.
///
/// The prints are only numbers.
private enum RealEars {
    static let environment = ProcessInfo.processInfo.environment
    static let folder = environment["RAFU_VOICE_EARS_DIR"]
    static let voiceFolder = environment["RAFU_VOICE_MODEL_DIR"]
    static let speech = environment["RAFU_VOICE_SPEECH_DIR"].map { URL(filePath: $0) }
    static let helper = MeetingWorkerRealHelperTests.helperBinary
    static var isThere: Bool { folder != nil && speech != nil && helper != nil }

    static func request(voice: Bool = false) -> VoiceWorkerRequest {
        VoiceWorkerRequest(
            speak: voice
                ? voiceFolder.map { VoiceWorkerSpeakRequest(modelFolder: $0, voice: "F1") } : nil,
            hear: VoiceWorkerHearRequest(modelFolder: folder ?? ""))
    }

    /// 24 kHz PCM16 frames of 20 ms, as the microphone gives them.
    static func frames(_ name: String) throws -> [Data] {
        let file = try AVAudioFile(
            forReading: #require(speech).appending(path: "\(name).wav"),
            commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try #require(
            AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let voice = try #require(VoicePCMConverter.voiceFormat)
        let converter = try #require(VoicePCMConverter(from: file.processingFormat, to: voice))
        var sound = Data()
        if let part = converter.convert(VoicePCMConverter.data(buffer)) {
            sound += VoicePCMConverter.data(part)
        }
        if let part = converter.finish() { sound += VoicePCMConverter.data(part) }
        let size = VoiceAudioFormat.inputFrameBytes
        return stride(from: 0, to: sound.count, by: size).map {
            Data(sound.dropFirst($0).prefix(size))
        }
    }

    static func prompts() throws -> [String] {
        try String(contentsOf: #require(speech).appending(path: "prompts.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
    }

    static func wrongWords(_ gold: String, _ heard: String) -> (wrong: Int, all: Int) {
        func words(_ text: String) -> [String] {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let (gold, heard) = (words(gold), words(heard))
        var row = Array(0...heard.count)
        for (index, word) in gold.enumerated() {
            var next = [index + 1]
            for (other, candidate) in heard.enumerated() {
                next.append(
                    min(
                        row[other + 1] + 1, next[other] + 1,
                        row[other] + (word == candidate ? 0 : 1)))
            }
            row = next
        }
        return (row[heard.count], gold.count)
    }

    /// Directly to standard error: a hang must not hold a number back.
    static func report(_ parts: Any...) {
        let line = parts.map { "\($0)" }.joined(separator: " ") + "\n"
        FileHandle.standardError.write(Data(line.utf8))
    }

    static func milliseconds(_ duration: Duration) -> Int { Int(duration / .milliseconds(1)) }

    static func summary(_ values: [Int]) -> String {
        let sorted = values.sorted()
        guard let last = sorted.last else { return "none" }
        return "median \(sorted[sorted.count / 2]) ms, max \(last) ms, count \(sorted.count)"
    }
}

/// Keeps the helper of a session, so that a test can end it.
private final class KeptLauncher: MeetingWorkerLaunching {
    let connections = Mutex([any MeetingWorkerConnection]())
    func launch(_ spec: MeetingWorkerLaunchSpec) throws -> any MeetingWorkerConnection {
        let connection = try MeetingWorkerProcessLauncher().launch(spec)
        connections.withLock { $0.append(connection) }
        return connection
    }
}

@Suite("The real ears of a voice session", .serialized, .timeLimit(.minutes(4)))
struct VoiceRealEarsTests {
    private func hear(
        _ frames: [Data], _ session: VoiceWorkerSession, atRealSpeed: Bool = false
    ) async throws -> (text: String, partials: [Duration], final: Duration) {
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        let clock = ContinuousClock()
        let start = clock.now
        let partials = Mutex([Duration]())
        let task = Task {
            try await VoiceNemotronHearing(session: session, finalLimit: .seconds(10)).hear(stream)
            {
                _ in partials.withLock { $0.append(clock.now - start) }
            }
        }
        for (index, frame) in frames.enumerated() {
            input.yield(frame)
            if atRealSpeed { try await clock.sleep(until: start + .milliseconds(20 * (index + 1))) }
        }
        input.finish()
        let end = clock.now
        let text = try #require(try await task.value)
        return (text, partials.withLock { $0 }, clock.now - end)
    }

    @Test("Thirty sentences and four short words", .enabled(if: RealEars.isThere))
    func words() async throws {
        let session = VoiceWorkerSession(request: RealEars.request(), helperURL: RealEars.helper)
        let clock = ContinuousClock()
        let start = clock.now
        await session.start()
        #expect(await session.waitUntilReady(.ears))
        RealEars.report(
            "EARS process start to ready:", RealEars.milliseconds(clock.now - start), "ms")
        var (wrong, all) = (0, 0)
        for (index, prompt) in try RealEars.prompts().enumerated() {
            let heard = try await hear(RealEars.frames("\(index)"), session)
            let score = RealEars.wrongWords(prompt, heard.text)
            wrong += score.wrong
            all += score.all
        }
        RealEars.report("EARS wrong words:", wrong, "of", all)
        #expect(Double(wrong) / Double(all) < 0.2)
        guard #available(macOS 26, *) else { return await session.close() }
        // Nemotron alone misses "No"; Apple speech is the second recognition.
        let hearing = VoiceFallbackHearing(apple: VoiceAppleHearing(), session: session)
        try await hearing.prepare()
        for word in ["yes", "no", "stop", "cancel"] {
            let frames = try RealEars.frames(word)
            let alone = try await hear(frames, session)
            let (stream, input) = AsyncStream.makeStream(of: Data.self)
            for frame in frames { input.yield(frame) }
            input.finish()
            let start = clock.now
            let text = try await hearing.hear(stream, partial: { _ in })
            RealEars.report(
                "EARS short word \(word) of", frames.count * 20, "ms, Nemotron alone:",
                RealEars.wrongWords(word, alone.text).wrong == 0, "after",
                RealEars.milliseconds(clock.now - start), "ms")
            #expect(RealEars.wrongWords(word, text).wrong == 0, "\(word)")
        }
        await session.close()
    }

    @Test("The first text and its steps, at real speed", .enabled(if: RealEars.isThere))
    func steps() async throws {
        let session = VoiceWorkerSession(request: RealEars.request(), helperURL: RealEars.helper)
        await session.start()
        #expect(await session.waitUntilReady(.ears))
        var (first, between, last) = ([Int](), [Int](), [Int]())
        for index in 0..<20 {
            let heard = try await hear(
                RealEars.frames("\(index)"), session, atRealSpeed: true)
            let partials = heard.partials.map(RealEars.milliseconds)
            first += partials.prefix(1)
            between += zip(partials, partials.dropFirst()).map { $1 - $0 }
            last.append(RealEars.milliseconds(heard.final))
        }
        RealEars.report("EARS first partial:", RealEars.summary(first))
        RealEars.report("EARS between partials:", RealEars.summary(between))
        RealEars.report("EARS last frame to final:", RealEars.summary(last))
        await session.close()
    }

    @Test(
        "The real helper is killed in a sentence, and Apple speech gives the whole sentence",
        .enabled(if: RealEars.isThere))
    func killed() async throws {
        guard #available(macOS 26, *) else { return }
        let launcher = KeptLauncher()
        let session = VoiceWorkerSession(
            request: RealEars.request(), helperURL: RealEars.helper, launcher: launcher)
        let hearing = VoiceFallbackHearing(apple: VoiceAppleHearing(), session: session)
        try await hearing.prepare()
        #expect(await session.waitUntilReady(.ears))
        let frames = try RealEars.frames("5")
        let (stream, input) = AsyncStream.makeStream(of: Data.self)
        let steps = Mutex([Bool]())
        let task = Task {
            try await hearing.hear(
                stream, isStepped: { value in steps.withLock { $0.append(value) } },
                partial: { _ in })
        }
        for (index, frame) in frames.enumerated() {
            if index == frames.count / 2 {
                launcher.connections.withLock { $0.first }?.terminate()
            }
            input.yield(frame)
            try await Task.sleep(for: .milliseconds(20))
        }
        input.finish()
        let ended = ContinuousClock.now
        let score = RealEars.wrongWords(try RealEars.prompts()[5], try await task.value.text)
        RealEars.report(
            "EARS killed: wrong words", score.wrong, "of", score.all, "after",
            RealEars.milliseconds(ContinuousClock.now - ended), "ms")
        #expect(steps.withLock { $0 } == [true, false])
        #expect(score.wrong <= 1)
        // The second helper hears the next sentence.
        #expect(await session.waitUntilReady(.ears))
        await hearing.close()
    }

    /// The helper with no session: `Memory` comes after the end of its input.
    private func memory(voice: Bool) async throws -> (peak: UInt64, finals: Int, sounds: Int) {
        let connection = try MeetingWorkerProcessLauncher().launch(
            MeetingWorkerLaunchSpec(
                executableURL: #require(RealEars.helper), arguments: VoiceWorkerArguments.make(),
                environment: MeetingWorkerProcess.helperEnvironment(from: RealEars.environment)))
        connection.send(
            try JSONEncoder().encode(RealEars.request(voice: voice)) + [0x0A], droppable: false)
        func send(_ message: VoiceWorkerMessage) throws {
            connection.send(try VoiceWorkerFrameReader.encode(message), droppable: false)
        }
        let sounds = try (0..<60).map { index in
            try Data(contentsOf: #require(RealEars.speech).appending(path: "\(index % 30).wav"))
                .dropFirst(44)
        }
        // Two at a time, so that both recognizers work.
        func sendPair(_ index: Int) throws {
            let pair = [index, index + 1]
            for id in pair { try send(.openUtterance(id: UInt32(id))) }
            for start in stride(from: 0, to: 96_000, by: 640) {
                for id in pair {
                    let part = Data(sounds[id].dropFirst(start).prefix(640))
                    if !part.isEmpty { try send(.utteranceSound(id: UInt32(id), samples: part)) }
                }
            }
            for id in pair { try send(.finishUtterance(id: UInt32(id))) }
        }
        var reader = VoiceWorkerFrameReader()
        var (ready, finals, ends, peak) = (0, 0, 0, UInt64(0))
        for await bytes in connection.output {
            for message in try reader.append(bytes) {
                switch message {
                case .ready:
                    ready += 1
                    guard ready == (voice ? 2 : 1) else { break }
                    try sendPair(0)
                    if voice {
                        try send(.speak(id: 1_000, text: "Codex runs the tests now."))
                    } else {
                        ends = 40
                    }
                case .finalText:
                    finals += 1
                    if finals.isMultiple(of: 2), finals < 60 { try sendPair(finals) }
                case .utteranceFailed, .partUnavailable:
                    Issue.record("the helper cannot hear")
                    connection.terminate()
                case .pieceEnd(let id, let result):
                    #expect(result == .made)
                    ends += 1
                    if ends < 40 {
                        try send(.speak(id: id + 1, text: "Two boards are open on this Mac."))
                    }
                case .memory(let bytes): peak = bytes
                default: break
                }
            }
            if finals == 60, ends == 40 { connection.closeInput() }
        }
        #expect(await connection.termination() == .exited(0))
        return (peak, finals, ends)
    }

    @Test(
        "The memory of sixty utterances, with and without the voice", .enabled(if: RealEars.isThere)
    )
    func footprint() async throws {
        let ears = try await memory(voice: false)
        RealEars.report("EARS peak footprint, ears only:", ears.peak / 1_000_000, "MB")
        #expect(ears.finals == 60 && ears.peak < 300_000_000)
        guard RealEars.voiceFolder != nil else { return }
        let both = try await memory(voice: true)
        RealEars.report("EARS peak footprint, with the voice:", both.peak / 1_000_000, "MB")
        #expect(both.finals == 60 && both.peak < 700_000_000)
    }

    @Test(
        "A voice session and the live text of a meeting work at the same time",
        .enabled(if: RealEars.isThere))
    func meeting() async throws {
        let folder = try #require(RealEars.folder)
        let line = try MeetingWorkerRequest(engine: .nemotronEnglish, modelFolder: folder)
            .encodedLine()
        // 35 s of two tracks at real speed.
        let meeting = try MeetingWorkerProcessLauncher().launch(
            MeetingWorkerLaunchSpec(
                executableURL: #require(RealEars.helper),
                arguments: MeetingWorkerArguments.make(mode: .liveText),
                environment: MeetingWorkerProcess.helperEnvironment(from: RealEars.environment)))
        meeting.send(line, droppable: false)
        let speech = try Data(contentsOf: #require(RealEars.speech).appending(path: "5.wav"))
            .dropFirst(44)
        let second = Data((Data(speech) + Data(count: 32_000)).prefix(32_000))
        let feeder = Task {
            for index in 0..<35 {
                for track in MeetingTrack.allCases {
                    let frame = MeetingWorkerFrame(
                        track: track, startTime: Double(index), samples: second)
                    meeting.send(frame.encoded(), droppable: false)
                }
                try await Task.sleep(for: .seconds(1))
            }
            meeting.closeInput()
        }
        let session = VoiceWorkerSession(
            request: RealEars.request(voice: true), helperURL: RealEars.helper)
        await session.start()
        #expect(await session.waitUntilReady(.ears))
        let hasVoice = RealEars.voiceFolder != nil
        if hasVoice { #expect(await session.waitUntilReady(.voice)) }
        let speaking = Task {
            while hasVoice, !Task.isCancelled {
                _ = await session.make("Two boards are open on this Mac.")
            }
        }
        var last: [Int] = []
        for index in 0..<8 {
            let heard = try await hear(RealEars.frames("\(index)"), session, atRealSpeed: true)
            last.append(RealEars.milliseconds(heard.final))
        }
        speaking.cancel()
        RealEars.report(
            "EARS last frame to final, with a meeting and a voice:", RealEars.summary(last))
        #expect(last.allSatisfy { $0 < 560 })
        await session.close()
        var splitter = MeetingWorkerLineSplitter()
        for await bytes in meeting.output {
            for line in try splitter.append(bytes) {
                if case .stats(_, _, let p95?) = try MeetingWorkerEvent.decode(line: line) {
                    RealEars.report("EARS chunk p95 of the meeting:", p95, "ms")
                    #expect(p95 < 560)
                }
            }
        }
        try await feeder.value
    }
}
