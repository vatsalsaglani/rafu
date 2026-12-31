import Foundation

/// Which engine hears the user and speaks (Settings ▸ Voice, `voice.engine`).
/// `VoicePreferences.engine` reads it, and `VoiceSession` reads it one time for
/// each session.
public nonisolated enum VoiceEngineKind: String, CaseIterable, Codable, Identifiable, Sendable {
    /// GPT-Live: the sound goes to OpenAI.
    case gptLive = "gpt-live"
    /// Speech recognition and the voice are on this Mac; only text goes to
    /// OpenAI. It needs macOS 26.
    case local

    public static let `default` = VoiceEngineKind.gptLive

    public var id: String { rawValue }

    /// The text model of a session. The local engine was measured with Terra
    /// only: Luna called a tool in 15 of 24 requests that needed none.
    public func backend(selected: VoiceBackendModel) -> VoiceBackendModel {
        switch self {
        case .gptLive: selected
        case .local: .terra
        }
    }
}
