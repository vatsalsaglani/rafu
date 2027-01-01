import AVFoundation
import AppKit
import RafuCore
import SwiftUI

/// What Settings ▸ Voice reads besides the stored settings. Tests and pictures
/// give invented answers.
struct VoiceSettingsSystem {
    /// It must not read the key.
    var hasKey: () async -> Bool
    var microphone: () -> SystemMicrophoneAccess
    /// macOS shows its question. Only a click calls it.
    var requestMicrophone: () async -> Void
    /// Nil: the line does not show.
    var microphoneMode: () -> VoiceMicrophoneMode? = { nil }
    /// The panel of macOS. An app cannot set the mode.
    var showMicrophoneModes: () -> Void = {}
    var hasChordConflict: () -> Bool
    var isGlobalHotkey: () -> Bool
    var hasConnectedAgent: () -> Bool
    var usage: () -> (meter: VoiceCostMeter, month: String)
    /// The live models that the menu offers.
    var models: VoiceModelList
    /// The last start that OpenAI refused, until a session starts.
    var lastRefusal: () -> VoiceRefusal? = { nil }
    /// How each voice sounds.
    var samples: VoiceSamplePlayer
    /// macOS 26 or later: the engine with speech on this Mac can run.
    var isLocalSupported = VoicePreferences.isLocalEngineSupported
    var speechFiles: VoiceSpeechFiles
    var macVoices: VoiceMacVoices
    var naturalVoice: VoiceNaturalVoiceFiles
    var nemotron: VoiceNemotronFiles

    static let live = VoiceSettingsSystem(
        hasKey: { await VoiceKeyResolver.hasOpenAIKey() },
        microphone: {
            switch VoiceMicrophonePermission.access {
            case .allowed: .allowed
            case .notAsked: .notAsked
            case .denied: .denied
            }
        },
        requestMicrophone: { _ = await VoiceMicrophonePermission.request() },
        microphoneMode: {
            // With no voice processing, macOS has no mode for the microphone.
            VoiceSession.shared.hasVoiceProcessing == false
                ? nil : VoiceMicrophoneMode(AVCaptureDevice.preferredMicrophoneMode)
        },
        showMicrophoneModes: { AVCaptureDevice.showSystemUserInterface(.microphoneModes) },
        hasChordConflict: { VoiceHotkeyConflict.isActive() },
        isGlobalHotkey: { VoiceHotkey.shared.isGlobal },
        hasConnectedAgent: { !AgentActivityStore.shared.connectedProviders.isEmpty },
        usage: {
            let costs = VoiceSession.shared.costStore
            return (costs.meter, costs.month)
        },
        models: .shared, lastRefusal: { VoiceSession.shared.lastRefusal }, samples: .shared,
        speechFiles: .shared, macVoices: .shared, naturalVoice: .shared,
        nemotron: .shared)
}

/// Asks OpenAI for its models now. A voice session also does it, once a day.
private struct VoiceModelCheckButton: View {
    let models: VoiceModelList

    var body: some View {
        RafuIconButton(
            "Check for new models", icon: "arrow.clockwise", tooltip: "Check for new models",
            size: 24, iconSize: 11
        ) { models.check() }
        .disabled(models.isChecking)
        .opacity(models.isChecking ? 0 : 1)
        .overlay {
            if models.isChecking {
                ProgressView().controlSize(.small).accessibilityLabel("Rafu checks the list")
            }
        }
        .onDisappear { models.cancel() }
    }
}

/// Plays how the selected voice sounds, or stops it.
struct VoiceSampleButton: View {
    let samples: VoiceSamplePlayer
    let isPlaying: Bool
    let toggle: () -> Void
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.settingsPageIsShown) private var isShown

    var body: some View {
        let block = samples.block
        let name = isPlaying ? "Stop the voice" : "Hear the voice"
        RafuIconButton(
            name, icon: isPlaying ? "stop.fill" : "speaker.wave.2",
            tooltip: block.map(VoiceSettingsPresentation.sampleBlock) ?? name, size: 24,
            iconSize: 11
        ) { toggle() }
        // Only while the sentence plays: some seconds.
        .symbolEffect(.pulse, options: .repeating, isActive: isPlaying && !reduceMotion)
        .disabled(block != nil)
        .onChange(of: isShown) { if !isShown { samples.stop() } }
        .onDisappear { samples.stop() }
    }
}

