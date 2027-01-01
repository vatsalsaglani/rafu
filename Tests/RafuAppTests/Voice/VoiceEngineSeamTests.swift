import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// A session with the local engine selected and a double in its place.
@MainActor
final class LocalEngineRig {
    let engine: FakeVoiceEngine
    let audio = FakeVoiceAudio()
    let confirm = ConfirmProbe()
    let voice: VoiceSession
    private(set) var contexts: [VoiceEngineContext] = []
    private(set) var modelRefreshes = 0
    private let suite = TestDefaultsSuite.name("dev.rafu.voice-engine-tests")

    init(
        engine: FakeVoiceEngine = FakeVoiceEngine(),
        target: (() -> VoiceTarget?)? = nil
    ) {
        self.engine = engine
        UserDefaults(suiteName: suite)?.set("local", forKey: VoicePreferences.engineKey)
        UserDefaults(suiteName: suite)?.set("gpt-6-luna", forKey: VoicePreferences.backendKey)
        let audio = audio
        let box = Box()
        var dependencies = VoiceSession.Dependencies(
            makeEngine: {
                box.rig?.contexts.append($0)
                return engine
            },
            openAIKey: { "test-key" }, requestMicrophone: { true },
            makeAudio: { (audio, audio) }, preferences: VoicePreferences(suiteName: suite),
            costSuiteName: suite)
        dependencies.target = target ?? { nil }
        dependencies.workspaces = { [] }
        dependencies.runsClock = false
        dependencies.startTimeout = TestPolling.deadline
        dependencies.closeTimeout = TestPolling.deadline
        dependencies.presentConfirm = confirm.presenter
        dependencies.refreshModels = { _ in box.rig?.modelRefreshes += 1 }
        dependencies.meetingBlocksVoice = { false }
        let clock = VoiceManualClock()
        dependencies.now = { clock.now }
        voice = VoiceSession(dependencies: dependencies)
        box.rig = self
    }

    deinit { TestDefaultsSuite.remove(suite) }

    private final class Box { weak var rig: LocalEngineRig? }

    func openLatched() async throws {
        voice.toggleLatched()
        try await until("listening") { voice.blobState == .listeningLatched }
    }

    func speak() async throws {
        engine.emit(.outputAudioDelta(Self.loud(4_800)))
        try await until("speaking") { voice.blobState == .speaking }
    }

    func asks(_ ask: FakeVoiceEngine.Ask) async -> Int {
        await engine.asks.filter { $0 == ask }.count
    }

    static func loud(_ bytes: Int) -> Data {
        Data((0..<bytes / 2).flatMap { _ in [UInt8(0x00), 0x20] })
    }
}

@Suite(
    "Voice session with the local engine",
    .enabled(if: VoicePreferences.isLocalEngineSupported, "The local engine needs macOS 26"))
