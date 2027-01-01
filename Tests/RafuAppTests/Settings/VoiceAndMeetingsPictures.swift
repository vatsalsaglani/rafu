import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run, as `SettingsPictures`: the states of the Voice and the
/// Meetings page for the pictures beside the design. Invented values only: no
/// key, no meeting and no microphone of the user.
@Suite("Pictures of the Voice and Meetings pages", .serialized)
@MainActor
struct VoiceAndMeetingsPictures {
    private static let widths: [(String, CGFloat)] = [("", 900), ("-narrow", 640)]

    @Test("Draws the Voice page", .enabled(if: SettingsPictures.isOn))
    func voice() async throws {
        _ = SettingsPictures()
        try await drawVoice("voice-default")
        try await drawVoice("voice-engine-gpt-live", height: 1_180)
        for (name, files) in [
            ("installed", VoiceSpeechFiles.State.installed), ("missing", .missing),
            ("downloading", .downloading(0.42)), ("failed", .failed),
        ] {
            try await drawVoice(
                "voice-engine-local-\(name)", height: name == "installed" ? 1_340 : 1_180,
                showsAdvanced: name == "installed",
                textCost: 0.25, files: files
            ) { _, _, stored in
                stored.set("local", forKey: VoicePreferences.engineKey)
                stored.set("ava", forKey: VoicePreferences.localVoiceIDKey)
            }
        }
        try await drawVoice("voice-engine-old-macos", height: 1_180, isLocalSupported: false) {
            _, _, stored in
            stored.set("local", forKey: VoicePreferences.engineKey)
        }
        try await drawVoice("voice-no-key", hasKey: false, hasAgent: false, conflict: true)
        try await drawVoice("voice-hover-share") { path, _, _ in
            path.hover(.shareTerminalOutput, value: .flag(false), isInside: true)
        }
        try await drawVoice("voice-hover-limit") { _, cost, _ in
            cost.hover(.monthlyLimit, value: .number(1), isInside: true)
        }
        try await drawVoice("voice-live12") { _, _, stored in
            stored.set("gpt-live-1.2", forKey: VoicePreferences.liveModelKey)
        }
        try await drawVoice(
            "voice-refused", refusal: VoiceRefusal(model: .live12, voice: .marin, code: "forbidden")
        ) { _, _, stored in
            stored.set("gpt-live-1.2", forKey: VoicePreferences.liveModelKey)
        }
        try await drawVoice("voice-unknown-model") { _, _, stored in
            stored.set("live-model-x", forKey: VoicePreferences.liveModelKey)
        }
        let new = [VoiceLiveModel(rawValue: "gpt-live-1.3")!] + VoiceLiveModel.known
        try await drawVoice("voice-list-new", answer: .success(new)) { _, _, stored in
            stored.set("gpt-live-1.3", forKey: VoicePreferences.liveModelKey)
        }
        try await drawVoice("voice-list-removed", answer: .success([.live12])) { _, _, stored in
            stored.set("gpt-live-1.1", forKey: VoicePreferences.liveModelKey)
        }
        try await drawVoice("voice-list-empty", answer: .success([]))
        try await drawVoice("voice-list-loading", isChecking: true)
        try await drawVoice("voice-list-failed", answer: .failure(.noNetwork))
        try await drawVoice("voice-sample-playing", samplePlays: .yaz) { _, _, stored in
            stored.set("yaz", forKey: VoicePreferences.voiceKey)
        }
        try await drawVoice("voice-sample-blocked", sampleBlock: .meeting)
        try await drawVoice("voice-sample-missing", hasSamples: false)
        try await drawVoice("voice-all", microphone: .denied, showsAdvanced: true) { _, _, stored in
            stored.set("on", forKey: MeetingPreferenceKeys.voiceAccess)
            stored.set(true, forKey: VoicePreferences.keepsCompanionKey)
            stored.set(true, forKey: VoicePreferences.debugTranscriptKey)
        }
    }

