import Foundation
import RafuCore

// The words of Settings ▸ Meetings and the download sheet, as pure
// functions, so a test checks them without a view.

/// The one button of a model row.
nonisolated enum MeetingModelRowButton: Hashable, Sendable {
    case download
    case cancel
    case remove

    var title: String {
        switch self {
        case .download: "Download"
        case .cancel: "Cancel"
        case .remove: "Remove"
        }
    }
}

nonisolated struct MeetingModelRowState: Hashable, Sendable {
    var text: String
    /// Nil when the row has no button.
    var button: MeetingModelRowButton?
    /// 0...1 while a download runs, for the `ProgressView`.
    var progress: Double?
    var isFailure: Bool
}

nonisolated struct MeetingMicrophoneLine: Hashable, Sendable {
    var text: String
    /// "A headset microphone gives poor text. Use the Mac microphone." or nil.
    var warning: String?
}

nonisolated enum MeetingsSettingsPresentation {
    static let headsetWarning = "A headset microphone gives poor text. Use the Mac microphone."
    static let diagnostics =
        "A file with device names, app identifiers, error codes and timings."

    // MARK: The one sentence of a row, for each state

    static func keepAudio(_ retention: MeetingAudioRetention) -> String? {
        retention.days == nil ? nil : "The text stays."
    }

    static func summary(_ isOn: Bool) -> String {
        isOn
            ? "Your agent writes it, with no visible terminal."
            : "You can ask for one in the meeting."
    }

    static func agentsRead(_ isOn: Bool) -> String? {
        isOn ? "Agents in Ensemble terminals can search and read them." : nil
    }

    static func voiceReads(_ isOn: Bool) -> String? {
        isOn ? "Voice can find a meeting, read it to you and open it." : nil
    }

    static func models(canRemove: Bool) -> String {
        "Only when you press Download. Models stay on this Mac."
            + (canRemove
                ? "" : " Rafu cannot remove a model while a recording or processing runs.")
    }

    static func removeBlock(
        _ model: MeetingModelID, canRemove: Bool, isNemotronInVoice: Bool
    ) -> String? {
        if !canRemove { return "Rafu cannot remove a model while a recording or processing runs." }
        return model == .nemotronEnglish1120 && isNemotronInVoice
            ? "End the voice session first." : nil
    }

    /// The text of the box above the page, or nil when no download is needed.
    static func neededDownload(
        textEngine: MeetingTextEngineID, textNeedsDownload: Bool, hasSpeakerEngine: Bool
    ) -> String? {
        let text =
            textNeedsDownload
            ? "\(textEngineName(textEngine)) needs a download. Apple speech is in use." : nil
        let speakers =
            hasSpeakerEngine
            ? nil : "No speaker model is installed. Speakers are not told apart."
        let parts = [text, speakers].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func textEngineText(
        preference: MeetingTextEngineID,
        availability: [MeetingTextEngineID: MeetingEngineAvailability]
    ) -> String? {
        if resolvedFinalTextEngine(preference: preference, availability: availability)
            == preference
        {
            let live = resolvedLiveTextEngine(preference: preference, availability: availability)
            return live == preference ? nil : "Live text: \(textEngineName(live))."
        }
        return inUse(
            textEngineName(.appleSpeech), not: textEngineName(preference),
            availability: availability[preference])
    }

    static func speakerEngineText(
        preference: MeetingSpeakerEngineID,
        availability: [MeetingSpeakerEngineID: MeetingEngineAvailability]
    ) -> String? {
        let used = resolvedSpeakerEngine(preference: preference, availability: availability)
        switch used {
        case preference: return nil
        case nil: return "Speakers show as “Them” until a model is installed."
        case let other?:
            return inUse(
                speakerEngineName(other), not: speakerEngineName(preference),
                availability: availability[preference])
        }
    }

    private static func inUse(
        _ used: String, not preferred: String, availability: MeetingEngineAvailability?
    ) -> String {
        if case .needsModel = availability { return "\(used) is in use until the download." }
        return "\(used) is in use" + untilClause(name: preferred, availability: availability)
    }

    /// The name of the microphone that Rafu records now.
    static func usedMicrophone(
        choice: MeetingMicrophoneChoice, devices: [MeetingInputDevice],
        defaultInput: MeetingInputDevice?
    ) -> String {
        MeetingMicrophonePolicy.resolve(
            choice: choice, defaultInput: defaultInput, inputs: devices
        ).device.map(microphoneTitle) ?? "No microphone"
    }

    // MARK: Model rows

    static func modelRowState(
        installState: MeetingModelInstallState, entry: MeetingModelCatalogEntry
    ) -> MeetingModelRowState {
        switch installState {
        case .notInstalled:
            return .init(
                text: "Needs a \(entry.totalSizeText) download", button: .download, progress: nil,
                isFailure: false)
        case .downloading(let fraction):
            let clamped = min(max(fraction, 0), 1)
            let percent = Int((clamped * 100).rounded())
            return .init(
                text: "Downloading \(percent)%", button: .cancel, progress: clamped,
                isFailure: false)
        case .verifying:
            return .init(
                text: "Checking the files", button: .cancel, progress: nil, isFailure: false)
        case .installed:
            return .init(text: "Ready", button: .remove, progress: nil, isFailure: false)
        case .failed(let failure):
            return .init(
                text: failure.message, button: .download, progress: nil, isFailure: true)
        }
    }

    /// The question of the Remove confirmation.
    static func removeConfirmation(for model: MeetingModelID) -> String {
        let name = MeetingModelCatalog.entry(for: model).displayName
        switch model {
        case .nemotronEnglish1120, .whisperLargeV3:
            return "Remove the \(name) model? Rafu then uses Apple speech."
        case .nemotron3Fast32, .speakerKit:
            return
                "Remove the \(name) model? Rafu then uses the other speaker model, or does not tell speakers apart."
        }
    }

    // MARK: Engines

    static func textEngineName(_ id: MeetingTextEngineID) -> String {
        switch id {
        case .nemotronEnglish: MeetingModelCatalog.entry(for: .nemotronEnglish1120).displayName
        case .appleSpeech: "Apple speech"
        case .whisperKit: MeetingModelCatalog.entry(for: .whisperLargeV3).displayName
        }
    }

    static func speakerEngineName(_ id: MeetingSpeakerEngineID) -> String {
        switch id {
        case .nemotron3: "Nemotron 3"
        case .speakerKit: "SpeakerKit"
        }
    }

    /// The model a text engine needs, or nil (Apple speech).
    static func model(for engine: MeetingTextEngineID) -> MeetingModelID? {
        switch engine {
        case .nemotronEnglish: .nemotronEnglish1120
        case .appleSpeech: nil
        case .whisperKit: .whisperLargeV3
        }
    }

    static func model(for engine: MeetingSpeakerEngineID) -> MeetingModelID {
        switch engine {
        case .nemotron3: .nemotron3Fast32
        case .speakerKit: .speakerKit
        }
    }

    /// Why an engine that is not ready is not used, as the end of a
    /// sentence. An engine that is not registered at all is "not in this
    /// build yet".
    private static func untilClause(
        name: String, availability: MeetingEngineAvailability?
    ) -> String {
        switch availability {
        case nil: ". \(name) is not in this build yet."
        case .needsModel: ", until \(name) is installed."
        case .unavailable(let reason): ". \(name) is not available: \(reason)."
        case .ready: "."
        }
    }

    // MARK: Microphone

    static func microphoneTitle(_ device: MeetingInputDevice) -> String {
        device.name.isEmpty ? "Unnamed input" : device.name
    }

    /// True when a stored `device:<uid>` is not in the list.
    static func isMissingDevice(
        choice: MeetingMicrophoneChoice, devices: [MeetingInputDevice]
    ) -> Bool {
        guard case .device(let uid) = choice else { return false }
        return !devices.contains { $0.uid == uid }
    }

    static func microphoneLine(
        choice: MeetingMicrophoneChoice, devices: [MeetingInputDevice],
        defaultInput: MeetingInputDevice?
    ) -> MeetingMicrophoneLine {
        let resolution = MeetingMicrophonePolicy.resolve(
            choice: choice, defaultInput: defaultInput, inputs: devices)
        let resolved = resolution.device.map(microphoneTitle) ?? "no microphone found"
        let text: String
        switch choice {
        case .automatic: text = "Automatic uses: \(resolved)"
        case .systemDefault: text = "System default uses: \(resolved)"
        case .device:
            text =
                isMissingDevice(choice: choice, devices: devices)
                ? "The chosen microphone is not connected. Automatic uses: \(resolved)"
                : "Uses: \(resolved)"
        }
        return .init(text: text, warning: resolution.usesHeadsetMicrophone ? headsetWarning : nil)
    }

    // MARK: Pickers

    static func title(for retention: MeetingAudioRetention) -> String {
        switch retention {
        case .untilDeleted: "Until I delete"
        case .days30: "30 days"
        case .days7: "7 days"
        }
    }
}