@MainActor
struct VoiceEngineSeamTests {
    @Test("Another voice: the card names the key one time, and the level does not move")
    func otherVoice() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        var quiet = VoiceHearingFacts(decision: .quietSound)
        quiet.gate = 1_600
        for _ in 0..<3 { rig.engine.emit(.hearingFacts(quiet)) }
        try await until("hint") { rig.voice.hint == VoiceSession.otherVoiceHint }
        #expect(rig.voice.blobState == .listeningLatched)
        // 1,024 is below the gate, 8,192 is the user.
        let soft = Data((0..<480).flatMap { _ in [UInt8(0x00), 0x04] })
        for _ in 0..<3 { rig.audio.push(Self.userFrame) }
        try await until("user") { rig.voice.inputLevel > 0 }
        for _ in 0..<3 { rig.audio.push(soft) }
        try await until("quiet") { rig.voice.inputLevel == 0 }
        rig.engine.emit(.hearingFacts(VoiceHearingFacts(decision: .heard)))
        try await until("no hint") { rig.voice.hint == nil }
        for _ in 0..<4 { rig.engine.emit(.hearingFacts(quiet)) }
        rig.engine.emit(.inputTranscriptDelta("Hey", startMS: 0, endMS: 300))
        try await until("words") { rig.voice.liveCaption != nil }
        #expect(rig.voice.hint == nil)
        await rig.voice.close()
    }

    private static let userFrame = LocalEngineRig.loud(960)

    @Test("The start names Terra and asks for no list of live models")
    func start() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        let context = try #require(rig.contexts.first)
        #expect(context.kind == .local)
        #expect(context.apiKey == "test-key")
        #expect(context.supportsBargeIn())
        rig.audio.supportsBargeIn = false
        #expect(!context.supportsBargeIn())
        #expect(context.agentNames().isEmpty)
        #expect(await rig.engine.start?.delegation.model == "gpt-6.1-terra")
        #expect(rig.modelRefreshes == 0)
        let status = rig.voice.voiceStatus()
        #expect(status["engine"] == "speech on this Mac")
        #expect(status["backend"] == "gpt-6.1-terra")
        #expect(status["live_model"] == nil)
        await rig.voice.close()
        // The sender of the microphone can still send its mute after it.
        #expect(await rig.asks(.close) == 1)
        #expect(await rig.asks(.cancel) == 0)
        #expect(!rig.voice.hasOpenSession)
    }

    @Test("The hint list has the visible title, not the raw card name, and numbers a shared one")
    func agentNameHints() async throws {
        let scratch = FileManager.default.temporaryDirectory.appending(
            path: "rafu-voice-engine-hints-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let workspace = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.voice-engine-hints-restore"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: scratch.appending(path: "state"))
            ))
        #expect(await workspace.canvas.configure(root: scratch))
        let board = try #require(await workspace.canvas.create(title: "Hints test"))
        let titled = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
        let one = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let two = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let directory = ChatFixtureDirectory([titled, one, two])
        let model = ChatScreenModel()
        let conversation = ChatFixtureConversation()
        conversation.title = "A quiet release note"
        model.updateConversations(
            agents: directory.entries, board: board.id,
            provider: ChatFixtureConversations([titled.cardID: conversation]))
        let effects = VoiceChatEffects(
            services: { EnsembleChatServices.fixture(directory: directory) },
            model: { _ in model }, sender: { _, _ in nil }, isVisible: { _ in true },
            sleep: { _ in }, readiness: { _, _, _ in nil })
        let rig = LocalEngineRig(target: { VoiceTarget(session: workspace, board: board) })
        try await rig.openLatched()
        let context = try #require(rig.contexts.first)
        let names = VoiceChatEffects.$override.withValue(effects) { context.agentNames() }
        // The card's own title "Codex" never shows alone: the conversation
        // title that the user reads comes first, with the program name in
        // brackets.
        #expect(names.contains("A quiet release note (Codex)"))
        #expect(!names.contains("Codex"))
        // Two cards with the same title are told apart by number.
        #expect(names.contains("Claude Code 1"))
        #expect(names.contains("Claude Code 2"))
        await rig.voice.close()
    }

    @Test("The engine learns held before the unmute, and latched when the key turn stays open")
    func microphoneNotes() async throws {
        let rig = LocalEngineRig()
        rig.voice.beginHold()
        try await until("held") { rig.voice.blobState == .listeningHeld }
        try await until("unmute") {
            await rig.asks(.send("session.input_audio.unmute")) == 1
        }
        let asks = await rig.engine.asks
        let unmute = try #require(asks.firstIndex(of: .send("session.input_audio.unmute")))
        #expect(asks[unmute - 1] == .note(.microphone(.held)))
        rig.voice.latchFromTool()
        try await until("latched") { await rig.asks(.note(.microphone(.latched))) == 1 }
        await rig.voice.close()
    }

    @Test("Loudness alone never cuts a local reply; the engine clears it")
    func outputCleared() async throws {
        let rig = LocalEngineRig()
        let voice = rig.voice
        try await rig.openLatched()
        try await rig.speak()
        for _ in 0..<VoiceAudioFormat.localSpeechFrames * 2 {
            rig.audio.push(LocalEngineRig.loud(VoiceAudioFormat.inputFrameBytes))
        }
        try await until("frames") {
            await rig.asks(.send("session.input_audio.append"))
                == VoiceAudioFormat.localSpeechFrames * 2
        }
        #expect(voice.blobState == .speaking)
        #expect(rig.audio.flushes == 0)
        #expect(!voice.hasSpokenSinceTurn)
        rig.engine.emit(.outputCleared)
        try await until("cleared") { voice.blobState == .listeningLatched }
        #expect(rig.audio.flushes == 1)
        await voice.close()
    }

    @Test("A sound for the wait plays, and the session still waits for the reply")
    func outputFill() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        rig.engine.emit(.delegationCreated(id: "local_turn_1", target: nil))
        try await until("thinking") { rig.voice.blobState == .thinking }
        let count = rig.audio.enqueued
        rig.engine.emit(.outputFill(LocalEngineRig.loud(1_920)))
        try await until("the sound") { rig.audio.enqueued == count + 1 }
        #expect(rig.voice.blobState == .thinking && rig.voice.liveCaption == nil)
        // The user talks over it.
        rig.engine.emit(.outputHeld)
        try await until("flushed") { rig.audio.flushes == 1 }
        #expect(rig.voice.blobState == .thinking)
        await rig.voice.close()
    }

    @Test("A hold empties the sound and keeps the reply, also for longer than a pause")
    func outputHeld() async throws {
        let rig = LocalEngineRig()
        let voice = rig.voice
        try await rig.openLatched()
        try await rig.speak()
        rig.engine.emit(.outputHeld)
        try await until("held") { rig.audio.flushes == 1 }
        voice.tick(at: voice.sessionElapsed + .seconds(2))
        #expect(voice.blobState == .speaking)
        // A block of silence in the middle of the sentence comes first.
        let count = rig.audio.enqueued
        rig.engine.emit(.outputAudioDelta(Data(count: 4_800)))
        try await until("the reply goes on") { rig.audio.enqueued == count + 1 }
        #expect(voice.blobState == .speaking)
        rig.engine.emit(.outputCleared)
        try await until("cleared") { voice.blobState == .listeningLatched }
        // With no reply there is nothing to keep.
        rig.engine.emit(.outputHeld)
        try await until("flushed") { rig.audio.flushes == 3 }
        try await rig.speak()
        voice.tick(at: voice.sessionElapsed + .seconds(2))
        #expect(voice.blobState == .listeningLatched)
        await voice.close()
    }

    @Test("Stop Speaking empties the sound at once and interrupts the engine")
    func stopSpeaking() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        try await rig.speak()
        rig.voice.stopSpeaking()
        #expect(rig.audio.flushes == 1)
        #expect(rig.voice.blobState == .listeningLatched)
        try await until("interrupt") { await rig.asks(.interrupt) == 1 }
        await rig.voice.close()
    }

    @Test("Heard words count as speech, so the next turn is a turn of the user")
    func wordsAreSpeech() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        rig.engine.emit(.inputTranscriptDelta("yes", startMS: nil, endMS: nil))
        rig.engine.emit(.delegationCreated(id: "local_turn_1", target: nil))
        try await until("turn") { rig.voice.composeTurn == 1 }
        #expect(rig.voice.blobState == .thinking)
        await rig.voice.close()
    }

    @Test("Tokens cost dollars and count for the one monthly limit")
    func tokens() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        let store = rig.voice.costStore
        rig.engine.emit(
            .tokenUsage(input: 1_000_000, cached: 0, output: 200_000, model: "gpt-6.1-terra"))
        try await until("cost") { store.monthlyCost > 1.9 }
        #expect(abs(store.monthlyCost - 2) < 0.000_1)
        #expect(store.monthlySeconds == 0)
        // A model with no price still counts.
        rig.engine.emit(.tokenUsage(input: 1_000_000, cached: 0, output: 0, model: "new-model"))
        try await until("cost") { store.monthlyCost > 2.9 }
        await rig.voice.close()
        #expect(abs(store.monthlyCost - 3) < 0.000_1)
        #expect(!store.allowsNewSession(cap: 3))
        #expect(store.allowsNewSession(cap: 4))
    }

    @Test("A problem gives a plain hint and the session stays open")
    func problems() async throws {
        let rig = LocalEngineRig()
        let voice = rig.voice
        try await rig.openLatched()
        rig.engine.emit(.delegationCreated(id: "local_turn_1", target: nil))
        try await until("thinking") { voice.blobState == .thinking }
        rig.engine.emit(.error(code: "rate_limited", message: nil))
        try await until("hint") { voice.hint == VoiceEngineProblem.rateLimited.words }
        #expect(voice.blobState == .listeningLatched)
        #expect(voice.lastError == VoiceEngineProblem.rateLimited.words)
        rig.engine.emit(.error(code: "answer_card", message: nil))
        try await until("hint") { voice.hint == VoiceEngineProblem.answerCard.words }
        // A tip is no error.
        #expect(voice.lastError == VoiceEngineProblem.rateLimited.words)
        rig.engine.emit(.error(code: "something_new", message: "text of the server"))
        try await until("hint") { voice.hint == VoiceEngineProblem.serverError.words }
        await voice.close()
    }

    @Test("A refused key closes the session with the reason")
    func keyRefused() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        rig.engine.emit(.error(code: "key_refused", message: nil))
        try await until("failed") {
            rig.voice.blobState == .error(VoiceEngineProblem.keyRefused.words)
        }
        try await until("teardown") { !rig.voice.hasOpenSession }
    }

    @Test("A start that fails shows its own words")
    func startFails() async throws {
        let rig = LocalEngineRig(engine: FakeVoiceEngine(startError: .speechNotInstalled))
        rig.voice.toggleLatched()
        try await until("failed") {
            rig.voice.blobState == .error(VoiceError.speechNotInstalled.blobReason)
        }
        #expect(rig.voice.lastRefusal == nil)
        try await until("teardown") { !rig.voice.hasOpenSession }
    }

    @Test("The engine learns when a Confirm card waits, and when it is gone")
    func confirmNotes() async throws {
        let rig = LocalEngineRig()
        try await rig.openLatched()
        let request = VoiceConfirmRequest(appTool: "test", title: "Start Codex?", summary: ["One"])
        let answer = Task { await rig.voice.confirm(request) }
        try await until("card") { await rig.asks(.note(.confirmCard(isWaiting: true))) == 1 }
        rig.confirm.click(.cancel)
        #expect(await answer.value == .cancel)
        try await until("gone") { await rig.asks(.note(.confirmCard(isWaiting: false))) == 1 }
        await rig.voice.close()
    }
}

