// `--mode voice`: one helper for a voice session. It makes the voice
// (Supertonic 3), hears the user (Nemotron English), or does both, until
// standard input ends. No network call, no file write, and no audio played
// here: the app plays the samples that this sends.
import Darwin
import FluidAudio
import Foundation
import RafuCore
import Synchronization

/// Writes voice-worker binary frames to standard output
/// (`VoiceWorkerFrame.swift`). Parallel to `WorkerOutput`, which carries
/// Meetings' JSON lines instead.
final class VoiceWorkerOutput: Sendable {
    private let lock = Mutex(())

    init() {
        // A write to a closed pipe returns EPIPE instead of a signal.
        signal(SIGPIPE, SIG_IGN)
    }

    func send(_ message: VoiceWorkerMessage) {
        guard let data = try? VoiceWorkerFrameReader.encode(message) else { return }
        lock.withLock { _ in
            data.withUnsafeBytes { raw in
                guard var pointer = raw.baseAddress else { return }
                var remaining = raw.count
                while remaining > 0 {
                    let written = Darwin.write(STDOUT_FILENO, pointer, remaining)
                    if written < 0 {
                        if errno == EINTR { continue }
                        exitWorker(.cancelled)
                    }
                    remaining -= written
                    pointer += written
                }
            }
        }
    }
}

