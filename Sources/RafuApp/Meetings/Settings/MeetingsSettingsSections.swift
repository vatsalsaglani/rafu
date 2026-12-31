import RafuCore
import SwiftUI

/// Settings ▸ Meetings (the `settingsView` hook): the page with the picture.
struct MeetingsSettingsSections: View {
    let feature: MeetingsFeature

    var body: some View {
        if feature.availability.isAvailable {
            MeetingsAvailableSettingsPage(
                model: MeetingsSettingsModel(
                    installer: feature.modelInstaller, textEngines: feature.textEngines,
                    speakerEngines: feature.speakerEngines), system: .live(feature))
        } else {
            MeetingsNotAvailableSettingsPage()
        }
    }
}

/// The page on a Mac that cannot run Meetings.
struct MeetingsNotAvailableSettingsPage: View {
    var body: some View {
        SettingsPage(.meetings) {
            SettingsStateBox(
                .notAvailable,
                text:
                    "Meetings needs macOS 26 or later. The settings show when Meetings can run.")
        }
    }
}

/// What the page reads and does besides the stored settings. Tests and
/// pictures give invented answers.
struct MeetingsSettingsSystem {
    /// False while a recording or a processing job runs.
    var canRemoveModels: () -> Bool
    /// A voice session listens with Nemotron English.
    var isNemotronInVoice: () -> Bool = { false }
    var canExportDiagnostics: () -> Bool
    var exportDiagnostics: () -> Void
    var microphone: () -> SystemMicrophoneAccess
    /// macOS shows its question. Only a click calls it.
    var requestMicrophone: () async -> Void

    static func live(_ feature: MeetingsFeature) -> MeetingsSettingsSystem {
        let voice = VoiceSettingsSystem.live
        return MeetingsSettingsSystem(
            canRemoveModels: {
                !feature.session.isRecordingOrPaused && feature.session.processing.isEmpty
            },
            isNemotronInVoice: {
                VoiceSession.shared.hasOpenSession && VoiceNemotronFiles.shared.isInUse
            },
            canExportDiagnostics: { feature.canExportDiagnostics },
            exportDiagnostics: { feature.exportDiagnostics() },
            microphone: voice.microphone, requestMicrophone: voice.requestMicrophone)
    }
}

struct MeetingsAvailableSettingsPage: View {
    let system: MeetingsSettingsSystem
    @State private var model: MeetingsSettingsModel
    @State private var preview: SettingsPreviewModel
    @State private var microphone = SystemMicrophoneAccess.notAsked
    @AppStorage(MeetingAutoSummaryPreference.key) private var autoSummary = true

    init(
        model: MeetingsSettingsModel, system: MeetingsSettingsSystem,
        preview: SettingsPreviewModel = SettingsPreviewModel()
    ) {
        self.system = system
        _model = State(initialValue: model)
        _preview = State(initialValue: preview)
    }

    /// Writes the value and tells the picture which row changed.
    private func binding<Value>(
        _ keyPath: ReferenceWritableKeyPath<MeetingsSettingsModel, Value>
    ) -> Binding<Value> {
        Binding(get: { model[keyPath: keyPath] }, set: { model[keyPath: keyPath] = $0 })
    }

    var body: some View {
        SettingsPage(.meetings) {
            if let text = model.neededDownload {
                SettingsStateBox(
                    .needsDownload, text: text,
                    button: .init("Show the Models") {
                        SettingsPaneRouter.shared.request(.meetings, row: .meetingModels)
                    })
            }
            enginesSection
            MeetingModelsSettingsSection(
                model: model, canRemove: system.canRemoveModels(),
                isNemotronInVoice: system.isNemotronInVoice())
            recordingSection
            leavesSection
            helpSection
        } picture: {
            MeetingTimelinePicture(settings: model.pictured(writesSummary: autoSummary))
        }
        .environment(preview)
        .task { await model.run() }
        .onSettingsPageActive {
            microphone = system.microphone()
            Task { await model.refreshDevices() }
        }
    }

    // MARK: Sections

    private var enginesSection: some View {
        SettingsSection(SettingsRowID.textEngine.info.section) {
            SettingsRow(
                .textEngine, text: model.textEngineText,
                moreMarks: model.textEngineNeedsDownload ? [.needsDownload] : []
            ) {
                SettingsNameMenu(
                    title: SettingsRowID.textEngine.title,
                    items: MeetingTextEngineID.allCases.map {
                        .init(
                            raw: $0.rawValue, title: MeetingsSettingsPresentation.textEngineName($0)
                        )
                    }, selection: model.textEngine.rawValue, hint: model.textEngineText ?? ""
                ) { raw in
                    guard let engine = MeetingTextEngineID(rawValue: raw) else { return }
                    model.textEngine = engine
                    preview.changed(.textEngine)
                }
            }
            SettingsRow(
                .speakerEngine, text: model.speakerEngineText,
                moreMarks: model.speakerEngineNeedsDownload ? [.needsDownload] : []
            ) {
                SettingsNameMenu(
                    title: SettingsRowID.speakerEngine.title,
                    items: MeetingSpeakerEngineID.allCases.map {
                        .init(
                            raw: $0.rawValue,
                            title: MeetingsSettingsPresentation.speakerEngineName($0))
                    }, selection: model.speakerEngine.rawValue, hint: model.speakerEngineText ?? ""
                ) { raw in
                    guard let engine = MeetingSpeakerEngineID(rawValue: raw) else { return }
                    model.speakerEngine = engine
                    preview.changed(.speakerEngine)
                }
            }
        }
    }

