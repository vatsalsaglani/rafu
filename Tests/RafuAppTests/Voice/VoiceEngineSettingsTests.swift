import AVFoundation
import Foundation
import Observation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Settings for the engine with speech on this Mac. No sound, no download and
/// no write to the settings of the user.
@Suite("Settings: the voice engine")
@MainActor
struct VoiceEngineSettingsTests {
    private typealias Words = VoiceSettingsPresentation

    // MARK: Words

    @Test("The cards say what leaves this Mac, and what is measured")
    func cards() {
        let live = VoiceEngineDescription(.gptLive, isLocalSupported: false)
        #expect(live.isAvailable && live.title == "GPT-Live" && live.stays == nil)
        #expect(live.goes.text == "Sound")
        #expect(live.facts.map(\.text).contains("$0.05 a minute"))
        let local = VoiceEngineDescription(.local, isLocalSupported: true)
        #expect(local.isAvailable && local.goes.text == "Text")
        #expect(local.stays?.text == "Sound stays")
        #expect(local.spoken.contains("English only") && !local.spoken.contains("macOS 26"))
        let old = VoiceEngineDescription(.local, isLocalSupported: false)
        #expect(!old.isAvailable && old.spoken.hasSuffix("Needs macOS 26."))
        #expect(Words.engine.contains("internet") && Words.engine.contains("OpenAI key"))
        #expect(VoiceEngineKind.default == .gptLive)
    }

    @Test("No text says that this engine is free or works offline")
    func honestWords() {
        var texts = [
            Words.engine, Words.needsKey, Words.macVoice, Words.stopByVoice,
            Words.speechFilesFailed, Words.backendModel(.local),
            Words.monthlyLimit(5, engine: .local), Words.speechFiles(.installed),
        ]
        texts += VoicePathDescription.facts
        texts += VoiceEngineKind.allCases.map {
            VoiceEngineDescription($0, isLocalSupported: false).spoken
        }
        for info in SettingsRowsVoice.all {
            texts += [info.title, info.details, info.leavesThisMac, info.cost?.text, info.standard]
                .compactMap { $0 }
        }
        for text in texts {
            let words = text.lowercased().split { !$0.isLetter }
            #expect(!words.contains("offline") && !words.contains("free"), "\(text)")
        }
        let limit = SettingsRowID.monthlyLimit.info.details ?? ""
        #expect(limit.contains("two engines together") && limit.contains("a request that you stop"))
        #expect(limit.contains("bill of OpenAI can be a little higher"))
        let engine = SettingsRowID.voiceEngine.info.details ?? ""
        #expect(engine.contains("two times") && engine.contains("never changes the engine"))
        #expect(!Words.macVoice.contains("Siri"))
    }

