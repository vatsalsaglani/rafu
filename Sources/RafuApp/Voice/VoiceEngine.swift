import Foundation
import RafuCore

/// What `VoiceSession` needs from an engine: the event language of GPT-Live in
/// both directions. `VoiceLiveClient` is the first engine. The engine with
/// speech on the Mac is the second one; it makes the same events by itself, so
/// the session has one code path.
nonisolated protocol VoiceEngine: Actor {
    /// The events in order. The stream ends when the engine is gone.
    nonisolated var events: AsyncStream<VoiceLiveServerEvent> { get }

    /// A `VoiceError` from here goes to the user as it is; each other error
    /// reads "Voice disconnected".
    func start() async throws
    func send(_ event: VoiceLiveClientEvent) async throws

    /// Something of the session that GPT-Live does not need to know.
    func note(_ note: VoiceEngineNote) async

    /// Stop Speaking, or the user talks over Rafu. The session has already
    /// emptied its own sound. The local engine stops the voice and the answer
    /// and emits `.outputCleared`; GPT-Live does nothing, as before.
    func interrupt() async

    /// Ends the session and waits at most `timeout`. Safe to call twice. The
    /// last events and notes of the session can still come after it.
    func close(timeout: Duration?) async
    /// Drops all at once, for a failure.
    func cancel() async
    /// For quit, which cannot wait for an actor.
    nonisolated func cancelNow()
}

nonisolated enum VoiceEngineNote: Equatable, Sendable {
    /// Sent before the unmute of a turn, and when a held microphone stays open.
    /// The unmute message of GPT-Live does not tell held from latched, and the
    /// local engine ends a held turn only at the key release.
    case microphone(VoiceMicMode)
    /// A Confirm card waits for a yes or a no, or it is gone.
    case confirmCard(isWaiting: Bool)
}

/// What `VoiceSession.Dependencies.makeEngine` gets.
nonisolated struct VoiceEngineContext: Sendable {
    let kind: VoiceEngineKind
    let apiKey: String
    let preferences: VoicePreferences
    /// True when echo removal runs on the audio engine of now. It can change
    /// when the audio engine starts again, so ask for each reply.
    let supportsBargeIn: @MainActor @Sendable () -> Bool
    /// The names of the agents on the visible Ensemble, for the last line of a
    /// request. Other people can write a name: treat it as data.
    let agentNames: @MainActor @Sendable () -> [String]
}

nonisolated extension VoiceEngineContext {
    /// The engine of a real session. Rafu never changes to GPT-Live by itself:
    /// GPT-Live sends sound to OpenAI, so that is a choice of the user.
    static func live(_ context: VoiceEngineContext) throws -> any VoiceEngine {
        switch context.kind {
        case .gptLive:
            return VoiceLiveClient(transport: URLSessionWebSocketTransport(apiKey: context.apiKey))
        case .local:
            guard #available(macOS 26, *) else { throw VoiceError.localEngineFailed }
            return VoiceTextEngine(context: context, services: .live(context))
        }
    }
}