/// The sections of Settings ▸ Voice. Every value here is a plain preference;
/// the OpenAI key stays in Settings ▸ Providers & keys and the Keychain.
struct VoiceSettingsSection: View {
    let system: VoiceSettingsSystem
    @State private var pathPreview: SettingsPreviewModel
    @State private var costPreview: SettingsPreviewModel
    @State private var hasKey = true
    @State private var microphone = SystemMicrophoneAccess.notAsked
    @State private var microphoneMode: VoiceMicrophoneMode?
    @State private var chordConflict = false
    @AppStorage(VoicePreferences.engineKey) private var savedEngine = VoiceEngineKind.default
        .rawValue
    @Environment(SettingsWindowModel.self) private var window: SettingsWindowModel?

    init(
        system: VoiceSettingsSystem, pathPreview: SettingsPreviewModel,
        costPreview: SettingsPreviewModel
    ) {
        self.system = system
        _pathPreview = State(initialValue: pathPreview)
        _costPreview = State(initialValue: costPreview)
    }

    var body: some View {
        let engine = VoicePreferences.engine(
            saved: savedEngine, isLocalSupported: system.isLocalSupported)
        Group {
            VoiceEngineSettingsSection(
                engine: engine, isLocalSupported: system.isLocalSupported,
                files: system.speechFiles, nemotron: system.nemotron
            ) { savedEngine = $0.rawValue }
            .environment(pathPreview)
            if !hasKey {
                SettingsStateBox(
                    .needsKey, text: VoiceSettingsPresentation.needsKey,
                    button: .init("Add a Key") { SettingsPaneRouter.shared.request(.providers) })
            }
            VoiceTalkSettingsSection(
                engine: engine, hasKey: hasKey, chordConflict: chordConflict,
                isGlobalHotkey: system.isGlobalHotkey(),
                hasConnectedAgent: system.hasConnectedAgent()
            )
            .environment(pathPreview)
            VoiceCostSettingsSection(engine: engine, usage: system.usage())
                .environment(costPreview)
            // No picture shows these rows, thus no "Preview" mark.
            VoiceAndMicrophoneSettingsSection(
                engine: engine, macVoices: system.macVoices, naturalVoice: system.naturalVoice,
                microphone: microphone, microphoneMode: microphoneMode,
                showMicrophoneModes: system.showMicrophoneModes,
                readMicrophoneMode: { microphoneMode = system.microphoneMode() },
                models: system.models, lastRefusal: system.lastRefusal(),
                samples: system.samples
            ) {
                Task {
                    await system.requestMicrophone()
                    microphone = system.microphone()
                }
            }
            .environment(nil as SettingsPreviewModel?)
        }
        .onSettingsPageActive {
            microphone = system.microphone()
            microphoneMode = system.microphoneMode()
            chordConflict = system.hasChordConflict()
            Task { hasKey = await system.hasKey() }
        }
        // The search also knows the rows of the other engine.
        .onChange(of: window?.reveal, initial: true) { _, reveal in
            guard let reveal, VoiceSettingsPresentation.hiddenRows(engine).contains(reveal.row)
            else { return }
            window?.show(.voice, row: .voiceEngine)
        }
    }
}

private struct VoiceTalkSettingsSection: View {
    let engine: VoiceEngineKind
    let hasKey: Bool
    let chordConflict: Bool
    let isGlobalHotkey: Bool
    let hasConnectedAgent: Bool

    @AppStorage(VoicePreferences.shareTerminalTailKey) private var sharesTerminalTail = true
    @AppStorage(VoicePreferences.agentUpdatesKey) private var speaksAgentUpdates = true
    @AppStorage(VoicePreferences.keepsCompanionKey) private var keepsCompanion = false
    @AppStorage(MeetingPreferenceKeys.voiceAccess) private var meetings = MeetingVoiceAccess
        .defaultValue.rawValue

