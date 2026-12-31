import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// A `VoiceTextSpeaking` double that records every call, for
/// `VoiceFallbackSpeaker` tests.
private actor RecordingSpeaker: VoiceTextSpeaking {
    private(set) var prepareCount = 0
    private(set) var spokenTexts: [String] = []

    func prepare() async { prepareCount += 1 }

    func speak(_ text: String, piece: @escaping @Sendable (Data) async -> Void) async {
        spokenTexts.append(text)
        await piece(Data([1, 2, 3, 4]))
    }
}

/// Retries a check a bounded number of times with `Task.yield()` between
/// tries: the natural way to wait for an actor's state to catch up with an
/// async write in a test, with no fixed sleep and no risk of hanging.
private func waitUntil(
    _ condition: @escaping @Sendable () async -> Bool, tries: Int = 2_000
) async -> Bool {
    for _ in 0..<tries {
        if await condition() { return true }
        await Task.yield()
    }
    return false
}

@Suite("The Supertonic 3 speaker and its fallback")
struct VoiceNaturalSpeakerTests {
    private func decodeRequest(_ connection: FakeWorkerConnection) -> VoiceWorkerRequest? {
        guard let first = connection.writes.first else { return nil }
        return try? JSONDecoder().decode(VoiceWorkerRequest.self, from: first.dropLast())
    }

