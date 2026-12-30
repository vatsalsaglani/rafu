import Foundation
import RafuCore

/// Settings ▸ Voice values. Plain `UserDefaults`, never a secret.
nonisolated struct VoicePreferences: Sendable {
    static let liveModelKey = "voice.liveModel"
    static let backendKey = "voice.backend"
    static let voiceKey = "voice.voice"
    static let shareTerminalTailKey = "voice.shareTerminalTail"
    static let personalizationKey = "voice.personalization"
    static let monthlyCapKey = "voice.monthlyCapUSD"
    static let debugTranscriptKey = "voice.debugTranscript"
    static let agentUpdatesKey = "voice.agentUpdates"
    static let keepsCompanionKey = "voice.companion.keepOnCanvas"

    static let capRange = 1...50

    /// `nil` means `.standard`. `UserDefaults` is not `Sendable`, so the
    /// suite name is stored and the defaults opened per read.
    let suiteName: String?
    /// Only Rafu Lightning offers and sends a voice that no real session tried.
    let offersUntriedVoices: Bool

    init(
        suiteName: String? = nil,
        offersUntriedVoices: Bool = RafuAppIdentity.current.isLightning
    ) {
        self.suiteName = suiteName
        self.offersUntriedVoices = offersUntriedVoices
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// The saved live model, or the default when nothing is saved or the text
    /// is not the ID of a live model. A model that OpenAI no longer lists stays.
    /// Only a selection in Settings writes the key, so a later default moves
    /// only the users who selected nothing.
    var liveModel: VoiceLiveModel {
        Self.liveModel(saved: defaults.string(forKey: Self.liveModelKey))
    }

    /// The saved text when it is not the ID of a live model. Rafu keeps it.
    var unknownLiveModelName: String? {
        Self.unknownLiveModelName(saved: defaults.string(forKey: Self.liveModelKey))
    }

    static func liveModel(saved: String?) -> VoiceLiveModel {
        saved.flatMap(VoiceLiveModel.init(rawValue:)) ?? .default
    }

    static func unknownLiveModelName(saved: String?) -> String? {
        guard let saved, VoiceLiveModel(rawValue: saved) == nil else { return nil }
        return VoicePlainText.cut(saved)
    }

    var backend: VoiceBackendModel {
        defaults.string(forKey: Self.backendKey).flatMap(VoiceBackendModel.init(rawValue:))
            ?? .default
    }

    var voice: VoiceVoice {
        Self.voice(
            saved: defaults.string(forKey: Self.voiceKey), offersUntried: offersUntriedVoices)
    }

    static func voices(offersUntried: Bool) -> [VoiceVoice] {
        offersUntried ? VoiceVoice.allCases : VoiceVoice.triedVoices
    }

    static func voice(saved: String?, offersUntried: Bool) -> VoiceVoice {
        guard let voice = saved.flatMap(VoiceVoice.init(rawValue:)),
            voice.isTried || offersUntried
        else { return .default }
        return voice
    }

    /// Default on: the tail is shared only in Allow mode anyway.
    var sharesTerminalTail: Bool {
        defaults.object(forKey: Self.shareTerminalTailKey) as? Bool ?? true
    }

    /// Default off (opt-in).
    var personalization: Bool { defaults.bool(forKey: Self.personalizationKey) }

    /// Default off (opt-in). Read when a session opens.
    var keepsDebugTranscript: Bool { defaults.bool(forKey: Self.debugTranscriptKey) }

    /// Default on: Rafu speaks when an agent finishes or needs you, while a
    /// voice session is open. Read each time an update is due.
    var speaksAgentUpdates: Bool {
        defaults.object(forKey: Self.agentUpdatesKey) as? Bool ?? true
    }

    /// Default off: the companion shows only while a session is open.
    var keepsCompanion: Bool { defaults.bool(forKey: Self.keepsCompanionKey) }

    var monthlyCapDollars: Double {
        let stored = defaults.object(forKey: Self.monthlyCapKey) as? Int
        let value = stored ?? Int(VoiceCostMeter.defaultCapDollars)
        return Double(min(Self.capRange.upperBound, max(Self.capRange.lowerBound, value)))
    }
}
