import AVFoundation
import Foundation
import RafuCore
import Synchronization

/// The voice of the Mac, as sound in memory. It plays nothing: the sound goes
/// through the audio engine of the session, so that echo removal hears it.
///
/// What `AVSpeechSynthesizer.write` does (macOS 27.3, 2026-12-31):
/// - One text at a time. A second `write` while one runs gives one empty buffer
///   and ends, and `stopSpeaking` does not stop a `write`. So each text waits
///   for the one before it.
/// - `didFinish` is the only end. A buffer with one frame also comes in the
///   middle of a long text.
/// - The first text takes about 1.2 s, the next ones 15 to 45 ms to the first
///   sound. So `prepare` makes one text and drops it.
/// - The buffers come on the main thread, in 22,050 Hz Float32.
actor VoiceAppleSpeaker: VoiceTextSpeaking {
    /// A text that gives no end after this is over. The speech service of macOS
    /// went away, so the next text gets a new synthesizer.
    static let limit: Duration = .seconds(10)

    private let voiceID: String?
    private let limit: Duration
    private var synthesizer: AVSpeechSynthesizer?
    private var end: SpeechEnd?
    private var voice: AVSpeechSynthesisVoice?
    private var last: Task<Void, Never>?

    init(voiceID: String?, limit: Duration = VoiceAppleSpeaker.limit) {
        self.voiceID = voiceID
        self.limit = limit
    }

    func prepare() async { await speak(VoiceSentence("Ready.")) { _ in } }

    /// macOS owns the speech service: there is nothing to end.
    func close() async {}

    func speak(_ sentence: VoiceSentence, piece: @escaping @Sendable (Data) async -> Void) async {
        let text = sentence.text
        let previous = last
        let task = Task {
            await previous?.value
            await self.write(text, piece)
        }
        last = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func write(_ text: String, _ piece: @Sendable (Data) async -> Void) async {
        guard !Task.isCancelled else { return }
        let synthesizer = synthesizer ?? makeSynthesizer()
        guard let voice, let end else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let (chunks, continuation) = AsyncStream.makeStream(of: Chunk.self)
        end.begin(continuation)
        Self.write(utterance, with: synthesizer, to: continuation)
        let watchdog = Task {
            guard (try? await Task.sleep(for: self.limit)) != nil else { return }
            self.synthesizer = nil
            end.finish()
        }
        defer { watchdog.cancel() }
        var converter: VoicePCMConverter?
        var rate = 0.0
        for await chunk in chunks {
            if chunk.rate != rate {
                rate = chunk.rate
                converter = Self.converter(rate: rate)
            }
            if let buffer = converter?.convert(chunk.samples) {
                await piece(VoicePCMConverter.data(buffer))
            }
        }
        if let buffer = converter?.finish() { await piece(VoicePCMConverter.data(buffer)) }
        // A cancelled task leaves the loop at once, but the write still runs.
        await end.wait()
    }

    private func makeSynthesizer() -> AVSpeechSynthesizer {
        let synthesizer = AVSpeechSynthesizer()
        let end = SpeechEnd()
        synthesizer.delegate = end
        self.synthesizer = synthesizer
        self.end = end
        voice = Self.voice(voiceID)
        return synthesizer
    }

    /// The voice of the user, or the standard English one when it is gone.
    nonisolated static func voice(_ identifier: String?) -> AVSpeechSynthesisVoice? {
        identifier.flatMap(AVSpeechSynthesisVoice.init(identifier:))
            ?? AVSpeechSynthesisVoice(language: "en-US")
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") }
    }

    private nonisolated static func converter(rate: Double) -> VoicePCMConverter? {
        guard
            let input = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
            let output = VoicePCMConverter.voiceFormat
        else { return nil }
        return VoicePCMConverter(from: input, to: output)
    }

    /// One buffer of the synthesizer: Float32 samples of channel 0.
    private nonisolated struct Chunk: Sendable {
        let rate: Double
        let samples: Data
    }

    /// Outside the actor: the block runs on a thread of macOS, and a block that
    /// is isolated to an actor would trap there.
    private nonisolated static func write(
        _ utterance: AVSpeechUtterance, with synthesizer: AVSpeechSynthesizer,
        to continuation: AsyncStream<Chunk>.Continuation
    ) {
        synthesizer.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0,
                let samples = samples(of: buffer)
            else { return }
            continuation.yield(Chunk(rate: buffer.format.sampleRate, samples: samples))
        }
    }

    private nonisolated static func samples(of buffer: AVAudioPCMBuffer) -> Data? {
        let count = Int(buffer.frameLength)
        let step = buffer.stride
        var samples: [Float]
        if let source = buffer.floatChannelData?[0] {
            samples = (0..<count).map { source[$0 * step] }
        } else if let source = buffer.int16ChannelData?[0] {
            samples = (0..<count).map { Float(source[$0 * step]) / 32_768 }
        } else if let source = buffer.int32ChannelData?[0] {
            samples = (0..<count).map { Float(source[$0 * step]) / 2_147_483_648 }
        } else {
            return nil
        }
        return samples.withUnsafeBytes { Data($0) }
    }

    /// Knows when the text that runs is over.
    private nonisolated final class SpeechEnd: NSObject, AVSpeechSynthesizerDelegate, Sendable {
        private struct State {
            var running: AsyncStream<Chunk>.Continuation?
            var waiter: CheckedContinuation<Void, Never>?
        }
        private let state = Mutex(State())

        func begin(_ continuation: AsyncStream<Chunk>.Continuation) {
            state.withLock { $0.running = continuation }
        }

        /// One caller at a time. It does not listen to a cancellation.
        func wait() async {
            await withCheckedContinuation { waiter in
                let isOver = state.withLock { state in
                    if state.running != nil { state.waiter = waiter }
                    return state.running == nil
                }
                if isOver { waiter.resume() }
            }
        }

        func finish() {
            let old = state.withLock { state in
                defer { state = State() }
                return state
            }
            old.running?.finish()
            old.waiter?.resume()
        }

        func speechSynthesizer(
            _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
        ) { finish() }

        func speechSynthesizer(
            _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
        ) { finish() }
    }
}
