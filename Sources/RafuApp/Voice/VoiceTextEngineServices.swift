import Foundation
import RafuCore

/// Speech recognition for `VoiceTextEngine`. The app uses `VoiceAppleHearing`, or
/// `VoiceFallbackHearing` with Nemotron English.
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

    /// The same, and who found the text. `isStepped` says before the first text
    /// if it comes in steps of about one second, and again when that changes.
    func hear(
        _ frames: AsyncStream<Data>, isStepped: @escaping @Sendable (Bool) async -> Void,
        partial: @escaping @Sendable (String) async -> Void
    ) async throws -> VoiceHeard

    /// The session is over. Ends each process of the recognition.
    func close() async
}

nonisolated extension VoiceUtteranceHearing {
    func hear(
        _ frames: AsyncStream<Data>, isStepped: @escaping @Sendable (Bool) async -> Void,
        partial: @escaping @Sendable (String) async -> Void
    ) async throws -> VoiceHeard {
        VoiceHeard(try await hear(frames, partial: partial), recognizer: .apple)
    }

    func close() async {}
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

    /// A short sound for the wait, whole, in this voice. Nil: it has none.
    func sound(of fill: VoiceFill) async -> Data?

    /// The session is over. Ends each process of the voice.
    func close() async
}

nonisolated extension VoiceTextSpeaking {
    func sound(of fill: VoiceFill) async -> Data? { nil }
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
    /// The sounds for the wait. None without `hasSoundEffects`.
    var fills: [VoiceFill] = []
    var turnsWithoutFills = 1

    @available(macOS 26, *)
    static func live(_ context: VoiceEngineContext) -> VoiceTextEngineServices {
        let (hearing, speaker) = parts(
            voiceID: context.preferences.localVoiceID,
            voiceFolder: VoiceNaturalVoiceInstall.live.folder,
            hearing: context.preferences.localHearing,
            hearingFolder: VoiceNemotronFiles.installedFolder(),
            helperURL: MeetingWorkerProcess.bundledHelperURL(),
            onHealth: { part, health in
                Task { @MainActor in
                    switch part {
                    case .voice:
                        if let health { VoiceNaturalVoiceFiles.shared.health = health }
                    case .ears: VoiceNemotronFiles.shared.health = health
                    }
                }
            })
        let hasSoundEffects =
            speaker is VoiceFallbackSpeaker && context.preferences.localSoundEffects
        return VoiceTextEngineServices(
            hearing: hearing, speaker: speaker,
            responses: VoiceResponsesClient(apiKey: context.apiKey),
            hasSoundEffects: hasSoundEffects,
            fills: hasSoundEffects ? VoiceEffectClips.bundled.fills() : [])
    }

    /// The recognition and the voice that the user selected, with one helper for
    /// both. Each needs its files and the helper of the app; without them macOS
    /// hears or speaks, and the setting stays.
    /// - Parameters:
    ///   - voiceFolder: `nil` when the files are not installed.
    ///   - hearingFolder: the same.
    @available(macOS 26, *)
    static func parts(
        voiceID: String?, voiceFolder: URL?, hearing: VoiceHearingChoice, hearingFolder: URL?,
        helperURL: URL?, launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        onHealth:
            @escaping @Sendable (VoiceWorkerSession.Part, VoiceWorkerSession.Health?) -> Void =
            { _, _ in }
    ) -> (hearing: any VoiceUtteranceHearing, speaker: any VoiceTextSpeaking) {
        let voice = VoiceNaturalVoiceCatalog.voice(savedID: voiceID)
        let speak = voice.flatMap { voice in
            voiceFolder.map {
                VoiceWorkerSpeakRequest(
                    modelFolder: $0.path(percentEncoded: false), voice: voice.id)
            }
        }
        let hear =
            hearing.listener(isNemotronInstalled: hearingFolder != nil) == .nemotron
            ? hearingFolder.map {
                VoiceWorkerHearRequest(modelFolder: $0.path(percentEncoded: false))
            } : nil
        let macVoice = VoiceAppleSpeaker(
            voiceID: VoiceNaturalVoiceCatalog.isNatural(savedID: voiceID) ? nil : voiceID)
        guard let helperURL, speak != nil || hear != nil else {
            return (VoiceAppleHearing(), macVoice)
        }
        let session = VoiceWorkerSession(
            request: VoiceWorkerRequest(speak: speak, hear: hear), helperURL: helperURL,
            launcher: launcher, onHealth: onHealth)
        return (
            hear == nil
                ? VoiceAppleHearing()
                : VoiceFallbackHearing(apple: VoiceAppleHearing(), session: session),
            speak.map {
                VoiceFallbackSpeaker(
                    apple: macVoice,
                    natural: VoiceNaturalSpeaker(session: session, voiceID: $0.voice))
            } ?? macVoice
        )
    }
}