    var body: some View {
        let readsMeetings = meetings == MeetingVoiceAccess.on.rawValue
        SettingsSection(SettingsRowID.pushToTalk.info.section) {
            SettingsRow(
                .pushToTalk, text: VoiceSettingsPresentation.pushToTalk(isGlobal: isGlobalHotkey),
                control: { SettingsValueText("⌃⌥Space").rafuKeepsWidth() }, actions: {},
                below: {
                    if chordConflict {
                        SettingsWarningLine(text: VoiceSettingsPresentation.chordConflict)
                    }
                })
            SettingsSwitchRow(
                .speakUpdates, isOn: $speaksAgentUpdates,
                text: VoiceSettingsPresentation.speakUpdates(
                    speaksAgentUpdates, hasConnectedAgent: hasConnectedAgent))
            SettingsSwitchRow(
                .shareTerminalOutput, isOn: $sharesTerminalTail,
                text: VoiceSettingsPresentation.shareTerminalOutput(sharesTerminalTail))
            SettingsSwitchRow(
                .keepOrb, isOn: $keepsCompanion,
                text: VoiceSettingsPresentation.keepOrb(keepsCompanion))
            SettingsLinkRow(
                .voiceReadsMeetings, value: EnsembleSettingsPresentation.value(readsMeetings))
        } picture: {
            VoicePathPicture(
                settings: .init(
                    engine: engine, hasKey: hasKey, speaksUpdates: speaksAgentUpdates,
                    sharesTerminals: sharesTerminalTail, readsMeetings: readsMeetings,
                    keepsOrb: keepsCompanion))
        }
    }
}

private struct VoiceCostSettingsSection: View {
    let engine: VoiceEngineKind
    let usage: (meter: VoiceCostMeter, month: String)
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @AppStorage(VoicePreferences.monthlyCapKey) private var monthlyCap = Int(
        VoiceCostMeter.defaultCapDollars)

    var body: some View {
        let limit = VoiceSettingsPresentation.limit(monthlyCap)
        SettingsSection(SettingsRowID.monthlyLimit.info.section) {
            SettingsRow(
                .monthlyLimit, text: VoiceSettingsPresentation.monthlyLimit(limit, engine: engine),
                isSpokenByControl: true
            ) {
                VoiceLimitStepper(limit: limit, engine: engine) {
                    monthlyCap = $0
                    preview?.changed(.monthlyLimit)
                }
            }
            SettingsRow(.monthlyCost) {
                SettingsValueText(
                    VoiceCostDescription(meter: usage.meter, month: usage.month, limit: limit).line)
            }
        } picture: {
            VoiceCostPicture(
                meter: usage.meter, month: usage.month, limit: limit, engine: engine)
        }
    }
}

/// The limit in dollars, with one dollar for each step.
private struct VoiceLimitStepper: View {
    @Environment(\.rafuTheme) private var theme
    let limit: Int
    let engine: VoiceEngineKind
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 1) {
            step("Decrease the monthly limit", icon: "minus", to: limit - 1)
            Text("$\(limit)")
                .font(.rafu(12).monospacedDigit())
                .foregroundStyle(theme.palette.textPrimary)
                .rafuFrame(minWidth: 34)
            step("Increase the monthly limit", icon: "plus", to: limit + 1)
        }
        .padding(.horizontal, 2)
        .background(theme.palette.hover, in: .rect(cornerRadius: 7, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SettingsRowID.monthlyLimit.title)
        .accessibilityValue("$\(limit)")
        .accessibilityHint(
            SettingsRowSpeech.hint(
                marks: SettingsRowID.monthlyLimit.info.marks(),
                text: VoiceSettingsPresentation.monthlyLimit(limit, engine: engine), reason: nil)
        )
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(limit + 1)
            case .decrement: set(limit - 1)
            @unknown default: break
            }
        }
    }

    private func set(_ next: Int) {
        if VoicePreferences.capRange.contains(next) { change(next) }
    }

    private func step(_ name: String, icon: RafuGlyph, to next: Int) -> some View {
        let isPossible = VoicePreferences.capRange.contains(next)
        return RafuIconButton(name, icon: icon, tooltip: "$\(next)", size: 24, iconSize: 10) {
            set(next)
        }
        .disabled(!isPossible)
        .settingsPreviewed(isPossible ? .monthlyLimit : nil, value: .number(next))
    }
}

