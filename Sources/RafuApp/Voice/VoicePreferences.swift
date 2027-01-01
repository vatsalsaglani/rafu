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
    static let engineKey = "voice.engine"
    static let localVoiceIDKey = "voice.local.voiceID"
    static let localBargeInKey = "voice.local.bargeIn"
    static let localHearingKey = "voice.local.hearing"
    static let localSoundEffectsKey = "voice.local.soundEffects"
    static let localAGCOffKey = "voice.local.agcOff"

    static let capRange = 1...50

    /// `nil` means `.standard`. `UserDefaults` is not `Sendable`, so the
    /// suite name is stored and the defaults opened per read.
    let suiteName: String?

    init(suiteName: String? = nil) { self.suiteName = suiteName }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// Which engine a new session uses. The standard is GPT-Live.
    var engine: VoiceEngineKind {
        Self.engine(
            saved: defaults.string(forKey: Self.engineKey),
            isLocalSupported: Self.isLocalEngineSupported)
    }

    /// The local engine needs the speech recognition of macOS 26. On an older
    /// Mac a saved "local" reads as GPT-Live, and the saved text stays.
    static func engine(saved: String?, isLocalSupported: Bool) -> VoiceEngineKind {
        let kind = saved.flatMap(VoiceEngineKind.init(rawValue:)) ?? .default
        return kind == .local && !isLocalSupported ? .gptLive : kind
    }

    static var isLocalEngineSupported: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    /// The identifier of the system voice for the local engine. `nil` means
    /// the standard English voice.
    var localVoiceID: String? {
        defaults.string(forKey: Self.localVoiceIDKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Which recognition hears the user with the local engine.
    var localHearing: VoiceHearingChoice {
        VoiceHearingChoice(saved: defaults.string(forKey: Self.localHearingKey))
    }

    /// Default off: with the local engine the user stops Rafu by key or by a
    /// click. On: also by voice, when echo removal runs.
    var localBargeIn: Bool { defaults.bool(forKey: Self.localBargeInKey) }

    /// Hidden, default off: no automatic gain control for the local engine. Only
    /// to compare in a real room; no switch shows it.
    var isLocalAGCOff: Bool { engine == .local && defaults.bool(forKey: Self.localAGCOffKey) }

    /// Default on: a natural voice can laugh, sigh or breathe. Read when a
    /// session opens.
    var localSoundEffects: Bool {
        defaults.object(forKey: Self.localSoundEffectsKey) as? Bool ?? true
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

    var voice: VoiceVoice { Self.voice(saved: defaults.string(forKey: Self.voiceKey)) }

    static func voice(saved: String?) -> VoiceVoice {
        saved.flatMap(VoiceVoice.init(rawValue:)) ?? .default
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
