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
        microphone: SystemMicrophoneAccess = .notAsked, showsAdvanced: Bool = false,
        refusal: VoiceRefusal? = nil, samplePlays: VoiceVoice? = nil,
        sampleBlock: VoiceSampleBlock? = nil, hasSamples: Bool = true,
        answer: Result<[VoiceLiveModel], VoiceModelListFailure>? = nil, isChecking: Bool = false,
        textCost: Double = 0, files: VoiceSpeechFiles.State = .installed,
        isLocalSupported: Bool = true,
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
            })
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