private struct VoiceAndMicrophoneSettingsSection: View {
    let engine: VoiceEngineKind
    let macVoices: VoiceMacVoices
    let naturalVoice: VoiceNaturalVoiceFiles
    let microphone: SystemMicrophoneAccess
    let microphoneMode: VoiceMicrophoneMode?
    let showMicrophoneModes: () -> Void
    let readMicrophoneMode: () -> Void
    let models: VoiceModelList
    let lastRefusal: VoiceRefusal?
    let samples: VoiceSamplePlayer
    let requestMicrophone: () -> Void

    /// Written only by a selection. No list and no refusal changes it.
    @AppStorage(VoicePreferences.liveModelKey) private var savedLiveModel = VoiceLiveModel.default
        .rawValue
    @AppStorage(VoicePreferences.voiceKey) private var voice = VoiceVoice.default.rawValue
    @AppStorage(VoicePreferences.backendKey) private var backend = VoiceBackendModel.default
        .rawValue
    @AppStorage(VoicePreferences.personalizationKey) private var personalization = false
    @AppStorage(VoicePreferences.debugTranscriptKey) private var keepsDebugTranscript = false
    @State private var isResetPresented = false
    @Environment(\.rafuTheme) private var theme

    private let profileStore = VoiceStyleProfileStore()

    var body: some View {
        SettingsSection(SettingsRowID.liveModel.info.section) {
            if engine == .gptLive {
                liveModelRow
                voiceRow
            } else {
                VoiceMacVoiceRow(voices: macVoices, natural: naturalVoice, samples: samples)
                VoiceNaturalVoiceRow(files: naturalVoice, samples: samples)
                VoiceSoundEffectsRow(files: naturalVoice)
                VoiceStopByVoiceRow()
            }
            SettingsRow(
                .voiceMicrophone, text: VoiceSettingsPresentation.microphone(microphone),
                control: {
                    SettingsMarkView(
                        mark: PermissionGuidePolicy.microphonePresentation(for: microphone).mark)
                    MicrophoneNextStep(access: microphone, request: requestMicrophone)
                },
                actions: {
                    RafuIconButton(
                        "Show Microphone in Permissions", icon: "chevron.right",
                        tooltip: "Show in Permissions", size: 24, iconSize: 11
                    ) {
                        SettingsPaneRouter.shared.request(
                            .permissions, row: .microphonePermission)
                    }
                },
                below: {
                    if microphone == .allowed, let microphoneMode {
                        VoiceMicrophoneModeLine(mode: microphoneMode, change: showMicrophoneModes)
                            // macOS changed it in a panel of its own.
                            .onHover { _ in readMicrophoneMode() }
                    }
                })
            SettingsAdvanced([.backendModel, .personalization, .debugTranscript]) {
                SettingsRow(
                    .backendModel, text: VoiceSettingsPresentation.backendModel(engine)
                ) {
                    if let model = VoiceSettingsPresentation.fixedBackend(engine) {
                        SettingsValueText(model)
                    } else {
                        SettingsNameMenu(
                            title: SettingsRowID.backendModel.title,
                            items: VoiceBackendModel.allCases.map {
                                .init(raw: $0.rawValue, title: $0.title)
                            }, selection: backend,
                            hint: VoiceSettingsPresentation.backendModel(engine)
                        ) { backend = $0 }
                    }
                }
                SettingsSwitchRow(
                    .personalization, isOn: $personalization,
                    text: VoiceSettingsPresentation.personalization(personalization)
                ) {
                    RafuIconButton(
                        "View the voice profile", icon: "eye", tooltip: "View the profile",
                        size: 24, iconSize: 12, action: showProfile)
                    Button("Reset…") { isResetPresented = true }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                }
                SettingsSwitchRow(
                    .debugTranscript, isOn: $keepsDebugTranscript,
                    text: VoiceSettingsPresentation.debugTranscript(keepsDebugTranscript)
                ) {
                    RafuIconButton(
                        "Show the debug transcripts in Finder", icon: "folder",
                        tooltip: "Show in Finder: \(VoiceDebugTranscript.displayPath())", size: 24,
                        iconSize: 12, action: showTranscriptFolder)
                }
            }
        }
        .sheet(isPresented: $isResetPresented) {
            RafuConfirmPopup(
                title: "Reset the voice profile?",
                message: "Rafu deletes the local voice profile. This cannot be undone.",
                actions: [
                    .init("Reset Profile", isDestructive: true) {
                        try? profileStore.reset()
                        isResetPresented = false
                    }
                ]
            ) {
                isResetPresented = false
            }
        }
    }

