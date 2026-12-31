import Foundation
import RafuCore

/// Speech recognition for `VoiceTextEngine`. The app uses `VoiceAppleHearing`.
nonisolated protocol VoiceUtteranceHearing: Sendable {
    /// Throws a `VoiceError` when English cannot be recognized now. It never
    /// downloads anything.
    func prepare() async throws

    /// Hears one utterance: frames of 20 ms of 24 kHz mono PCM16 until the
    /// stream ends. `partial` gets the whole text each time it changes. The
    /// result is the final text; "" when there was no word. A cancelled task
    /// stops the recognition.
    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String
}

/// The voice for `VoiceTextEngine`. The app uses `VoiceAppleSpeaker`.
nonisolated protocol VoiceTextSpeaking: Sendable {
    /// Loads the voice, so that the first sentence does not wait for it.
    func prepare() async

    /// Makes the sound of `text`, faster than real time, and gives it in order
    /// as 24 kHz mono PCM16. It plays nothing. Returns after the last piece.
    func speak(_ text: String, piece: @escaping @Sendable (Data) async -> Void) async
}

/// The text requests of `VoiceTextEngine`. The app uses `VoiceResponsesClient`.
nonisolated protocol VoiceResponsesStreaming: Sendable {
    /// Sends one request and gives its events in order. The last one says
    /// `isLast`. A cancelled task ends the request and gives nothing more.
    func stream(
        _ body: Data, onEvent: @escaping @Sendable (VoiceResponsesEvent) async -> Void) async

    /// Drops every connection at once. Later requests give nothing.
    func close()
}

/// One steady clock: the time since the engine was made.
nonisolated struct VoiceEngineClock: Sendable {
    let now: @Sendable () -> Duration
    /// Throws when its task is cancelled.
    let sleep: @Sendable (_ until: Duration) async throws -> Void

    static func continuous() -> VoiceEngineClock {
        let clock = ContinuousClock()
        let start = clock.now
        return VoiceEngineClock(
            now: { clock.now - start },
            sleep: { try await clock.sleep(until: start + $0, tolerance: .milliseconds(5)) })
    }
}

/// What `VoiceTextEngine` works with. Tests give doubles.
nonisolated struct VoiceTextEngineServices: Sendable {
    var hearing: any VoiceUtteranceHearing
    var speaker: any VoiceTextSpeaking
    var responses: any VoiceResponsesStreaming
    var clock = VoiceEngineClock.continuous()

    @available(macOS 26, *)
    static func live(_ context: VoiceEngineContext) -> VoiceTextEngineServices {
        VoiceTextEngineServices(
            hearing: VoiceAppleHearing(),
            speaker: VoiceAppleSpeaker(voiceID: context.preferences.localVoiceID),
            responses: VoiceResponsesClient(apiKey: context.apiKey))
    }
}
