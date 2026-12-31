import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Two windows with one Ensemble each, and a voice session with fakes: no key,
/// no microphone, no network, no terminal.
@MainActor
private final class ChatVoiceFixture {
    struct Window {
        let workspace: WorkspaceSession
        let board: CanvasBoardState
        let model: ChatScreenModel
    }

    let first: Window
    let second: Window
    let rig = VoiceFieldRig()
    var transport: ScriptedLiveTransport { rig.transport }
    var confirm: ConfirmProbe { rig.confirm }
    var voice: VoiceSession { rig.voice }
    let sender = ChatFixtureSender()
    let directory = ChatFixtureDirectory()
    /// The window in front.
    var front: Window {
        didSet { showFront() }
    }
    var isVisible = true
    /// Ends the time to stop. Nil: it ends at once.
    var gate: (@MainActor () async throws -> Void)?
    var readiness: ChatTerminalReadiness.State? = .ready

    private let folder = FileManager.default.temporaryDirectory.appending(
        path: "rafu-voice-chat-\(UUID().uuidString)")

    init() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let folder = folder
        func window(_ title: String) async throws -> Window {
            let workspace = WorkspaceSession(
                restorationStore: WorkspaceRestorationStore(
                    defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.voice-chat-restoration"),
                    bookmarkMaker: { _ in throw CancellationError() }),
                closeSaveTracker: WorkspaceCloseSaveTracker(),
                canvasStore: WorkspaceCanvasStore(
                    persistence: CanvasPersistenceStore(directory: folder.appending(path: "state"))
                ))
            #expect(await workspace.canvas.configure(root: folder))
            let board = try #require(await workspace.canvas.create(title: title))
            return Window(workspace: workspace, board: board, model: ChatScreenModel())
        }
        first = try await window("Parser work")
        second = try await window("Docs")
        front = first
        showFront()
        for window in [first, second] {
            window.model.updateConversations(
                agents: directory.entries, board: window.board.id,
                provider: ChatFixtureConversations([:]))
        }
    }

    private func showFront() {
        rig.target = VoiceTarget(session: front.workspace, board: front.board)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private var effects: VoiceChatEffects {
        let services = EnsembleChatServices.fixture(directory: directory, sender: sender)
        return VoiceChatEffects(
            services: { services },
            model: { [self] in $0 === second.board ? second.model : first.model },
            sender: { [sender] _, _ in sender },
            isVisible: { [self] _ in isVisible },
            sleep: { [self] _ in try await gate?() },
            readiness: { [self] _, _, _ in readiness })
    }

    @discardableResult
    func run(_ name: String, _ arguments: String = "{}") async -> VoiceToolOutcome {
        await VoiceChatEffects.$override.withValue(effects) {
            await VoiceToolExecutor.run(name: name, argumentsJSON: arguments, host: voice)
        }
    }

    func open() async throws {
        voice.toggleLatched()
        try await until { voice.blobState == .listeningLatched }
    }

    func turn() async throws { try await rig.turn() }
}

@MainActor private func json(_ outcome: VoiceToolOutcome) throws -> [String: Any] {
    try #require(
        try JSONSerialization.jsonObject(with: Data(outcome.output.utf8)) as? [String: Any])
}

@Suite("Voice chat tools in the app")
@MainActor
struct VoiceChatToolTests {
    private static let write = #"{"text":"Fix the parser test.","to":"Codex"}"#