    private var liveModelRow: some View {
        let liveModel = VoicePreferences.liveModel(saved: savedLiveModel)
        return SettingsRow(
            .liveModel,
            text: VoiceSettingsPresentation.liveModel(
                liveModel, isNew: models.isFromOpenAI && models.models.contains(liveModel)),
            control: {
                SettingsNameMenu(
                    title: SettingsRowID.liveModel.title,
                    items: models.models.map {
                        .init(raw: $0.rawValue, title: $0.title)
                    },
                    selection: savedLiveModel, otherTitle: liveModel.title,
                    hint: "Applies to the next voice session."
                ) { savedLiveModel = $0 }
            },
            actions: { VoiceModelCheckButton(models: models) },
            below: {
                Text(VoiceSettingsPresentation.liveModelList(models))
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(
                    VoiceSettingsPresentation.liveModelWarnings(
                        saved: savedLiveModel, voice: VoicePreferences.voice(saved: voice),
                        refusal: lastRefusal,
                        listed: models.isFromOpenAI ? models.models : nil),
                    id: \.self
                ) { SettingsWarningLine(text: $0) }
            })
    }

    private var voiceRow: some View {
        let selectedVoice = VoicePreferences.voice(saved: voice)
        let hasSample = samples.hasSample(selectedVoice)
        return SettingsRow(
            .voice, text: hasSample ? VoiceSettingsPresentation.voiceSample : nil,
            control: {
                SettingsNameMenu(
                    title: SettingsRowID.voice.title,
                    items: VoiceVoice.allCases.map { .init(raw: $0.rawValue, title: $0.title) },
                    selection: selectedVoice.rawValue,
                    hint: "Applies to the next voice session."
                ) {
                    voice = $0
                    samples.selected(VoicePreferences.voice(saved: $0))
                }
            },
            actions: {
                if hasSample {
                    VoiceSampleButton(
                        samples: samples, isPlaying: samples.playing == selectedVoice
                    ) { samples.toggle(selectedVoice) }
                }
            })
    }

    /// Opens the transcript folder, or the nearest folder above it that
    /// exists (before the first transcript).
    private func showTranscriptFolder() {
        let folder = VoiceDebugTranscript.defaultDirectory()
        let app = folder.deletingLastPathComponent()
        let candidates = [folder, app, app.deletingLastPathComponent()]
        let target =
            candidates.first { FileManager.default.fileExists(atPath: $0.path) } ?? candidates[2]
        NSWorkspace.shared.open(target)
    }

    private func showProfile() {
        let message: String
        if let profile = profileStore.load(), let data = try? profile.encoded() {
            message = String(decoding: data, as: UTF8.self)
        } else {
            message = "No profile yet."
        }
        RafuPopupPresenter.presentMessage(kind: .info, title: "Voice Profile", message: message)
    }
}

/// The one button that helps in this state. macOS lists an app under
/// Privacy ▸ Microphone only after the app asks, so "Open System Settings"
/// cannot help before the first request.
struct MicrophoneNextStep: View {
    let access: SystemMicrophoneAccess
    let request: () -> Void

    var body: some View {
        switch access {
        case .allowed: EmptyView()
        case .notAsked:
            Button("Ask macOS", action: request)
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        case .denied:
            Button("Open System Settings") {
                NSWorkspace.shared.open(SystemPermissionAnchor.microphone.settingsURL)
            }
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        }
    }
}

