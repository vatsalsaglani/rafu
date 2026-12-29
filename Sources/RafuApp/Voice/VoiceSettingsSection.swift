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
    var hasChordConflict: () -> Bool
    var isGlobalHotkey: () -> Bool
    var hasConnectedAgent: () -> Bool
    var usage: () -> (meter: VoiceCostMeter, month: String)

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
        hasChordConflict: { VoiceHotkeyConflict.isActive() },
        isGlobalHotkey: { VoiceHotkey.shared.isGlobal },
        hasConnectedAgent: { !AgentActivityStore.shared.connectedProviders.isEmpty },
        usage: {
            let costs = VoiceSession.shared.costStore
            return (costs.meter, costs.month)
        })
}

/// The sections of Settings ▸ Voice. Every value here is a plain preference;
/// the OpenAI key stays in Settings ▸ Providers & keys and the Keychain.
struct VoiceSettingsSection: View {
    let system: VoiceSettingsSystem
    @State private var pathPreview: SettingsPreviewModel
    @State private var costPreview: SettingsPreviewModel
    @State private var hasKey = true
    @State private var microphone = SystemMicrophoneAccess.notAsked
    @State private var chordConflict = false

    init(
        system: VoiceSettingsSystem, pathPreview: SettingsPreviewModel,
        costPreview: SettingsPreviewModel
    ) {
        self.system = system
        _pathPreview = State(initialValue: pathPreview)
        _costPreview = State(initialValue: costPreview)
    }

    var body: some View {
        Group {
            if !hasKey {
                SettingsStateBox(
                    .needsKey, text: VoiceSettingsPresentation.needsKey,
                    button: .init("Add a Key") { SettingsPaneRouter.shared.request(.providers) })
            }
            VoiceTalkSettingsSection(
                hasKey: hasKey, chordConflict: chordConflict,
                isGlobalHotkey: system.isGlobalHotkey(),
                hasConnectedAgent: system.hasConnectedAgent()
            )
            .environment(pathPreview)
            VoiceCostSettingsSection(usage: system.usage())
                .environment(costPreview)
            // No picture shows these rows, thus no "Preview" mark.
            VoiceAndMicrophoneSettingsSection(microphone: microphone) {
                Task {
                    await system.requestMicrophone()
                    microphone = system.microphone()
                }
            }
            .environment(nil as SettingsPreviewModel?)
        }
        .onSettingsPageActive {
            microphone = system.microphone()
            chordConflict = system.hasChordConflict()
            Task { hasKey = await system.hasKey() }
        }
    }
}

private struct VoiceTalkSettingsSection: View {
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
                    hasKey: hasKey, speaksUpdates: speaksAgentUpdates,
                    sharesTerminals: sharesTerminalTail, readsMeetings: readsMeetings,
                    keepsOrb: keepsCompanion))
        }
    }
}

private struct VoiceCostSettingsSection: View {
    let usage: (meter: VoiceCostMeter, month: String)
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @AppStorage(VoicePreferences.monthlyCapKey) private var monthlyCap = Int(
        VoiceCostMeter.defaultCapDollars)

    var body: some View {
        let limit = VoiceSettingsPresentation.limit(monthlyCap)
        SettingsSection(SettingsRowID.monthlyLimit.info.section) {
            SettingsRow(
                .monthlyLimit, text: VoiceSettingsPresentation.monthlyLimit(limit),
                isSpokenByControl: true
            ) {
                VoiceLimitStepper(limit: limit) {
                    monthlyCap = $0
                    preview?.changed(.monthlyLimit)
                }
            }
            SettingsRow(.monthlyCost) {
                SettingsValueText(
                    VoiceCostDescription(meter: usage.meter, month: usage.month, limit: limit).line)
            }
        } picture: {
            VoiceCostPicture(meter: usage.meter, month: usage.month, limit: limit)
        }
    }
}

/// The limit in dollars, with one dollar for each step.
private struct VoiceLimitStepper: View {
    @Environment(\.rafuTheme) private var theme
    let limit: Int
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
                text: VoiceSettingsPresentation.monthlyLimit(limit), reason: nil)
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
    let microphone: SystemMicrophoneAccess
    let requestMicrophone: () -> Void

    @AppStorage(VoicePreferences.voiceKey) private var voice = VoiceVoice.default.rawValue
    @AppStorage(VoicePreferences.backendKey) private var backend = VoiceBackendModel.default
        .rawValue
    @AppStorage(VoicePreferences.personalizationKey) private var personalization = false
    @AppStorage(VoicePreferences.debugTranscriptKey) private var keepsDebugTranscript = false
    @State private var isResetPresented = false

    private let profileStore = VoiceStyleProfileStore()

    var body: some View {
        SettingsSection(SettingsRowID.voice.info.section) {
            SettingsRow(.voice) {
                SettingsNameMenu(
                    title: SettingsRowID.voice.title,
                    items: VoiceVoice.allCases.map { .init(raw: $0.rawValue, title: $0.title) },
                    selection: voice, hint: "Applies to the next voice session."
                ) { voice = $0 }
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
                })
            SettingsAdvanced([.backendModel, .personalization, .debugTranscript]) {
                SettingsRow(.backendModel, text: VoiceSettingsPresentation.backendModel) {
                    SettingsNameMenu(
                        title: SettingsRowID.backendModel.title,
                        items: VoiceBackendModel.allCases.map {
                            .init(raw: $0.rawValue, title: $0.title)
                        }, selection: backend, hint: VoiceSettingsPresentation.backendModel
                    ) { backend = $0 }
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
    static let needsKey = "Voice uses OpenAI GPT-Live. Add an OpenAI key in Providers & keys."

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

    static func monthlyLimit(_ limit: Int) -> String {
        "About \(VoiceCostDescription.minutes(limit)) minutes of open session each month."
    }

    static func microphone(_ access: SystemMicrophoneAccess) -> String {
        switch access {
        case .allowed: "Rafu uses it only while you talk or record."
        case .notAsked: "Rafu also asks the first time you talk."
        case .denied: "Turn it on in System Settings."
        }
    }

    static let backendModel = "It reads the Ensemble and calls the tools of Rafu."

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
