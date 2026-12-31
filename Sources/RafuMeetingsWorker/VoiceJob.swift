// The voice part of `--mode voice` (merge 1; the ears, merge 2, are not
// built yet, see `handle(_:)` below). One actor (`Supertonic3Manager`) is
// made, warmed up and used until standard input ends; no network call, no
// file write, no audio played here — the app plays the Float32 samples
// this sends.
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

/// Voice mode: loads Supertonic 3, warms it up with one short line (dropped,
/// never sent), then serves `speak`/`cancelSpeak` frames until input ends.
nonisolated func runVoice(
    _ request: VoiceWorkerRequest, leftover: Data, output: VoiceWorkerOutput
) async -> MeetingWorkerExitCode {
    guard let speak = request.speak else {
        // Only `hear` was asked for; that part is not built (merge 2).
        output.send(.partUnavailable(part: .ears, reason: .modelMissing))
        return .done
    }
    if request.hear != nil {
        output.send(.partUnavailable(part: .ears, reason: .modelMissing))
    }

    let loadStart = ContinuousClock.now
    let manager = Supertonic3Manager(
        directory: URL(fileURLWithPath: speak.modelFolder, isDirectory: true),
        computeUnits: .cpuAndNeuralEngine, vectorEstimator: .default)
    let style: Supertonic3VoiceStyle
    do {
        // The helper's own file check already proved every catalog file is
        // there, so this never reaches a network call.
        try await manager.initialize()
        style = try Supertonic3VoiceStyle.load(
            from: voiceStyleURL(modelFolder: speak.modelFolder, voice: speak.voice))
    } catch {
        // `ready` never comes; the app reads "the process ended with no
        // ready" the same as a load failure. Merge 1's binary protocol has
        // no error-line type of its own.
        return .engineError
    }
    let loadMilliseconds = UInt32(milliseconds(ContinuousClock.now - loadStart).rounded())

    // Warm-up: one short line, dropped. Until `ready`, the app keeps using
    // the Apple voice; one reply has one voice.
    let warmUpStart = ContinuousClock.now
    _ = try? await manager.synthesize(
        text: "Hi.", language: speak.language, style: style, totalSteps: speak.steps,
        speed: Float(speak.speed))
    let warmUpMilliseconds = UInt32(milliseconds(ContinuousClock.now - warmUpStart).rounded())
    output.send(
        .ready(
            part: .voice, loadMilliseconds: loadMilliseconds,
            warmUpMilliseconds: warmUpMilliseconds))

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
                currentTask?.cancel()
                await currentTask?.value
                currentID = id
                currentTask = Task.detached {
                    await speakPieces(
                        id: id, text: text, manager: manager, style: style, speak: speak,
                        output: output)
                }
            case .cancelSpeak(let id) where id == currentID:
                currentTask?.cancel()
            default:
                // `cancelSpeak` for an id already finished, and every merge-2
                // message: nothing to do yet.
                break
            }
        }
    }

    if !leftover.isEmpty { await handle(leftover) }
    for await block in pump.blocks {
        await handle(block)
        pump.blockUsed()
    }
    currentTask?.cancel()
    await currentTask?.value
    output.send(.memory(peakFootprintBytes: UInt64(memoryFootprint().peak)))
    return .done
}