@Suite("Voice engine selection")
struct VoiceEngineSelectionTests {
    @Test("GPT-Live is the standard; an older macOS never gets the local engine")
    func preference() {
        #expect(VoicePreferences.engine(saved: nil, isLocalSupported: true) == .gptLive)
        #expect(VoicePreferences.engine(saved: "local", isLocalSupported: true) == .local)
        #expect(VoicePreferences.engine(saved: "local", isLocalSupported: false) == .gptLive)
        #expect(VoicePreferences.engine(saved: "other", isLocalSupported: true) == .gptLive)
    }

    @Test("The voice of this Mac and the stop by voice are off until the user sets them")
    func localPreferences() {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-engine-preferences")
        defer { TestDefaultsSuite.remove(suite) }
        let preferences = VoicePreferences(suiteName: suite)
        #expect(preferences.engine == .gptLive)
        #expect(preferences.localVoiceID == nil)
        #expect(!preferences.localBargeIn)
        let defaults = UserDefaults(suiteName: suite)
        defaults?.set("", forKey: "voice.local.voiceID")
        #expect(preferences.localVoiceID == nil)
        defaults?.set("com.apple.voice.compact.en-US.Samantha", forKey: "voice.local.voiceID")
        defaults?.set(true, forKey: "voice.local.bargeIn")
        #expect(preferences.localVoiceID == "com.apple.voice.compact.en-US.Samantha")
        #expect(preferences.localBargeIn)
    }

    @Test("The local engine is the one of this Mac, and an older macOS never gets GPT-Live")
    func noSilentChange() throws {
        let context = VoiceEngineContext(
            kind: .local, apiKey: "test-key", preferences: VoicePreferences(suiteName: "unused"),
            supportsBargeIn: { false }, agentNames: { [] })
        if #available(macOS 26, *) {
            #expect(try VoiceEngineContext.live(context) is VoiceTextEngine)
        } else {
            #expect(throws: VoiceError.localEngineFailed) { try VoiceEngineContext.live(context) }
        }
    }
}
