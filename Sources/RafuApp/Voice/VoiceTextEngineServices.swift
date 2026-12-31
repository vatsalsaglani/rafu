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

/// One piece of an answer for the voice.
nonisolated struct VoiceSentence: Equatable, Sendable {
    let text: String
    /// The sentences of one answer have the same number, and one voice.
    let reply: Int
    /// The natural voice makes it before the words. Other voices do not.
    let effect: VoiceSoundEffect?

    init(_ text: String, reply: Int = 0, effect: VoiceSoundEffect? = nil) {
        self.text = text
        self.reply = reply
        self.effect = effect
    }
}

/// The voice for `VoiceTextEngine`. The app uses `VoiceAppleSpeaker`, or
/// `VoiceFallbackSpeaker` with the natural voice.
nonisolated protocol VoiceTextSpeaking: Sendable {
    /// Loads the voice, so that the first sentence does not wait for it.
    func prepare() async

    /// Makes the sound of `sentence`, faster than real time, and gives it in
    /// order as 24 kHz mono PCM16. It plays nothing. Returns after the last
    /// piece.
    func speak(_ sentence: VoiceSentence, piece: @escaping @Sendable (Data) async -> Void) async

    /// The session is over. Ends each process of the voice.
    func close() async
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
    /// The text model may ask for a laugh, a sigh or a breath.
    var hasSoundEffects = false

    @available(macOS 26, *)
    static func live(_ context: VoiceEngineContext) -> VoiceTextEngineServices {
        let speaker = speaker(
            voiceID: context.preferences.localVoiceID,
            modelFolder: VoiceNaturalVoiceInstall.live.folder,
            helperURL: MeetingWorkerProcess.bundledHelperURL(),
            onHealth: { health in
                Task { @MainActor in VoiceNaturalVoiceFiles.shared.health = health }
            })
        return VoiceTextEngineServices(
            hearing: VoiceAppleHearing(), speaker: speaker,
            responses: VoiceResponsesClient(apiKey: context.apiKey),
            hasSoundEffects: speaker is VoiceFallbackSpeaker
                && context.preferences.localSoundEffects)
    }

    /// The voice that the user selected. A natural voice needs its files and
    /// the helper of the app; without them the standard voice of macOS speaks,
    /// and the setting stays.
    /// - Parameter modelFolder: `nil` when the files are not installed.
    static func speaker(
        voiceID: String?, modelFolder: URL?, helperURL: URL?,
        launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        onHealth: @escaping @Sendable (VoiceNaturalSpeaker.Health) -> Void = { _ in }
    ) -> any VoiceTextSpeaking {
        guard let natural = VoiceNaturalVoiceCatalog.voice(savedID: voiceID) else {
            return VoiceAppleSpeaker(
                voiceID: VoiceNaturalVoiceCatalog.isNatural(savedID: voiceID) ? nil : voiceID)
        }
        let apple = VoiceAppleSpeaker(voiceID: nil)
        guard let modelFolder, let helperURL else { return apple }
        return VoiceFallbackSpeaker(
            apple: apple,
            natural: VoiceNaturalSpeaker(
                modelFolder: modelFolder.path(percentEncoded: false), voiceID: natural.id,
                helperURL: helperURL, launcher: launcher, onHealth: onHealth))
    }
}