    /// The natural voice. Before: a voice of macOS and no files.
    @Test("Draws the natural voice", .enabled(if: SettingsPictures.isOn))
    func naturalVoice() async throws {
        _ = SettingsPictures()
        for (name, natural, saved) in [
            ("missing", VoiceNaturalVoiceFiles.State.notInstalled, ""),
            ("downloading", .downloading(0.43), ""), ("preparing", .preparing, "supertonic3:F1"),
            ("installed", .installed, "supertonic3:F1"), ("failed", .failed(.downloadFailed), ""),
        ] {
            try await drawVoice(
                "voice-natural-\(name)", height: 1_340, textCost: 0.25, natural: natural
            ) { _, _, stored in
                stored.set("local", forKey: VoicePreferences.engineKey)
                stored.set(saved, forKey: VoicePreferences.localVoiceIDKey)
            }
        }
        for (name, showsAll) in [("licence", false), ("licence-full", true)] {
            try await SettingsPictures.drawView(
                "voice-natural-\(name)", width: 560, height: 560
            ) {
                VoiceNaturalVoiceLicencePopup(agree: {}, close: {}, showsAll: showsAll)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        try await SettingsPictures.drawView("voice-natural-menu", width: 300, height: 440) {
            NaturalMenuList()
        }
    }

    /// The recognition. Before: the page has no such row.
    @Test("Draws the recognition", .enabled(if: SettingsPictures.isOn))
    func recognition() async throws {
        _ = SettingsPictures()
        let installed = MeetingModelInstallState.installed(revision: "test")
        for (name, choice, state, files, health) in [
            ("automatic", "automatic", nil, VoiceSpeechFiles.State.installed, nil),
            ("missing", "nemotron", nil, .installed, nil),
            ("downloading", "nemotron", .downloading(fraction: 0.43), .installed, nil),
            ("checking", "nemotron", .verifying, .installed, nil),
            ("failed", "nemotron", .failed(.downloadFailed), .installed, nil),
            ("installed", "nemotron", installed, .installed, nil),
            ("preparing", "nemotron", installed, .installed, .preparing),
            ("stopped", "nemotron", installed, .installed, .stopped),
            ("alone", "nemotron", installed, .missing, nil),
            ("apple", "apple", nil, .installed, nil),
        ]
            as [(
                String, String, MeetingModelInstallState?, VoiceSpeechFiles.State,
                VoiceWorkerSession.Health?
            )]
        {
            try await drawVoice(
                "voice-ears-\(name)", height: 900, files: files, nemotron: state,
                hearingHealth: health
            ) { _, _, stored in
                stored.set("local", forKey: VoicePreferences.engineKey)
                stored.set(choice, forKey: VoicePreferences.localHearingKey)
            }
        }
    }

    /// The card, and the same words in the timeline.
    @Test("Draws the hint about another voice", .enabled(if: SettingsPictures.isOn))
    func otherVoice() async throws {
        _ = SettingsPictures()
        let rig = LocalEngineRig()
        try await rig.openLatched()
        for _ in 0..<3 {
            rig.engine.emit(.hearingFacts(VoiceHearingFacts(decision: .quietSound)))
        }
        try await until("hint") { rig.voice.hint != nil }
        try await SettingsPictures.drawView("voice-other-voice-hint", width: 720, height: 430) {
            OtherVoicePicture(session: rig.voice)
        }
        await rig.voice.close()
        for (name, mode) in [
            ("mode", VoiceMicrophoneMode.standard), ("mode-isolation", .voiceIsolation),
        ] {
            try await drawVoice(
                "voice-other-voice-\(name)", height: 1_340, microphone: .allowed,
                microphoneMode: mode
            ) { _, _, stored in
                stored.set("local", forKey: VoicePreferences.engineKey)
            }
        }
    }

    @Test("Draws the Meetings page", .enabled(if: SettingsPictures.isOn))
    func meetings() async throws {
        _ = SettingsPictures()
        try await drawMeetings("meet-default", ready: false)
        try await drawMeetings("meet-ready", ready: true)
        try await drawMeetings("meet-hover-days", ready: true) { preview, _, _ in
            preview.hover(.keepAudio, value: .choice("days30"), isInside: true)
        }
        try await drawMeetings("meet-hover-agents", ready: true) { preview, _, _ in
            preview.hover(.agentsReadMeetings, value: .flag(true), isInside: true)
        }
        try await drawMeetings("meet-all", ready: true, showsAdvanced: true) {
            preview, model, stored in
            model.agentAccessOn = true
            model.voiceAccessOn = true
            model.audioRetention = .days7
            model.microphone = .device(uid: "headset")
            preview.changed(.voiceReadsMeetings)
        }
        try await drawMeetings("meet-no-summary", ready: true) { preview, _, stored in
            stored.set(false, forKey: MeetingAutoSummaryPreference.key)
            preview.changed(.meetingSummary)
        }
        for (suffix, width) in Self.widths {
            let window = SettingsWindowModel(pane: .meetings)
            try await SettingsPictures.drawView("meet-old-macos" + suffix, width: width) {
                SettingsWindowFrame(window: window) { _ in MeetingsNotAvailableSettingsPage() }
                    .navigationTitle("Meetings")
            }
        }
    }

    private func drawVoice(
        _ name: String, height: CGFloat = 960, hasKey: Bool = true, hasAgent: Bool = true,
        conflict: Bool = false,
        microphone: SystemMicrophoneAccess = .notAsked,
        microphoneMode: VoiceMicrophoneMode? = .standard, showsAdvanced: Bool = false,
        refusal: VoiceRefusal? = nil, samplePlays: VoiceVoice? = nil,
        sampleBlock: VoiceSampleBlock? = nil, hasSamples: Bool = true,
        answer: Result<[VoiceLiveModel], VoiceModelListFailure>? = nil, isChecking: Bool = false,
        textCost: Double = 0, files: VoiceSpeechFiles.State = .installed,
        natural: VoiceNaturalVoiceFiles.State = .notInstalled,
        isLocalSupported: Bool = true,
        nemotron: MeetingModelInstallState? = nil,
        hearingHealth: VoiceWorkerSession.Health? = nil,
        prepare: @MainActor (SettingsPreviewModel, SettingsPreviewModel, UserDefaults) -> Void = {
            _, _, _ in
        }
    ) async throws {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "example", seconds: 37 * 60, month: "2026-12")
        meter.recordTokens(sessionID: "text", dollars: textCost, month: "2026-12")
        let suite = TestDefaultsSuite.name("voice-picture-list")
        defer { TestDefaultsSuite.remove(suite) }
        let models = VoiceModelList(
            suiteName: suite, client: PictureModelClient(answer: answer), key: { "" })
        if answer != nil { await models.check()?.value }
        let system = VoiceSettingsSystem(
            hasKey: { hasKey }, microphone: { microphone }, requestMicrophone: {},
            microphoneMode: { microphoneMode },
            hasChordConflict: { conflict }, isGlobalHotkey: { true },
            hasConnectedAgent: { hasAgent }, usage: { (meter, "2026-12") },
            models: models, lastRefusal: { refusal },
            samples: VoiceSamplePlayer(
                assets: hasSamples ? .bundled : .init(folder: URL(filePath: "/dev/null")),
                block: { sampleBlock }, isVoiceOverOn: { false },
                makeSound: { _ in PictureSound() }),
            isLocalSupported: isLocalSupported, speechFiles: await Self.files(files),
            macVoices: VoiceMacVoices(center: NotificationCenter()) {
                (
                    [
                        VoiceMacVoice(id: "ava", name: "Ava", language: "en-US", quality: .premium),
                        VoiceMacVoice(id: "daniel", name: "Daniel", language: "en-GB"),
                    ], "Samantha"
                )
            },
            naturalVoice: await Self.natural(natural),
            nemotron: await Self.nemotron(nemotron))
        system.nemotron.health = hearingHealth
        defer { system.naturalVoice.cancelDownload() }
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("voice-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let path = SettingsPreviewModel()
            let cost = SettingsPreviewModel()
            prepare(path, cost, defaults)
            let window = SettingsWindowModel(pane: .voice)
            // A page that closes stops its sample.
            if let samplePlays, system.samples.playing == nil {
                system.samples.toggle(samplePlays)
            }
            if showsAdvanced { window.toggleAdvanced(SettingsRowID.backendModel.info.sectionID) }
            try await SettingsPictures.drawView(name + suffix, width: width, height: height) {
                // A window that closes cancels its check, so each has its own.
                let shown = isChecking ? Self.checking(system) : system
                SettingsWindowFrame(window: window) { _ in
                    VoiceSettingsPage(system: shown, pathPreview: path, costPreview: cost)
                }
                .navigationTitle("Voice")
                .defaultAppStorage(defaults)
            }
        }
    }

    /// The engine "Speech on this Mac" with each file installed. Invented.
    static func installedOnThisMac() async -> VoiceSettingsSystem {
        VoiceSettingsSystem(
            hasKey: { true }, microphone: { .allowed }, requestMicrophone: {},
            hasChordConflict: { false }, isGlobalHotkey: { true }, hasConnectedAgent: { true },
            usage: { (VoiceCostMeter(), "2026-12") },
            models: VoiceModelList(
                suiteName: TestDefaultsSuite.name("voice-picture-installed"),
                client: PictureModelClient(answer: nil), key: { "" }),
            samples: VoiceSamplePlayer(
                assets: .bundled, block: { nil }, isVoiceOverOn: { false },
                makeSound: { _ in PictureSound() }),
            isLocalSupported: true, speechFiles: await files(.installed),
            macVoices: VoiceMacVoices(center: NotificationCenter()) { ([], "Samantha") },
            naturalVoice: await natural(.installed),
            nemotron: await nemotron(.installed(revision: "test")))
    }

    /// Speech files that stay in one state.
    private static func files(_ state: VoiceSpeechFiles.State) async -> VoiceSpeechFiles {
        let files = VoiceSpeechFiles(
            status: { state == .installed ? .installed : .needsSystemDownload },
            install: { progress in
                guard case .downloading(let part) = state else { throw CancellationError() }
                progress(part)
                try await Task.sleep(for: .seconds(3_600))
            })
        await files.refresh()
        switch state {
        case .downloading: files.startDownload()
        case .failed: await files.startDownload().value
        default: break
        }
        return files
    }

    /// Files of the natural voice that stay in one state. Invented and empty.
    private static func natural(
        _ state: VoiceNaturalVoiceFiles.State
    ) async -> VoiceNaturalVoiceFiles {
        let file = MeetingModelFile(
            repository: "example/fake", revision: "r1", remotePath: "a", localPath: "a", bytes: 100,
            // Of 100 zero bytes.
            sha256: "cd00e292c5970d3c5e2f0ffa5171e555bc46bfc4faddfb4a418b6840b86e79a3")
        let files = VoiceNaturalVoiceFiles(
            install: .init(
                modelsRoot: FileManager.default.temporaryDirectory.appending(
                    path: "rafu-natural-picture-\(UUID().uuidString)"), revision: "r1",
                files: [file]),
            transport: PictureTransport(state: state),
            suiteName: TestDefaultsSuite.name("voice-picture-natural"),
            warmUp: { _ in
                if state == .preparing { try? await Task.sleep(for: .seconds(3_600)) }
                return true
            })
        guard state != .notInstalled else {
            await files.refresh()
            return files
        }
        let task = files.startDownload()
        switch state {
        case .downloading, .preparing: try? await until("\(state)") { files.state == state }
        default: await task.value
        }
        return files
    }

    /// Nemotron English in one state. Invented.
    private static func nemotron(_ state: MeetingModelInstallState?) async -> VoiceNemotronFiles {
        let installer = FakeSettingsInstaller(
            states: state.map { [VoiceNemotronFiles.model: $0] } ?? [:])
        let files = VoiceNemotronFiles { installer }
        await files.follow()
        return files
    }

    private static func checking(_ system: VoiceSettingsSystem) -> VoiceSettingsSystem {
        var system = system
        system.models = VoiceModelList(
            suiteName: TestDefaultsSuite.name("voice-picture-checking"),
            client: PictureModelClient(answer: nil), key: { "" })
        system.models.check()
        return system
    }

    private func drawMeetings(
        _ name: String, ready: Bool, showsAdvanced: Bool = false,
        prepare: @MainActor (SettingsPreviewModel, MeetingsSettingsModel, UserDefaults) -> Void = {
            _, _, _ in
        }
    ) async throws {
        let microphone = MeetingInputDevice(
            objectID: 1, uid: "built-in", name: "MacBook Pro Microphone",
            transportType: MeetingTransportType.builtIn)
        let headset = MeetingInputDevice(
            objectID: 2, uid: "headset", name: "Headset of Noor",
            transportType: MeetingTransportType.bluetooth)
        let installed: [MeetingModelID: MeetingModelInstallState] =
            ready
            ? [
                .whisperLargeV3: .installed(revision: "test"),
                .nemotron3Fast32: .installed(revision: "test"),
                .nemotronEnglish1120: .downloading(fraction: 0.42),
            ] : [:]
        for (suffix, width) in Self.widths {
            let suite = TestDefaultsSuite.name("meetings-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            let model = MeetingsSettingsModel(
                installer: FakeSettingsInstaller(states: installed),
                textEngines: [
                    .appleSpeech: FakeSettingsTextEngine(id: .appleSpeech, ready: .ready),
                    .whisperKit: FakeSettingsTextEngine(
                        id: .whisperKit, ready: ready ? .ready : .needsModel([.whisperLargeV3])),
                    .nemotronEnglish: FakeSettingsTextEngine(
                        id: .nemotronEnglish, ready: .needsModel([.nemotronEnglish1120])),
                ],
                speakerEngines: [
                    .nemotron3: PictureSpeakerEngine(
                        id: .nemotron3, ready: ready ? .ready : .needsModel([.nemotron3Fast32])),
                    .speakerKit: PictureSpeakerEngine(
                        id: .speakerKit, ready: .needsModel([.speakerKit])),
                ],
                deviceLister: FakeDeviceLister(
                    value: MeetingInputDeviceSnapshot(
                        inputs: [microphone, headset], defaultInput: microphone)),
                suiteName: suite)
            let preview = SettingsPreviewModel()
            prepare(preview, model, defaults)
            await model.refreshAvailability()
            let system = MeetingsSettingsSystem(
                canRemoveModels: { true }, canExportDiagnostics: { true }, exportDiagnostics: {},
                microphone: { .notAsked }, requestMicrophone: {})
            let window = SettingsWindowModel(pane: .meetings)
            if showsAdvanced {
                window.toggleAdvanced(SettingsRowID.meetingDiagnostics.info.sectionID)
            }
            try await SettingsPictures.drawView(name + suffix, width: width, height: 1_180) {
                SettingsWindowFrame(window: window) { _ in
                    MeetingsAvailableSettingsPage(model: model, system: system, preview: preview)
                }
                .navigationTitle("Meetings")
                .defaultAppStorage(defaults)
            }
        }
    }
}

private nonisolated struct PictureTransport: MeetingModelTransport {
    let state: VoiceNaturalVoiceFiles.State
    func download(
        from url: URL, to destination: URL, maximumBytes: Int64,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws {
        switch state {
        case .downloading(let part):
            onBytes(Int64(part * 100))
            try await Task.sleep(for: .seconds(3_600))
        case .failed: throw MeetingModelTransportError.transferFailed
        default: try Data(count: 100).write(to: destination)
        }
    }
}

private struct OtherVoicePicture: View {
    let session: VoiceSession
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VoiceSpeechCard(session: session) { _ in }
            VoiceTimelinePopover(session: session)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette.editorBackground)
    }
}