/// `[Float]` (44.1 kHz mono) as little-endian raw bytes, cut into frames of
/// at most `VoiceWorkerProtocol.maximumSpeakFrameSamples`.
private func soundFrames(_ samples: [Float]) -> [Data] {
    guard !samples.isEmpty else { return [] }
    let limit = VoiceWorkerProtocol.maximumSpeakFrameSamples
    var frames: [Data] = []
    var start = 0
    while start < samples.count {
        let end = min(start + limit, samples.count)
        var data = Data(capacity: (end - start) * 4)
        for sample in samples[start..<end] {
            withUnsafeBytes(of: sample.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        frames.append(data)
        start = end
    }
    return frames
}

/// Reads a Supertonic 3 voice style already on disk (never downloaded): the
/// helper's file check (`VoiceModelLayout`) already proved it is there.
private func voiceStyleURL(modelFolder: String, voice: String) -> URL {
    URL(fileURLWithPath: modelFolder, isDirectory: true)
        .appendingPathComponent(VoiceNaturalVoiceCatalog.localFolderName)
        .appendingPathComponent("voice_styles/\(voice).json")
}

/// One Supertonic 3 utterance: pieces sent one at a time, the current piece
/// cancellable between pieces (not mid-piece: `Supertonic3Manager.synthesize`
/// gives no finer cancellation point).
private func speakPieces(
    id: UInt32, text: String, manager: Supertonic3Manager, style: Supertonic3VoiceStyle,
    speak: VoiceWorkerSpeakRequest, output: VoiceWorkerOutput
) async {
    for piece in VoiceSpeechChunker.pieces(text) {
        if Task.isCancelled {
            output.send(.pieceEnd(id: id, result: .cancelled))
            return
        }
        let result: (samples: [Float], duration: Float)
        do {
            result = try await manager.synthesize(
                text: piece, language: speak.language, style: style, totalSteps: speak.steps,
                speed: Float(speak.speed))
        } catch {
            output.send(.pieceEnd(id: id, result: .failed))
            return
        }
        if Task.isCancelled {
            output.send(.pieceEnd(id: id, result: .cancelled))
            return
        }
        for frame in soundFrames(result.samples) {
            output.send(.sound(id: id, samples: frame))
        }
    }
    output.send(.pieceEnd(id: id, result: .made))
}

/// The voice, loaded and warm.
private struct LoadedVoice: Sendable {
    let manager: Supertonic3Manager
    let style: Supertonic3VoiceStyle
    let speak: VoiceWorkerSpeakRequest
}

private func elapsed(since start: ContinuousClock.Instant) -> UInt32 {
    UInt32(milliseconds(ContinuousClock.now - start).rounded())
}

/// Loads Supertonic 3 and makes one short line, which is dropped. Until `ready`,
/// the app keeps using the Apple voice; one reply has one voice.
private func loadVoice(
    _ speak: VoiceWorkerSpeakRequest, output: VoiceWorkerOutput
) async -> LoadedVoice? {
    let loadStart = ContinuousClock.now
    let manager = Supertonic3Manager(
        directory: URL(fileURLWithPath: speak.modelFolder, isDirectory: true),
        computeUnits: .cpuAndNeuralEngine, vectorEstimator: .default)
    do {
        // The helper's own file check already proved every catalog file is
        // there, so this never reaches a network call.
        try await manager.initialize()
        let style = try Supertonic3VoiceStyle.load(
            from: voiceStyleURL(modelFolder: speak.modelFolder, voice: speak.voice))
        let loadMilliseconds = elapsed(since: loadStart)
        let warmUpStart = ContinuousClock.now
        _ = try? await manager.synthesize(
            text: "Hi.", language: speak.language, style: style, totalSteps: speak.steps,
            speed: Float(speak.speed))
        output.send(
            .ready(
                part: .voice, loadMilliseconds: loadMilliseconds,
                warmUpMilliseconds: elapsed(since: warmUpStart)))
        return LoadedVoice(manager: manager, style: style, speak: speak)
    } catch {
        output.send(.partUnavailable(part: .voice, reason: .loadFailed))
        return nil
    }
}

/// The ears: a few recognizers of Nemotron English, one for each open utterance.
/// Two are loaded at the start (one utterance can wait for its final text while
/// the next one starts), and a third one on demand. The frames of all utterances
/// come here one after another, so nothing overtakes.
private actor VoiceEars {
    private static let loadedAtStart = 2
    private static let maximum = 3
    /// Silence before each utterance. Without it the model gives no text for a
    /// "Stop" or a "Cancel" that is said alone.
    private static let leadMilliseconds = 400

    private struct Utterance {
        let recognizer: StreamingNemotronAsrManager
        var text = ""
    }

    private let folder: URL
    private let output: VoiceWorkerOutput
    private var free: [StreamingNemotronAsrManager] = []
    private var open: [UInt32: Utterance] = [:]

    init(_ hear: VoiceWorkerHearRequest, output: VoiceWorkerOutput) {
        folder = URL(fileURLWithPath: hear.modelFolder, isDirectory: true)
        self.output = output
    }

    /// Loads, and hears one chunk of silence: the first run of a program of the
    /// Neural Engine after an install or an update of Rafu can take seconds.
    func load() async -> Bool {
        let loadStart = ContinuousClock.now
        do {
            for _ in 0..<Self.loadedAtStart { free.append(try await makeRecognizer()) }
            let loadMilliseconds = elapsed(since: loadStart)
            let warmUpStart = ContinuousClock.now
            let silence = [Float](
                repeating: 0, count: VoiceWorkerProtocol.hearSampleRate * 1_120 / 1_000)
            if let buffer = makePCMBuffer(silence) {
                _ = try await free[0].process(audioBuffer: buffer)
            }
            await free[0].reset()
            output.send(
                .ready(
                    part: .ears, loadMilliseconds: loadMilliseconds,
                    warmUpMilliseconds: elapsed(since: warmUpStart)))
            return true
        } catch {
            free = []
            output.send(.partUnavailable(part: .ears, reason: .loadFailed))
            return false
        }
    }

    private func makeRecognizer() async throws -> StreamingNemotronAsrManager {
        let recognizer = StreamingNemotronAsrManager(requestedChunkSize: .ms1120)
        try await recognizer.loadModels(from: folder)
        return recognizer
    }

    func open(_ id: UInt32) async {
        await drop(id)
        if let recognizer = free.popLast() {
            open[id] = Utterance(recognizer: recognizer)
        } else if open.count < Self.maximum, let recognizer = try? await makeRecognizer() {
            open[id] = Utterance(recognizer: recognizer)
        } else {
            output.send(.utteranceFailed(id: id, reason: .noFreeRecognizer))
            return
        }
        let samples = VoiceWorkerProtocol.hearSampleRate * Self.leadMilliseconds / 1_000
        await hear(Data(count: samples * 2), in: id)
    }

    func hear(_ samples: Data, in id: UInt32) async {
        guard let utterance = open[id], let buffer = makePCMBuffer(floatSamples(fromInt16: samples))
        else { return }
        do {
            _ = try await utterance.recognizer.process(audioBuffer: buffer)
        } catch {
            return await fail(id)
        }
        let text = await utterance.recognizer.getPartialTranscript()
        guard text != utterance.text else { return }
        open[id]?.text = text
        send(.partialText(id: id, text: text))
    }

    func finish(_ id: UInt32) async {
        guard let utterance = open[id] else { return }
        do {
            let text = try await utterance.recognizer.finish()
            guard send(.finalText(id: id, text: text)) else { return await fail(id) }
            await drop(id)
        } catch {
            await fail(id)
        }
    }

    func drop(_ id: UInt32) async {
        guard let utterance = open.removeValue(forKey: id) else { return }
        await utterance.recognizer.reset()
        free.append(utterance.recognizer)
    }

    private func fail(_ id: UInt32) async {
        output.send(.utteranceFailed(id: id, reason: .engineError))
        await drop(id)
    }

    /// False for a text that is too long for the wire.
    @discardableResult
    private func send(_ message: VoiceWorkerMessage) -> Bool {
        guard (try? message.encoded()) != nil else { return false }
        output.send(message)
        return true
    }
}

/// Voice mode: loads the parts beside the frames, the ears first because they
/// load faster, and serves the frames until input ends.
nonisolated func runVoice(
    _ request: VoiceWorkerRequest, leftover: Data, output: VoiceWorkerOutput
) async -> MeetingWorkerExitCode {
    let ears = request.hear.map { VoiceEars($0, output: output) }
    let voice = Mutex<LoadedVoice?>(nil)
    let speak = request.speak

    var reader = VoiceWorkerFrameReader()
    var currentID: UInt32?
    var currentTask: Task<Void, Never>?
    let pump = WorkerInputPump()
    pump.start()

    func handle(_ data: Data) async {
        let messages: [VoiceWorkerMessage]
        do {
            messages = try reader.append(data)
        } catch {
            // An unknown type, a truncated payload, or a frame over the
            // wire's own limits: a protocol violation, not a cancel.
            exitWorker(.badRequest)
        }
        for message in messages {
            switch message {
            case .speak(let id, let text):
                guard let voice = voice.withLock({ $0 }) else {
                    output.send(.pieceEnd(id: id, result: .failed))
                    continue
                }
                // It waits for the end of the piece that runs, and the ears do
                // not wait with it.
                let previous = currentTask
                previous?.cancel()
                currentID = id
                currentTask = Task.detached {
                    await previous?.value
                    await speakPieces(
                        id: id, text: text, manager: voice.manager, style: voice.style,
                        speak: voice.speak, output: output)
                }
            case .cancelSpeak(let id) where id == currentID:
                currentTask?.cancel()
            case .openUtterance(let id): await ears?.open(id)
            case .utteranceSound(let id, let samples): await ears?.hear(samples, in: id)
            case .finishUtterance(let id): await ears?.finish(id)
            case .dropUtterance(let id): await ears?.drop(id)
            default:
                // `cancelSpeak` for an id already finished, and the messages of
                // the other direction.
                break
            }
        }
    }

    await withTaskGroup(of: Void.self) { group in
        group.addTask {
            let canHear = await ears?.load() ?? false
            // The session is over already.
            guard !Task.isCancelled else { return }
            if let speak {
                let loaded = await loadVoice(speak, output: output)
                voice.withLock { $0 = loaded }
            }
            // The app reads "ended with no ready" as a load failure.
            if !Task.isCancelled, !canHear, voice.withLock({ $0 }) == nil {
                exitWorker(.engineError)
            }
        }
        if !leftover.isEmpty { await handle(leftover) }
        for await block in pump.blocks {
            await handle(block)
            pump.blockUsed()
        }
        // `exit` in the middle of a load can crash in Core ML.
        group.cancelAll()
    }
    currentTask?.cancel()
    await currentTask?.value
    output.send(.memory(peakFootprintBytes: UInt64(memoryFootprint().peak)))
    return .done
}