nonisolated extension PermissionStatusPresentation {
    /// The state as a mark: an icon and words.
    var mark: SettingsMark {
        SettingsMark(
            text: word, symbol: symbolName,
            tone: tone == .positive ? .good : tone == .warning ? .risk : .quiet)
    }
}

/// The one sentence of each row, for each state.
nonisolated enum VoiceSettingsPresentation {
    static let needsKey =
        "Voice needs an OpenAI key, with each engine. Add one in Providers & keys."

    static let engine = "Both need the internet and an OpenAI key."

    /// The rows that the page does not show with this engine.
    static func hiddenRows(_ engine: VoiceEngineKind) -> Set<SettingsRowID> {
        switch engine {
        case .gptLive:
            [
                .localHearing, .speechFiles, .macVoice, .naturalVoice, .soundEffects, .stopByVoice,
            ]
        case .local: [.liveModel, .voice]
        }
    }

    /// - Parameter hasNemotron: another recognition is selected and installed.
    static func speechFiles(
        _ state: VoiceSpeechFiles.State, hasNemotron: Bool = false
    ) -> String {
        switch state {
        case .checking: "Rafu looks for the files…"
        case .installed: "macOS has the files. Rafu hears you on this Mac."
        case .missing where hasNemotron, .failed where hasNemotron:
            "Without the files, Rafu hears you only with Nemotron English."
        case .missing, .failed: "Rafu cannot hear you before macOS downloads the files."
        case .downloading(let part): "macOS downloads the files: \(Int(part * 100))%"
        case .systemDownloads: "macOS downloads the files now."
        case .unsupported: "macOS cannot recognize English speech on this Mac."
        }
    }

    static let speechFilesFailed =
        "The download did not finish. Check your internet connection, then try again."

    static let macVoice =
        "Better voices come from System Settings ▸ Accessibility ▸ Spoken Content."

    static let naturalVoiceSpeaks = "Supertonic 3 makes this voice on this Mac."

    static let stopByVoice = "Needs echo removal. The key and a click always stop Rafu."

    static func pushToTalk(isGlobal: Bool) -> String {
        "Hold to talk, \(isGlobal ? "in any app" : "while Rafu is in front"). Or click the orb to keep the microphone open."
    }

    static let chordConflict =
        "macOS uses ⌃⌥Space to switch input sources on this Mac. Use ⌃⌥⇧Space (Start Listening), or turn off that shortcut in Keyboard Shortcuts ▸ Input Sources."

    static func speakUpdates(_ isOn: Bool, hasConnectedAgent: Bool) -> String {
        guard isOn else { return "Rafu does not speak about agents." }
        let sentence = "One short sentence. Rafu waits while you talk."
        return hasConnectedAgent
            ? sentence
            : sentence
                + " Connect each agent in its Setup in the Agents pane. Without its activity hooks, Rafu cannot tell when an agent is done."
    }

    static func shareTerminalOutput(_ isOn: Bool) -> String {
        isOn
            ? "40 lines of each terminal, only in an Ensemble set to Allow."
            : "Voice cannot see what a terminal shows."
    }

    static func keepOrb(_ isOn: Bool) -> String {
        isOn
            ? "Small and still, in a corner of each window."
            : "It shows only while a voice session is open."
    }

    static func limit(_ stored: Int) -> Int {
        min(VoicePreferences.capRange.upperBound, max(VoicePreferences.capRange.lowerBound, stored))
    }

    static func monthlyLimit(_ limit: Int, engine: VoiceEngineKind = .gptLive) -> String {
        switch engine {
        case .gptLive:
            "About \(VoiceCostDescription.minutes(limit)) minutes of open session each month."
        case .local: "One limit for both engines. It counts the text of each request."
        }
    }

    static func microphone(_ access: SystemMicrophoneAccess) -> String {
        switch access {
        case .allowed: "Rafu uses it only while you talk or record."
        case .notAsked: "Rafu also asks the first time you talk."
        case .denied: "Turn it on in System Settings."
        }
    }

    /// Only the models that Rafu knows have a description. `isNew`: the model is
    /// in the list of OpenAI.
    static func liveModel(_ model: VoiceLiveModel, isNew: Bool = false) -> String {
        switch model {
        case .live12: "Better with instructions, noise and more than one speaker."
        case .live11: "More accurate words. One steady voice and accent."
        case .live1: "The first model. OpenAI stops it on June 1, 2027."
        default:
            "\(model.rawValue). \(isNew ? "New from OpenAI. " : "")Rafu has not tried it."
        }
    }

    /// Where the list in the menu comes from.
    @MainActor
    static func liveModelList(_ list: VoiceModelList) -> String {
        if list.isChecking { return "Rafu asks OpenAI for its list…" }
        let day = list.record?.date.formatted(date: .abbreviated, time: .omitted) ?? ""
        if let failure = list.failure {
            return "Rafu could not check the list: \(failure.reason). "
                + (list.isFromOpenAI
                    ? "It shows the list from \(day)." : "It shows the models that it knows.")
        }
        guard list.record != nil else {
            return
                "These are the models that Rafu knows. The next voice session, or the refresh button, gets the list of OpenAI."
        }
        guard list.isFromOpenAI else {
            return "OpenAI's list has no live models. Rafu shows the ones it knows."
        }
        return "OpenAI's list from \(day)." + (list.isOld ? " Check for new models." : "")
    }

    static let voiceSample = "It speaks when you select it. The recording is AI-generated."

    /// The tooltip of the button that cannot play now.
    static func sampleBlock(_ block: VoiceSampleBlock) -> String {
        switch block {
        case .voiceSession: "Not while a voice session is open"
        case .meeting: "Not while a meeting records"
        }
    }

    /// The warnings below the row. A refusal shows only while the refused model
    /// and voice are still the selected ones. `listed` is the list of OpenAI,
    /// `nil` when there is none.
    static func liveModelWarnings(
        saved: String, voice: VoiceVoice, refusal: VoiceRefusal?, listed: [VoiceLiveModel]?
    ) -> [String] {
        let model = VoicePreferences.liveModel(saved: saved)
        var warnings: [String] = []
        if let name = VoicePreferences.unknownLiveModelName(saved: saved) {
            warnings.append(liveModelUnknown(name))
        }
        if let listed, !listed.contains(model) { warnings.append(liveModelRemoved) }
        if let refusal, refusal.voice == voice, refusal.model == model {
            warnings.append(liveModelRefused(refusal))
        }
        return warnings
    }

    static let liveModelRemoved = "OpenAI no longer lists this model. Select another one."

    static func liveModelRefused(_ refusal: VoiceRefusal) -> String {
        "OpenAI refused the last voice session with \(refusal.model.title) and the voice \(refusal.voice.title) (\(refusal.code)). Select another model or voice. Rafu did not change the model."
    }

    static func liveModelUnknown(_ name: String) -> String {
        "This version of Rafu does not know the saved model “\(name)”. Rafu uses \(VoiceLiveModel.default.title) until you select a model."
    }

    static func backendModel(_ engine: VoiceEngineKind) -> String {
        "It reads the Ensemble and calls the tools of Rafu."
            + (fixedBackend(engine) == nil ? "" : " Speech on this Mac uses only this model.")
    }

    /// The model of an engine that offers no choice.
    static func fixedBackend(_ engine: VoiceEngineKind) -> String? {
        let models = Set(VoiceBackendModel.allCases.map(engine.backend))
        guard models.count == 1, let model = models.first else { return nil }
        return model.title.replacing(" (default)", with: "")
    }

    /// The profile has no effect yet: learning comes later.
    static func personalization(_ isOn: Bool) -> String {
        isOn
            ? "A small profile, on this Mac only. Rafu does not learn yet."
            : "No effect yet: learning arrives in a later version."
    }

    static func debugTranscript(_ isOn: Bool) -> String {
        isOn
            ? "What you say, what Rafu says and each tool call, in a file on this Mac."
            : "Rafu writes no file."
    }
}