    private var recordingSection: some View {
        let line = model.microphoneLine
        return SettingsSection(SettingsRowID.meetingMicrophone.info.section) {
            SettingsRow(
                .meetingMicrophone, text: line.text,
                control: {
                    SettingsNameMenu(
                        title: SettingsRowID.meetingMicrophone.title,
                        items: model.microphoneItems, selection: model.microphone.storageValue,
                        hint: line.text
                    ) {
                        model.microphone = MeetingMicrophoneChoice.resolve(stored: $0)
                        preview.changed(.meetingMicrophone)
                    }
                },
                actions: {
                    RafuIconButton(
                        "Refresh the list of microphones", icon: "arrow.clockwise",
                        tooltip: "Read the list of microphones again", size: 24, iconSize: 12
                    ) { Task { await model.refreshDevices() } }
                },
                below: {
                    if let warning = line.warning {
                        SettingsWarningLine(symbol: "headphones", text: warning)
                    }
                })
            SettingsChoiceRow(
                .keepAudio,
                choices: MeetingAudioRetention.allCases.map {
                    CustomizeSegment(
                        id: $0.rawValue, title: MeetingsSettingsPresentation.title(for: $0))
                }, selection: model.audioRetention.rawValue,
                text: MeetingsSettingsPresentation.keepAudio(model.audioRetention)
            ) { raw in
                if let choice = MeetingAudioRetention(rawValue: raw) {
                    model.audioRetention = choice
                }
            }
            SettingsLinkRow(
                .microphonePermission, title: "Microphone and call audio",
                value: PermissionGuidePolicy.microphonePresentation(for: microphone).word
            ) {
                MicrophoneNextStep(access: microphone) {
                    Task {
                        await system.requestMicrophone()
                        microphone = system.microphone()
                    }
                }
            }
        }
    }

    private var leavesSection: some View {
        SettingsSection(SettingsRowID.meetingSummary.info.section) {
            SettingsSwitchRow(
                .meetingSummary, isOn: $autoSummary,
                text: MeetingsSettingsPresentation.summary(autoSummary))
            SettingsSwitchRow(
                .agentsReadMeetings, isOn: binding(\.agentAccessOn),
                text: MeetingsSettingsPresentation.agentsRead(model.agentAccessOn))
            SettingsSwitchRow(
                .voiceReadsMeetings, isOn: binding(\.voiceAccessOn),
                text: MeetingsSettingsPresentation.voiceReads(model.voiceAccessOn))
        }
    }

    private var helpSection: some View {
        SettingsSection(SettingsRowID.meetingDiagnostics.info.section) {
            SettingsAdvanced([.meetingDiagnostics]) {
                SettingsRow(.meetingDiagnostics, text: MeetingsSettingsPresentation.diagnostics) {
                    Button("Export…", action: system.exportDiagnostics)
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .disabled(!system.canExportDiagnostics())
                        .accessibilityLabel("Export the meeting diagnostics")
                }
            }
        }
    }
}

/// The four models, with the confirmation before Remove.
private struct MeetingModelsSettingsSection: View {
    @Environment(\.rafuTheme) private var theme
    let model: MeetingsSettingsModel
    let canRemove: Bool
    let isNemotronInVoice: Bool

    var body: some View {
        SettingsSection(SettingsRowID.meetingModels.info.section) {
            SettingsRow(
                .meetingModels, text: MeetingsSettingsPresentation.models(canRemove: canRemove),
                // A download sends nothing of the user, thus no mark.
                leavesNow: false,
                control: {}, actions: {},
                below: {
                    VStack(spacing: 0) {
                        ForEach(MeetingModelID.allCases, id: \.self) { id in
                            if id != MeetingModelID.allCases.first {
                                theme.palette.borderSubtle.frame(height: 1)
                            }
                            MeetingModelSettingsRow(
                                model: id, settings: model,
                                removeBlock: MeetingsSettingsPresentation.removeBlock(
                                    id, canRemove: canRemove, isNemotronInVoice: isNemotronInVoice))
                        }
                        if let failure = model.removalFailure {
                            SettingsWarningLine(text: failure).padding(.top, 4)
                        }
                    }
                    .padding(.leading, 8)
                })
        }
        .sheet(
            isPresented: Binding(
                get: { model.pendingRemoval != nil },
                set: { if !$0 { model.pendingRemoval = nil } })
        ) {
            if let pending = model.pendingRemoval {
                RafuConfirmPopup(
                    title: "Remove the model?",
                    message: MeetingsSettingsPresentation.removeConfirmation(for: pending),
                    actions: [
                        .init("Remove", isDestructive: true) {
                            model.confirmRemoval(of: pending)
                        }
                    ]
                ) {
                    model.pendingRemoval = nil
                }
            }
        }
    }
}
