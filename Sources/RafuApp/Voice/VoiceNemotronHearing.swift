import AVFoundation
import Foundation
import RafuCore
import Synchronization

/// Hears one utterance with Nemotron English in the helper of the voice session.
/// Its text comes in steps: one for each 1,120 ms of sound, and the rest about
/// 20 ms after the last frame.
nonisolated struct VoiceNemotronHearing: Sendable {
    let session: VoiceWorkerSession
    /// A final text that comes later than this does not come: the helper hangs.
    var finalLimit: Duration = .seconds(1)

    /// Nil when the helper cannot hear the utterance, or ended in it.
    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String? {
        guard let (id, heard) = await session.openUtterance() else { return nil }
        let text = await withTaskGroup(of: String?.self) { group in
            group.addTask {
                await feed(frames, to: id)
                try? await Task.sleep(for: finalLimit)
                return nil
            }
            group.addTask {
                for await answer in heard {
                    switch answer {
                    case .partial(let text): await partial(text)
                    case .final(let text): return text
                    }
                }
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
        await session.dropUtterance(id)
        try Task.checkCancellation()
        return text
    }

    /// 24 kHz PCM16 of the session to the 16 kHz PCM16 of the model.
    private func feed(_ frames: AsyncStream<Data>, to id: UInt32) async {
        guard let voice = VoicePCMConverter.voiceFormat,
            let output = AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: Double(VoiceWorkerProtocol.hearSampleRate), channels: 1,
                interleaved: true),
            let converter = VoicePCMConverter(from: voice, to: output)
        else { return }
        for await frame in frames {
            guard let buffer = converter.convert(frame) else { continue }
            await session.hear(VoicePCMConverter.data(buffer), in: id)
        }
        guard !Task.isCancelled else { return }
        if let buffer = converter.finish() {
            await session.hear(VoicePCMConverter.data(buffer), in: id)
        }
        await session.finishUtterance(id)
    }
}

/// Nemotron English, with Apple speech for each utterance that it cannot hear:
/// while it loads, when all its recognizers are busy, when its helper ends or
/// hangs in an utterance, and when it finds no word: it can miss a short "No". Then Apple gets the whole sound of that utterance
/// from its first frame, so no word is lost. The recognition changes only
/// between utterances, or after such a failure.
actor VoiceFallbackHearing: VoiceUtteranceHearing {
    private let apple: any VoiceUtteranceHearing
    private let nemotron: VoiceNemotronHearing
    private var canAppleHear = false

    init(
        apple: any VoiceUtteranceHearing, session: VoiceWorkerSession,
        finalLimit: Duration = .seconds(1)
    ) {
        self.apple = apple
        nemotron = VoiceNemotronHearing(session: session, finalLimit: finalLimit)
    }

    /// Waits for Apple only, and Nemotron loads beside it. Without the speech
    /// files of macOS nobody else can hear, so then it waits for Nemotron.
    func prepare() async throws {
        await nemotron.session.start()
        do {
            try await apple.prepare()
            canAppleHear = true
        } catch {
            guard await nemotron.session.waitUntilReady(.ears) else { throw error }
        }
    }

    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        try await hear(frames, isStepped: { _ in }, partial: partial).text
    }

    func hear(
        _ frames: AsyncStream<Data>, isStepped: @escaping @Sendable (Bool) async -> Void,
        partial: @escaping @Sendable (String) async -> Void
    ) async throws -> VoiceHeard {
        let kept = VoiceKeptFrames()
        let keeping = Task { await kept.keep(frames) }
        defer { keeping.cancel() }
        var foundNoWord = false
        // With no second recognition, the helper that starts again hears it.
        for _ in 0..<(canAppleHear ? 1 : 2) {
            let session = nemotron.session
            let canHear =
                canAppleHear
                ? await session.isReady(.ears) : await session.waitUntilReady(.ears)
            guard canHear else { break }
            await isStepped(true)
            if let text = try await nemotron.hear(kept.stream(), partial: partial) {
                if !text.isEmpty || !canAppleHear {
                    return VoiceHeard(text, recognizer: .nemotron)
                }
                foundNoWord = true
            }
        }
        await isStepped(false)
        return VoiceHeard(
            try await apple.hear(kept.stream(), partial: partial),
            recognizer: foundNoWord ? .both : .apple)
    }

    func close() async { await nemotron.session.close() }
}

/// The sound of one utterance, in memory only and only while it is heard, so
/// that a second recognition can hear it from the start.
nonisolated final class VoiceKeptFrames: Sendable {
    /// Five minutes of 24 kHz PCM16: 14.4 MB. Only a key that is held can make a
    /// longer utterance; then the oldest sound goes.
    static let maximumBytes = 5 * 60 * bytesPerSecond
    private static let bytesPerSecond = Int(VoiceAudioFormat.sampleRate) * 2

    private struct State {
        var sound = Data()
        var next: AsyncStream<Data>.Continuation?
        var isOver = false
    }
    private let state = Mutex(State())

    /// Returns when the frames end.
    func keep(_ frames: AsyncStream<Data>) async {
        for await frame in frames { add(frame) }
        state.withLock { state in
            state.isOver = true
            state.next?.finish()
        }
    }

    func add(_ frame: Data) {
        state.withLock { state in
            state.sound.append(frame)
            // A minute at a time: it copies the sound.
            if state.sound.count > Self.maximumBytes + 60 * Self.bytesPerSecond {
                state.sound = Data(state.sound.suffix(Self.maximumBytes))
            }
            state.next?.yield(frame)
        }
    }

    /// All sound until now, in pieces of one second, and then each new frame.
    /// Only the newest stream gets the new frames.
    func stream() -> AsyncStream<Data> {
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self)
        state.withLock { state in
            for start in stride(from: 0, to: state.sound.count, by: Self.bytesPerSecond) {
                continuation.yield(Data(state.sound.dropFirst(start).prefix(Self.bytesPerSecond)))
            }
            state.next?.finish()
            state.next = continuation
            if state.isOver { continuation.finish() }
        }
        return stream
    }
}