    @Test("With no helper in the bundle, prepare does nothing and never becomes ready")
    func noHelper() async {
        let speaker = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "F1", helperURL: nil,
            launcher: FakeWorkerLauncher())
        await speaker.prepare()
        #expect(await speaker.isReady == false)
    }

    @Test("prepare sends the request line, and waits for ready before returning")
    func prepareSendsRequestAndWaitsForReady() async {
        let launcher = FakeWorkerLauncher()
        let speaker = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "M2",
            helperURL: URL(fileURLWithPath: "/tmp/fake-helper"), launcher: launcher,
            environment: [:])
        let prepareTask = Task { await speaker.prepare() }
        await launcher.waitForLaunches(1)
        let connection = await launcher.connection(0)
        await connection.waitForRequest()
        let request = decodeRequest(connection)
        #expect(request?.speak?.modelFolder == "/tmp/voice-model")
        #expect(request?.speak?.voice == "M2")
        #expect(await speaker.isReady == false)

        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(
                .ready(part: .voice, loadMilliseconds: 10, warmUpMilliseconds: 5)))
        await prepareTask.value
        #expect(await speaker.isReady)
    }

    @Test("A short text is one speak frame; its sound converts to 24 kHz PCM16")
    func oneShortPiece() async {
        let launcher = FakeWorkerLauncher()
        let speaker = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "F1",
            helperURL: URL(fileURLWithPath: "/tmp/fake-helper"), launcher: launcher,
            environment: [:])
        let prepareTask = Task { await speaker.prepare() }
        await launcher.waitForLaunches(1)
        let connection = await launcher.connection(0)
        await connection.waitForRequest()
        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(
                .ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)))
        await prepareTask.value

        let pieces = Mutex([Data]())
        let speakTask = Task {
            await speaker.speak("Hi there, friend.") { data in
                pieces.withLock { $0.append(data) }
            }
        }
        let sawSpeak = await waitUntil { connection.writes.count >= 2 }
        #expect(sawSpeak)
        var parser = VoiceWorkerFrameReader()
        let sent = try! parser.append(connection.writes[1])
        guard case .speak(let id, let text) = sent.first else {
            Issue.record("expected a speak frame")
            return
        }
        #expect(text == "Hi there, friend.")

        // 441 Float32 samples: 10 ms of 44.1 kHz silence.
        let samples = Data(count: 441 * 4)
        connection.emitRaw(try! VoiceWorkerFrameReader.encode(.sound(id: id, samples: samples)))
        connection.emitRaw(try! VoiceWorkerFrameReader.encode(.pieceEnd(id: id, result: .made)))
        await speakTask.value
        #expect(!pieces.withLock { $0 }.isEmpty)
    }

    @Test("A text cut into two pieces sends them one at a time, in order")
    func twoPiecesInOrder() async {
        let launcher = FakeWorkerLauncher()
        let speaker = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "F1",
            helperURL: URL(fileURLWithPath: "/tmp/fake-helper"), launcher: launcher,
            environment: [:])
        let prepareTask = Task { await speaker.prepare() }
        await launcher.waitForLaunches(1)
        let connection = await launcher.connection(0)
        await connection.waitForRequest()
        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(
                .ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)))
        await prepareTask.value

        // Over 70 characters with no comma or sentence end near the
        // middle: VoiceSpeechChunker cuts it at a space into two pieces.
        let text =
            "one two three four five six seven eight nine ten eleven twelve thirteen fourteen"
        let expectedPieces = VoiceSpokenText.piecesToSpeak(text, for: .natural)
        #expect(expectedPieces.count == 2)

        let speakTask = Task { await speaker.speak(text) { _ in } }

        let sawFirst = await waitUntil { connection.writes.count >= 2 }
        #expect(sawFirst)
        // The second piece must not be sent until the first's pieceEnd.
        try? await Task.sleep(for: .milliseconds(20))
        #expect(connection.writes.count == 2)

        var parser = VoiceWorkerFrameReader()
        let first = try! parser.append(connection.writes[1])
        guard case .speak(let firstID, let firstText) = first.first else {
            Issue.record("expected a speak frame")
            return
        }
        #expect(firstText == expectedPieces[0])
        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(.pieceEnd(id: firstID, result: .made)))

        let sawSecond = await waitUntil { connection.writes.count >= 3 }
        #expect(sawSecond)
        let second = try! parser.append(connection.writes[2])
        guard case .speak(let secondID, let secondText) = second.first else {
            Issue.record("expected a second speak frame")
            return
        }
        #expect(secondText == expectedPieces[1])
        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(.pieceEnd(id: secondID, result: .made)))
        await speakTask.value
    }

    @Test("The connection ending with no ready still lets prepare return")
    func connectionEndsWithNoReady() async {
        let launcher = FakeWorkerLauncher()
        let speaker = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "F1",
            helperURL: URL(fileURLWithPath: "/tmp/fake-helper"), launcher: launcher,
            environment: [:])
        let prepareTask = Task { await speaker.prepare() }
        await launcher.waitForLaunches(1)
        let connection = await launcher.connection(0)
        await connection.waitForRequest()
        connection.end(.exited(70))
        await prepareTask.value
        #expect(await speaker.isReady == false)
    }

    @Test("The fallback speaks with Apple until the natural voice is ready, then switches")
    func fallbackSwitchesOnceReady() async {
        let apple = RecordingSpeaker()
        let launcher = FakeWorkerLauncher()
        let natural = VoiceNaturalSpeaker(
            modelFolder: "/tmp/voice-model", voiceID: "F1",
            helperURL: URL(fileURLWithPath: "/tmp/fake-helper"), launcher: launcher,
            environment: [:])
        let fallback = VoiceFallbackSpeaker(apple: apple, natural: natural)

        let prepareTask = Task { await fallback.prepare() }
        await launcher.waitForLaunches(1)
        let connection = await launcher.connection(0)
        await connection.waitForRequest()
        // Not ready yet: speak must reach Apple, not hang on the helper.
        await fallback.speak("Before ready.") { _ in }
        #expect(await apple.spokenTexts == ["Before ready."])

        connection.emitRaw(
            try! VoiceWorkerFrameReader.encode(
                .ready(part: .voice, loadMilliseconds: 1, warmUpMilliseconds: 1)))
        await prepareTask.value

        let speakTask = Task { await fallback.speak("After ready.") { _ in } }
        let sawSpeak = await waitUntil { connection.writes.count >= 2 }
        #expect(sawSpeak)
        var parser = VoiceWorkerFrameReader()
        let sent = try! parser.append(connection.writes[1])
        guard case .speak(let id, _) = sent.first else {
            Issue.record("expected a speak frame")
            return
        }
        connection.emitRaw(try! VoiceWorkerFrameReader.encode(.pieceEnd(id: id, result: .made)))
        await speakTask.value
        // Apple heard nothing more: the whole second call went to natural.
        #expect(await apple.spokenTexts == ["Before ready."])
    }
}