    @Test("Each engine shows its own rows, and only GPT-Live has a choice of the text model")
    func rows() {
        let page = Set(SettingsRowsVoice.all.map(\.id))
        let live = Words.hiddenRows(.gptLive)
        let local = Words.hiddenRows(.local)
        #expect(
            live == [
                .localHearing, .speechFiles, .macVoice, .naturalVoice, .soundEffects, .stopByVoice,
            ])
        #expect(local == [.liveModel, .voice])
        #expect(live.isSubset(of: page) && local.isSubset(of: page))
        #expect(Words.fixedBackend(.gptLive) == nil)
        #expect(Words.fixedBackend(.local) == "GPT-6.1 Terra")
    }

    @Test("Stop when I speak is off at first, and the text names the key and the click")
    func stopByVoice() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-stop")
        defer { TestDefaultsSuite.remove(suite) }
        #expect(!VoicePreferences(suiteName: suite).localBargeIn)
        #expect(VoicePreferences.localBargeInKey == "voice.local.bargeIn")
        #expect(Words.stopByVoice.contains("The key and a click always stop Rafu"))
        #expect(Words.stopByVoice.contains("echo removal"))
    }

    @Test("The gain control is a hidden setting of this engine, and it stays on")
    func gainControl() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-agc")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let preferences = VoicePreferences(suiteName: suite)
        #expect(VoicePreferences.localAGCOffKey == "voice.local.agcOff")
        defaults.set(VoiceEngineKind.local.rawValue, forKey: VoicePreferences.engineKey)
        #expect(!preferences.isLocalAGCOff)
        defaults.set(true, forKey: VoicePreferences.localAGCOffKey)
        #expect(preferences.isLocalAGCOff == VoicePreferences.isLocalEngineSupported)
        defaults.set(VoiceEngineKind.gptLive.rawValue, forKey: VoicePreferences.engineKey)
        #expect(!preferences.isLocalAGCOff)
    }

    @Test("The line with the microphone mode has the names of macOS")
    func microphoneMode() {
        #expect(VoiceMicrophoneMode(.standard) == .standard)
        #expect(VoiceMicrophoneMode(.voiceIsolation) == .voiceIsolation)
        #expect(
            VoiceMicrophoneMode.standard.text
                == "Microphone mode: Standard. Voice Isolation removes other voices.")
        #expect(VoiceMicrophoneMode.voiceIsolation.text == "Microphone mode: Voice Isolation.")
    }

    // MARK: The page

    /// The page with invented answers, and how often it looked for the files.
    private func openPage(
        engine: String, isLocalSupported: Bool = true, goTo row: SettingsRowID
    ) async throws -> (shown: SettingsRowID?, looks: Int, installs: Int) {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-engine-page")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(engine, forKey: VoicePreferences.engineKey)
        var (looks, installs) = (0, 0)
        let nemotron = FakeSettingsInstaller()
        defer { #expect(nemotron.installCount == 0) }
        let system = VoiceSettingsSystem(
            hasKey: { true }, microphone: { .allowed }, requestMicrophone: {},
            hasChordConflict: { false }, isGlobalHotkey: { true }, hasConnectedAgent: { true },
            usage: { (VoiceCostMeter(), "2026-12") },
            models: VoiceModelList(suiteName: suite, client: NoModels(), key: { "" }),
            samples: VoiceSamplePlayer(
                block: { nil }, isVoiceOverOn: { true }, makeSound: { _ in nil }),
            isLocalSupported: isLocalSupported,
            speechFiles: VoiceSpeechFiles(
                status: {
                    looks += 1
                    return .needsSystemDownload
                }, install: { _ in installs += 1 }),
            macVoices: VoiceMacVoices(center: NotificationCenter()) { (Self.all, "Samantha") },
            naturalVoice: VoiceNaturalVoiceFiles(
                install: .init(modelsRoot: URL(filePath: "/dev/null")),
                transport: FakeModelTransport(behaviours: [:]), suiteName: suite,
                warmUp: { _ in false }),
            nemotron: VoiceNemotronFiles { nemotron })
        let window = SettingsWindowModel(pane: .voice)
        let view = NSHostingView(
            rootView: SettingsWindowFrame(window: window) { _ in VoiceSettingsPage(system: system) }
                .rafuTheme(RafuThemeCatalog.indigo)
                .defaultAppStorage(defaults))
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        await PreviewRig.settle(view, 5)
        window.show(.voice, row: row)
        await PreviewRig.settle(view, 5)
        // The page alone writes nothing.
        #expect(defaults.string(forKey: VoicePreferences.engineKey) == engine)
        #expect(defaults.object(forKey: VoicePreferences.localVoiceIDKey) == nil)
        #expect(defaults.object(forKey: VoicePreferences.localHearingKey) == nil)
        return (window.reveal?.row, looks, installs)
    }

    @Test("A row of the other engine leads to the choice of the engine, and nothing downloads")
    func searchForHiddenRow() async throws {
        let local = try await openPage(engine: "local", goTo: .liveModel)
        #expect(local.shown == .voiceEngine && local.looks > 0 && local.installs == 0)
        let live = try await openPage(engine: "gpt-live", goTo: .macVoice)
        #expect(live.shown == .voiceEngine && live.looks == 0 && live.installs == 0)
        let own = try await openPage(engine: "gpt-live", goTo: .liveModel)
        #expect(own.shown == .liveModel)
        // On an older Mac a saved "local" reads as GPT-Live, and stays saved.
        let old = try await openPage(
            engine: "local", isLocalSupported: false, goTo: .speechFiles)
        #expect(old.shown == .voiceEngine && old.looks == 0)
    }

    private nonisolated struct NoModels: VoiceModelListFetching {
        func liveModels(apiKey: String) async throws -> [VoiceLiveModel] { [] }
    }

    // MARK: Speech files

    @MainActor private final class Files {
        var status = AppleSpeechAssetStatus.needsSystemDownload
        var installs = 0
        var fails = false
        private(set) var files: VoiceSpeechFiles!
        private var progress: (@Sendable (Double) -> Void)?
        private let gate = AsyncStream<Void>.makeStream()

        init() {
            files = VoiceSpeechFiles(
                status: { [unowned self] in status },
                install: { [unowned self] progress in
                    installs += 1
                    self.progress = progress
                    for await _ in gate.stream { break }
                    if fails { throw CancellationError() }
                    status = .installed
                })
        }

        func report(_ part: Double) { progress?(part) }
        func end() { gate.continuation.yield() }
    }

    @Test("Only a click downloads, one time, with progress to the end")
    func download() async throws {
        let rig = Files()
        #expect(rig.files.state == .checking)
        await rig.files.refresh()
        await rig.files.refresh()
        #expect(rig.files.state == .missing && rig.installs == 0)

        let task = rig.files.startDownload()
        rig.files.startDownload()
        #expect(rig.files.state == .downloading(0))
        try await until("started") { rig.installs == 1 }
        rig.report(0.4)
        try await until("progress") { rig.files.state == .downloading(0.4) }
        // A late value does not move the bar back, and a look changes nothing.
        rig.report(0.2)
        rig.report(0.7)
        try await until("more progress") { rig.files.state == .downloading(0.7) }
        await rig.files.refresh()
        #expect(rig.files.state == .downloading(0.7))
        #expect(Words.speechFiles(rig.files.state) == "macOS downloads the files: 70%")
        rig.end()
        await task.value
        #expect(rig.files.state == .installed && rig.installs == 1)
    }

    @Test("A download that fails says so, and a second click tries again")
    func failedDownload() async throws {
        let rig = Files()
        rig.fails = true
        rig.end()
        await rig.files.startDownload().value
        #expect(rig.files.state == .failed)
        await rig.files.refresh()
        #expect(rig.files.state == .failed)
        rig.fails = false
        rig.end()
        await rig.files.startDownload().value
        #expect(rig.files.state == .installed && rig.installs == 2)
        rig.status = .downloading
        await rig.files.refresh()
        #expect(rig.files.state == .systemDownloads)
        rig.status = .unsupported
        await rig.files.refresh()
        #expect(rig.files.state == .unsupported)
    }

    // MARK: Voices of the Mac

    private nonisolated static let all: [VoiceMacVoice] = [
        .init(id: "com.apple.eloquence.en-US.Eddy", name: "Eddy", language: "en-US"),
        .init(id: "com.apple.voice.super-compact.en-GB.Daniel", name: "Daniel", language: "en-GB"),
        .init(id: "com.apple.voice.compact.en-GB.Daniel", name: "Daniel", language: "en-GB"),
        .init(id: "com.apple.voice.compact.fr-FR.Thomas", name: "Thomas", language: "fr-FR"),
        .init(id: "bells", name: "Bells", language: "en-US", isSpecial: true),
        .init(id: "aman", name: "Aman", language: "en-IN", quality: .enhanced),
        .init(id: "zoe", name: "Zoe (Premium)", language: "en-US", quality: .premium),
        .init(id: "com.apple.voice.compact.en-US.Samantha", name: "Samantha", language: "en-US"),
    ]

    @Test("The best English voices come first, with no voice for fun and no voice two times")
    func voiceList() {
        let menu = VoiceMacVoice.menu(Self.all, saved: "")
        #expect(
            menu.map(\.title) == [
                "Zoe (Premium)", "Aman · India · Enhanced", "Daniel · United Kingdom", "Samantha",
                "Eddy",
            ])
        #expect(menu[2].id == "com.apple.voice.compact.en-GB.Daniel")
        let small = "com.apple.voice.super-compact.en-GB.Daniel"
        #expect(VoiceMacVoice.menu(Self.all, saved: small)[2].id == small)
    }

    @Test("A saved voice that is gone shows as the standard voice")
    func savedVoice() {
        func choice(_ all: [VoiceMacVoice]?, _ saved: String) -> VoiceMacVoiceChoice {
            VoiceMacVoiceChoice(all: all, standardName: "Samantha", saved: saved)
        }
        #expect(choice(Self.all, "").items.first?.title == "Standard · Samantha")
        #expect(choice(Self.all, "aman").selection == "aman")
        #expect(choice(Self.all, "gone").selection == "")
        #expect(choice(Self.all, "bells").selection == "")
        // Not known yet: it does not say "standard".
        #expect(choice(nil, "aman").selection == "aman")
        #expect(choice([], "aman").items.count == 1)
    }

    @Test("The list follows macOS")
    func voicesChange() async throws {
        let center = NotificationCenter()
        var names = ["Ava"]
        let voices = VoiceMacVoices(center: center) {
            (names.map { VoiceMacVoice(id: $0, name: $0, language: "en-US") }, names.first)
        }
        #expect(voices.all == nil)
        let task = Task { await voices.follow() }
        try await until("first list") { voices.all?.count == 1 }
        names.append("Zoe")
        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        try await until("new list") { voices.all?.count == 2 }
        #expect(voices.standardName == "Ava")
        task.cancel()
        await task.value
    }

    // MARK: Hear a voice

    @MainActor @Observable
    final class Block {
        var value: VoiceSampleBlock?
        var isVoiceOverOn = false
    }

    @MainActor final class SilentSound: VoiceSampleSound {
        var onEnd: (() -> Void)?
        private(set) var isPlaying = false
        func start() -> Bool {
            isPlaying = true
            return true
        }
        func stop() { isPlaying = false }
    }

    @Test("A voice of this Mac follows the rules of the recordings, and one sound plays")
    func hearRules() async throws {
        let block = Block()
        var asked: [String?] = []
        var sounds: [SilentSound] = []
        func sound() -> SilentSound {
            sounds.append(SilentSound())
            return sounds[sounds.count - 1]
        }
        let player = VoiceSamplePlayer(
            block: { block.value }, isVoiceOverOn: { block.isVoiceOverOn },
            makeSound: { _ in sound() },
            makeMacSound: {
                asked.append($0)
                return sound()
            })
        player.selected(macVoice: "ava")
        #expect(player.playingMacVoice == "ava" && player.playing == nil)
        player.toggle(macVoice: "")
        #expect(player.playingMacVoice == "" && asked == ["ava", nil])
        player.toggle(.marin)
        #expect(player.playing == .marin && player.playingMacVoice == nil)
        #expect(sounds.map(\.isPlaying) == [false, false, true])
        // The second click stops it.
        player.toggle(macVoice: "ava")
        player.toggle(macVoice: "ava")
        #expect(player.playingMacVoice == nil && sounds.allSatisfy { !$0.isPlaying })
        // It ends by itself.
        player.toggle(macVoice: "ava")
        sounds.last?.onEnd?()
        #expect(player.playingMacVoice == nil)

        player.toggle(macVoice: "ava")
        block.value = .meeting
        try await until("stopped") { player.playingMacVoice == nil }
        let count = sounds.count
        player.toggle(macVoice: "ava")
        block.value = .voiceSession
        player.selected(macVoice: "ava")
        #expect(player.playingMacVoice == nil && sounds.count == count)

        block.value = nil
        block.isVoiceOverOn = true
        player.selected(macVoice: "ava")
        #expect(player.playingMacVoice == nil && sounds.count == count)
    }

    @Test("The sentence plays when its sound is ready, and a stop before that plays nothing")
    func macSound() async throws {
        let pcm = Data(count: 4_800)
        let gate = AsyncStream<Void>.makeStream()
        var opened: [Data] = []
        let inner = SilentSound()
        var ends = 0
        func sound(_ pcm: Data) -> VoiceMacSampleSound {
            let sound = VoiceMacSampleSound(
                speech: {
                    for await _ in gate.stream { break }
                    return pcm
                },
                open: {
                    opened.append($0)
                    return inner
                })
            sound.onEnd = { ends += 1 }
            return sound
        }
        let first = sound(pcm)
        #expect(first.start() && opened.isEmpty)
        gate.continuation.yield()
        try await until("plays") { inner.isPlaying }
        #expect(opened == [VoiceMacSampleSound.wave(pcm)])
        inner.onEnd?()
        #expect(ends == 1)
        first.stop()
        #expect(!inner.isPlaying)
        // No voice on this Mac: the button goes back.
        let empty = sound(Data())
        #expect(empty.start())
        gate.continuation.yield()
        try await until("ends") { ends == 2 }

        let stopped = sound(pcm)
        #expect(stopped.start())
        stopped.stop()
        gate.continuation.finish()
        let last = sound(pcm)
        #expect(last.start())
        try await until("the last one plays") { inner.isPlaying }
        #expect(opened.count == 2 && ends == 2)
    }

    @Test("The sound in memory is a file that macOS can play")
    func wave() throws {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "rafu-wave-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try VoiceMacSampleSound.wave(Data(count: 48_000)).write(to: url)
        let file = try AVAudioFile(forReading: url)
        #expect(file.length == 24_000 && file.fileFormat.sampleRate == 24_000)
        #expect(file.fileFormat.channelCount == 1)
    }

    @Test("The settings name no input device, no microphone and no network")
    func source() throws {
        for name in ["VoiceMacVoices", "VoiceSpeechFiles", "VoiceEngineSettings"] {
            let source = try String(
                contentsOf: URL(filePath: FileManager.default.currentDirectoryPath)
                    .appending(path: "Sources/RafuApp/Voice/\(name).swift"), encoding: .utf8)
            for word in ["VoiceAudioIO", "inputNode", "AVCapture", "requestAccess", "URLSession"] {
                #expect(!source.contains(word), "\(name): \(word)")
            }
        }
    }
}