    @Test("Agent control Off refuses all three; Ask and Allow write with no Confirm card")
    func modes() async throws {
        let fixture = try await ChatVoiceFixture()
        fixture.first.board.setAgentControlMode(.off)
        for name in VoiceChatTools.area.tools.map(\.name) {
            #expect(await fixture.run(name, Self.write).summary == "agent_control_off")
        }
        #expect(fixture.first.model.draft.isEmpty)
        for mode in [CanvasAgentControlMode.ask, .allow] {
            fixture.first.board.setAgentControlMode(mode)
            #expect(
                try json(await fixture.run("chat_draft_write", Self.write))["placed"] as? String
                    == "field")
        }
        #expect(fixture.confirm.requests.isEmpty)
    }

    @Test("No reply holds a text of the field, and typed text stays")
    func privacy() async throws {
        let fixture = try await ChatVoiceFixture()
        let model = fixture.first.model
        model.draft = "my secret plan"
        var outcomes = [
            await fixture.run("chat_draft_write", Self.write),
            await fixture.run("chat_draft_write", #"{"text":"More","mode":"append"}"#),
            await fixture.run("chat_draft_send"),
        ]
        #expect(outcomes.map(\.summary) == ["placed: waiting", "placed: waiting", "user_text"])
        outcomes += [
            await fixture.run("chat_draft_clear"), await fixture.run("chat_draft_clear"),
        ]
        #expect(outcomes.suffix(2).map(\.summary) == ["removed 2", "user_text"])
        #expect(model.draft == "my secret plan")
        for outcome in outcomes {
            let all = outcome.output + outcome.summary + (outcome.message ?? "")
            #expect(!all.contains("secret") && !all.contains("parser test"))
        }
        #expect(fixture.sender.sent.isEmpty)
    }

    @Test("An answer from a view is a text of the user: the voice does not send it")
    func answerFromView() async throws {
        let fixture = try await ChatVoiceFixture()
        let model = fixture.first.model
        let text = try ChatAnswerDraft.text(
            title: "Release", fields: [.init(label: "Channel", value: .text("Beta"))])
        try await fixture.open()
        try await fixture.turn()
        try model.putAnswer(
            ChatAnswer(
                text: text, title: "Release",
                source: .view(try #require(ChatViewName(rawValue: "k7m2q-9xdp4"))),
                card: ChatFixtures.codex.id))
        try await fixture.turn()
        for arguments in ["{}", #"{"all":true}"#] {
            #expect(await fixture.run("chat_draft_send", arguments).summary == "user_text")
        }
        #expect(await fixture.run("chat_draft_clear").summary == "user_text")
        #expect(model.draft == text)
        #expect(fixture.sender.sent.isEmpty)
        await fixture.voice.close()
    }

    @Test("A send needs a later turn; then it goes through the sender with no Confirm card")
    func send() async throws {
        let fixture = try await ChatVoiceFixture()
        #expect(await fixture.run("chat_draft_send").summary == "nothing_to_send")
        try await fixture.open()
        try await fixture.turn()
        await fixture.run("chat_draft_write", Self.write)
        #expect(await fixture.run("chat_draft_send").summary == "not_heard")
        #expect(fixture.sender.sent.isEmpty)
        try await fixture.turn()
        let sent = await fixture.run("chat_draft_send")
        #expect(try json(sent)["to"] as? String == "Codex")
        #expect(sent.summary == "sent")
        #expect(fixture.sender.sent.map(\.text) == ["Fix the parser test."])
        #expect(fixture.sender.sent.map(\.card) == [ChatFixtures.codex.id])
        #expect(fixture.confirm.requests.isEmpty)
        #expect(fixture.first.model.draft.isEmpty)
        await fixture.voice.close()
    }

    @Test("A turn that began with no speech of the user sends nothing")
    func updateTurn() async throws {
        let fixture = try await ChatVoiceFixture()
        try await fixture.open()
        try await fixture.turn()
        await fixture.run("chat_draft_write", Self.write)
        // Rafu speaks an update of an agent, and the service starts a turn.
        try await fixture.rig.turnWithNoSpeech()
        #expect(await fixture.run("chat_draft_send").summary == "not_heard")
        #expect(fixture.sender.sent.isEmpty)
        try await fixture.turn()
        #expect(await fixture.run("chat_draft_send").summary == "sent")
        await fixture.voice.close()
    }

    @Test("A hand edit, a hidden field, a held agent and a refusal each say so")
    func sendAnswers() async throws {
        let fixture = try await ChatVoiceFixture()
        let model = fixture.first.model
        try await fixture.open()
        await fixture.run("chat_draft_write", Self.write)
        try await fixture.turn()
        fixture.isVisible = false
        #expect(await fixture.run("chat_draft_send").summary == "not_shown")
        fixture.isVisible = true
        fixture.sender.refusal = "The terminal is full."
        let refused = await fixture.run("chat_draft_send")
        #expect(refused.summary == "refused")
        #expect(refused.message == "The terminal is full.")
        #expect(model.draft == "Fix the parser test.")
        fixture.sender.refusal = nil
        fixture.sender.hold = .stopped
        #expect(await fixture.run("chat_draft_send").summary == "held")
        await fixture.run("chat_draft_write", Self.write)
        try await fixture.turn()
        model.draft += " Please"
        #expect(await fixture.run("chat_draft_send").summary == "changed")
        #expect(fixture.sender.sent.count == 1)
        await fixture.voice.close()
    }

    @Test("Escape, the end of the session and Agent control Off stop a send that waits")
    func stops() async throws {
        let fixture = try await ChatVoiceFixture()
        let model = fixture.first.model
        try await fixture.open()
        await fixture.run("chat_draft_write", Self.write)
        try await fixture.turn()
        fixture.gate = { try await Task.sleep(for: .seconds(600)) }
        func held(_ stop: () async -> Void) async throws -> VoiceToolOutcome {
            async let outcome = fixture.run("chat_draft_send")
            try await until("hold") { model.voice.hold != nil }
            await stop()
            return await outcome
        }
        let escape = try await held { _ = model.stopVoiceSend(isEscape: true, isReturn: false) }
        #expect(escape.summary == "cancelled")
        let off = try await held {
            fixture.first.board.setAgentControlMode(.off)
            model.endVoiceHold(.done)
        }
        #expect(off.summary == "agent_control_off")
        fixture.first.board.setAgentControlMode(.allow)
        let closed = try await held { await fixture.voice.close() }
        #expect(closed.summary == "cancelled")
        #expect(fixture.sender.sent.isEmpty)
        #expect(model.draft == "Fix the parser test.")
    }

    @Test("Send all: each message comes into the field and gets its own time to stop")
    func sendAll() async throws {
        let fixture = try await ChatVoiceFixture()
        try await fixture.open()
        await fixture.run("chat_draft_write", Self.write)
        await fixture.run(
            "chat_draft_write", #"{"text":"Write the changelog.","to":"Grok","position":2}"#)
        try await fixture.turn()
        // This one is from the turn that also sends, so nobody read it yet.
        await fixture.run(
            "chat_draft_write", #"{"text":"Tell me when.","to":"Claude","position":3}"#)
        var texts: [String] = []
        fixture.gate = { texts.append(fixture.first.model.draft) }
        let outcome = await fixture.run("chat_draft_send", #"{"all":true}"#)
        #expect(texts == ["Fix the parser test.", "Write the changelog."])
        #expect(fixture.sender.sent.map(\.text) == texts)
        #expect(try json(outcome)["left"] as? Int == 1)
        #expect(fixture.first.model.draft == "Tell me when.")
        fixture.gate = nil
        #expect(await fixture.run("chat_draft_send").summary == "not_heard")
        await fixture.voice.close()
    }

    @Test("Two agents with one name: Rafu asks and does not guess")
    func ambiguous() async throws {
        let fixture = try await ChatVoiceFixture()
        let one = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let two = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        fixture.directory.entries = [one, two, ChatFixtures.codex]
        try await fixture.open()
        let asked = await fixture.run("chat_draft_write", #"{"text":"Rebase.","to":"Claude"}"#)
        let reply = try json(asked)
        #expect(reply["error"] as? String == "ambiguous")
        let candidates = try #require(reply["candidates"] as? [[String: String]])
        #expect(candidates.map { $0["name"] } == ["Claude Code 1", "Claude Code 2"])
        let model = fixture.first.model
        #expect(model.draft == "Rebase.")
        #expect(model.route(in: fixture.directory.entries) == .ambiguous([one, two]))
        try await fixture.turn()
        #expect(await fixture.run("chat_draft_send").summary == "changed")
        await fixture.run("chat_draft_write", #"{"text":"Rebase.","to":"claude code 2"}"#)
        #expect(model.route(in: fixture.directory.entries).target?.id == two.id)
        #expect(
            await fixture.run("chat_draft_write", #"{"text":"Go","to":"Nobody"}"#).summary
                == "no_agent")
        await fixture.voice.close()
    }

    @Test("A guess that ends at a word boundary acts at once; one cut mid-word still asks")
    func guessedName() async throws {
        let fixture = try await ChatVoiceFixture()
        let one = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let ship = ChatFixtures.agent("Ship notes", cli: .grokBuild, program: .grokBuild)
        fixture.directory.entries = [one, ship, ChatFixtures.codex]
        try await fixture.open()
        // "Claude" ends where the word "Claude" of "Claude Code" ends: one
        // candidate, so the tool acts at once.
        #expect(
            try json(await fixture.run("chat_draft_write", #"{"text":"Rebase.","to":"Claude"}"#))[
                "placed"] as? String == "field")
        // "Cla" is cut inside the word: the tool must ask, even with one
        // candidate, and it writes nothing.
        let asked = await fixture.run("chat_draft_write", #"{"text":"Go.","to":"Cla"}"#)
        let reply = try json(asked)
        #expect(reply["error"] as? String == "ambiguous")
        let candidates = try #require(reply["candidates"] as? [[String: String]])
        #expect(candidates.map { $0["name"] } == ["Claude Code"])
        #expect(fixture.first.model.draft == "Rebase.")
        // "Grok Build" is the program name of "Ship notes": one candidate by
        // the program alone, so the tool acts at once, with no "ambiguous"
        // error and no need to ask which one.
        let shipReply = try json(
            await fixture.run("chat_draft_write", #"{"text":"Ship it.","to":"Grok Build"}"#))
        #expect(shipReply["status"] as? String == "ok")
        #expect(shipReply["to"] as? String == "Ship notes")
        await fixture.voice.close()
    }

    @Test("Every string of the hint list finds its own agent, word for word")
    func hintNamesResolveToOneAgentEach() async throws {
        let fixture = try await ChatVoiceFixture()
        let titled = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
        let one = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let two = ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode)
        let entries = [titled, one, two]
        fixture.directory.entries = entries
        let conversation = ChatFixtureConversation()
        conversation.title = "A quiet, release note"
        fixture.first.model.updateConversations(
            agents: entries, board: fixture.first.board.id,
            provider: ChatFixtureConversations([titled.cardID: conversation]))
        let agents = fixture.first.model.titled(entries)
        let board = fixture.first.board
        for (agent, hint) in zip(agents, ChatVoiceTarget.hintNames(agents)) {
            let resolved = ChatVoiceTarget.resolve(named: hint, in: agents, board: board)
            #expect(resolved.isExact, "\(hint) should match word for word")
            #expect(resolved.matches.map(\.id) == [agent.id], "\(hint) should find only its agent")
        }
    }

    @Test(
        "The clicked field gets the message; without a click the front window; a closed one falls back"
    )
    func windows() async throws {
        let fixture = try await ChatVoiceFixture()
        try await fixture.open()
        await fixture.run("chat_draft_write", #"{"text":"One","to":"Codex"}"#)
        #expect(fixture.first.model.draft == "One")
        // A click in the other window moves the voice and opens no session.
        fixture.voice.talk(on: fixture.second.board, in: fixture.second.workspace)
        #expect(fixture.voice.isFor(fixture.second.board))
        #expect(!fixture.voice.isFor(fixture.first.board))
        #expect(fixture.voice.blobState == .listeningLatched)
        #expect(fixture.transport.sent(type: "session.start").count == 1)
        await fixture.run("chat_draft_write", #"{"text":"Two","to":"Codex"}"#)
        #expect(fixture.second.model.draft == "Two")
        #expect(fixture.first.model.draft == "One")
        await fixture.second.workspace.closeCanvas(fixture.second.board.id, discarding: true).value
        await fixture.run("chat_draft_write", #"{"text":"Three","to":"Codex"}"#)
        #expect(fixture.first.model.draft == "Three")
        #expect(fixture.voice.composeBoard == nil)
        await fixture.voice.close()
    }

    @Test("terminal_send to an agent is refused in Ask and Allow; the answer to a dialog passes")
    func terminalSend() async throws {
        let fixture = try await ChatVoiceFixture()
        let board = fixture.first.board
        try board.add(title: "Codex", content: .terminal(groupID: TerminalGroupID()))
        let card = try #require(board.cards.first)
        func entry(_ status: AgentCardStatus) -> ChatAgentEntry {
            ChatAgentEntry(
                cardID: card.id, controllerID: UUID(), name: "Codex", mention: "@codex",
                cli: .codex, program: .codex, status: status, startedBy: .user, runState: .running,
                startedProgram: .codex, isAgentSeen: true)
        }
        let line = #"{"node_id":"Codex","text":"Run the tests"}"#
        fixture.directory.entries = [entry(.done)]
        for mode in [CanvasAgentControlMode.ask, .allow] {
            board.setAgentControlMode(mode)
            #expect(await fixture.run("terminal_send", line).summary == "use_message_field")
            #expect(
                await fixture.run(
                    "terminal_send", #"{"node_id":"Codex","command":["Run","the","tests"]}"#
                ).summary == "use_message_field")
        }
        #expect(fixture.confirm.requests.isEmpty)
        fixture.directory.entries = [entry(.needsYou(.approval))]
        #expect(await fixture.run("terminal_send", line).summary != "use_message_field")
        // The Ensemble tools use the front window, not the clicked field.
        fixture.directory.entries = []
        #expect(await fixture.run("terminal_send", line).summary != "use_message_field")
    }

    @Test("When a line may go to a terminal")
    func terminalRule() {
        func needsField(
            _ state: ChatTerminalReadiness.State?, _ text: String?,
            _ status: AgentCardStatus? = .working
        ) -> Bool {
            VoiceTerminalSendGuard.needsField(status: status, state: state, text: text)
        }
        #expect(needsField(.ready, "1"))
        #expect(needsField(.ready, nil))
        #expect(!needsField(.approval, "2"))
        #expect(!needsField(.noAgent, nil))
        #expect(!needsField(.starting, "yes"))
        #expect(needsField(.starting, "Run the tests"))
        #expect(needsField(nil, "Go"))
        #expect(!needsField(nil, nil))
        #expect(!needsField(.ready, "Go", .needsYou(.approval)))
    }

    @Test("The new files of the field write no log")
    func noLog() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appending(path: "Sources/RafuApp/EnsembleChat/Screen")
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.contains("Voice") }
        #expect(files.count >= 2)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for word in ["print(", "NSLog(", "os_log", "Logger(", "TimelineView"] {
                #expect(!source.contains(word), "\(file.lastPathComponent): \(word)")
            }
        }
    }
}