/// A picture cannot show a menu of macOS, so this lists the same items.
private struct NaturalMenuList: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let choice = VoiceMacVoiceChoice(
            all: [
                VoiceMacVoice(id: "ava", name: "Ava", language: "en-US", quality: .premium),
                VoiceMacVoice(id: "daniel", name: "Daniel", language: "en-GB"),
            ], standardName: "Samantha", saved: "supertonic3:F1", hasNatural: true)
        VStack(alignment: .leading, spacing: 5) {
            Text("Natural voices").foregroundStyle(theme.palette.textMuted).font(.rafu(11))
            ForEach(choice.natural, id: \.raw) { row($0, choice) }
            Divider()
            Text("Voices of macOS").foregroundStyle(theme.palette.textMuted).font(.rafu(11))
            ForEach(choice.items, id: \.raw) { row($0, choice) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette.editorBackground)
    }

    private func row(_ item: AppearanceChoiceItem, _ choice: VoiceMacVoiceChoice) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").opacity(item.raw == choice.selection ? 1 : 0)
            Text(item.title)
        }
        .font(.rafu(13))
        .foregroundStyle(theme.palette.textPrimary)
    }
}

/// With no answer, it waits until the check is cancelled.
private nonisolated struct PictureModelClient: VoiceModelListFetching {
    let answer: Result<[VoiceLiveModel], VoiceModelListFailure>?
    func liveModels(apiKey: String) async throws -> [VoiceLiveModel] {
        if let answer { return try answer.get() }
        try await Task.sleep(for: .seconds(3_600))
        return []
    }
}

/// Silent, and it never ends.
private final class PictureSound: VoiceSampleSound {
    var onEnd: (() -> Void)?
    func start() -> Bool { true }
    func stop() {}
}

private nonisolated struct PictureSpeakerEngine: MeetingSpeakerEngine {
    let id: MeetingSpeakerEngineID
    let ready: MeetingEngineAvailability
    func availability() async -> MeetingEngineAvailability { ready }
    func diarize(_ request: MeetingSpeakerRequest) async throws -> [MeetingSpeakerSegment] { [] }
}
