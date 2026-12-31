import AVFoundation
import Foundation
import RafuCore
import Speech

/// Hears one utterance after another with the speech recognition of macOS 26,
/// in English, on this Mac. One `SpeechAnalyzer` for each utterance: it starts
/// in about 35 ms, and the final text comes about 50 ms after the last frame
/// (macOS 27.3, 2026-12-31).
///
/// `AnalysisContext.contextualStrings` is not used: with the names of the
/// agents in it, `SpeechTranscriber` gave the same text for all 60 recorded
/// commands ("Tara" for Terra too). The names go into the request instead.
@available(macOS 26, *)
nonisolated struct VoiceAppleHearing: VoiceUtteranceHearing {
    static let localeIdentifier = "en-US"
    /// 60 s of frames, if the analyzer does not keep up.
    static let bufferedFrames = 3_000

    /// Rafu never starts a download here; Settings ▸ Voice has a button for it.
    func prepare() async throws {
        switch await SystemAppleSpeechAnalyzer().assetStatus() {
        case .installed: break
        case .needsSystemDownload, .downloading: throw VoiceError.speechNotInstalled
        case .unsupported: throw VoiceError.localEngineFailed
        }
    }

    @concurrent
    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        guard
            let locale = await SpeechTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: Self.localeIdentifier))
        else { throw VoiceError.speechNotInstalled }
        let transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [],
            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        // The model goes when no analyzer is there: nothing stays after close.
        let analyzer = SpeechAnalyzer(
            modules: [transcriber],
            options: .init(priority: .userInitiated, modelRetention: .whileInUse))
        return try await withTaskCancellationHandler {
            try await Self.run(analyzer, transcriber, frames, partial)
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func run(
        _ analyzer: SpeechAnalyzer, _ transcriber: SpeechTranscriber, _ frames: AsyncStream<Data>,
        _ partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let voice = VoicePCMConverter.voiceFormat
        let best = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber], considering: voice)
        guard let format = (best ?? voice).map(AppleSpeechAudioFormat.init(_:)) else {
            throw VoiceError.localEngineFailed
        }
        try await analyzer.prepareToAnalyze(in: format.makeFormat())
        let (input, continuation) = AsyncStream.makeStream(
            of: AnalyzerInput.self, bufferingPolicy: .bufferingOldest(bufferedFrames))
        try await analyzer.start(inputSequence: input)
        async let text = read(transcriber, partial)
        await feed(frames, to: continuation, format: format)
        try Task.checkCancellation()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await text
    }

    private static func feed(
        _ frames: AsyncStream<Data>, to continuation: AsyncStream<AnalyzerInput>.Continuation,
        format: AppleSpeechAudioFormat
    ) async {
        defer { continuation.finish() }
        guard let voice = VoicePCMConverter.voiceFormat, let output = format.makeFormat(),
            let converter = VoicePCMConverter(from: voice, to: output)
        else { return }
        for await frame in frames {
            if let buffer = converter.convert(frame) {
                continuation.yield(AnalyzerInput(buffer: buffer))
            }
        }
        if let buffer = converter.finish() { continuation.yield(AnalyzerInput(buffer: buffer)) }
    }

    /// A partial result replaces the one before it; a final one stays, and the
    /// next results are about the sound after it.
    private static func read(
        _ transcriber: SpeechTranscriber, _ partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        var fixed = ""
        var text = ""
        for try await result in transcriber.results {
            text = joined(fixed, String(result.text.characters))
            if result.isFinal { fixed = text }
            await partial(text)
        }
        return text
    }

    static func joined(_ first: String, _ second: String) -> String {
        guard let last = first.last, let next = second.first, !last.isWhitespace,
            !next.isWhitespace
        else { return first + second }
        return first + " " + second
    }
}
