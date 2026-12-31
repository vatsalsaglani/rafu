import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("An answer from a view in the message field")
@MainActor
struct ChatAnswerTests {
    private let model = ChatScreenModel()
    private let agents = ChatFixtures.agents
    private let claude = ChatFixtures.claude.id
    private let codex = ChatFixtures.codex.id
    private let row = ChatRow.ID.activity(ChatFixtures.events([.notice("q")])[0].id)
    private static let flat =
        #"For "Which look do you want for views in replies?" I choose a: Flat."#
    private static let card =
        #"For "Which look do you want for views in replies?" I choose b: Quiet card."#

    private func answers(_ block: ChatViewBlock) throws -> [ChatViewBlock.Answer] {
        guard case .choice(let answers) = block.content else {
            throw CocoaError(.coderInvalidValue)
        }
        return answers
    }

    private func put(_ index: Int, of lines: [String]? = nil) throws {
        let question =
            try lines.map { try ChatViewSamples.view($0).block }
            ?? ChatViewSamples.sample(.choice).block
        try model.putAnswer(answers(question)[index], to: question, in: row, of: claude)
    }

    private func marked() -> String? { marked(model) }

    // MARK: The text

    @Test("A click writes the draft, a second one changes it, and a text of the user stays")
    func text() throws {
        try put(0)
        #expect(model.draft == Self.flat)
        #expect(marked() == "a")
        try put(1)
        #expect(model.draft == Self.card)
        #expect(marked() == "b")
        try put(1)
        #expect(model.draft == Self.card)

        model.draft = "First the tests.\n" + Self.card + " Thanks"
        #expect(marked() == "b")
        try put(0)
        #expect(model.draft == "First the tests.\n" + Self.flat + " Thanks")
        model.removeAnswer()
        #expect(model.draft == "First the tests. Thanks")
        #expect(model.answer == nil)
        try put(1)
        #expect(model.draft == "First the tests. Thanks\n" + Self.card)
        model.removeAnswer()
        #expect(model.draft == "First the tests. Thanks")

        // The user changed the answer, so it is a text of the user.
        model.draft = Self.card.replacing("card", with: "cards")
        #expect(model.answer == nil)
        let own = model.draft
        try put(0)
        #expect(model.draft == own + "\n" + Self.flat)
    }

    @Test("The number of a sound goes at the end, and another number takes its place")
    func soundNumber() throws {
        func put(_ number: Int, _ name: String) throws {
            try model.putAnswer(
                ChatAnswer(
                    text: ChatAnswerDraft.soundText(number: number, name: name),
                    title: "Five voices", source: .sound, card: claude))
        }
        model.draft = "This one, please:"
        try put(3, "cedar.wav")
        #expect(model.draft == "This one, please:\nNumber 3 (cedar.wav)")
        try put(4, "dune.wav")
        #expect(model.draft == "This one, please:\nNumber 4 (dune.wav)")
        #expect(model.answer?.source == .sound && model.answer?.card == claude)
    }

    @Test("The answer goes to the agent that asked, also from another chat")
    func target() throws {
        model.open(claude)
        try put(0)
        #expect(model.route(in: agents) == .openAgent(ChatFixtures.claude))
        model.open(codex)
        #expect(model.route(in: agents) == .direct(ChatFixtures.claude))
        model.draft = "@codex look\n" + Self.flat
        #expect(model.route(in: agents).target?.id == claude)
        // Only the user can choose another one, in the menu of the board.
        model.address(nil)
        #expect(model.answer == nil)
        #expect(model.route(in: agents).target?.id == codex)
    }

    @Test("An @name or a file in the answer or in the question makes no draft")
    func refused() throws {
        for lines in [
            ["choice: Who?", "a | Ask @codex", "b | No"],
            ["choice: Shall @codex do it?", "a | Yes", "b | No"],
            ["choice: Which file?", "a | Read @/etc/hosts", "b | No"],
        ] {
            #expect(throws: ChatAnswerDraftError.self) { try put(0, of: lines) }
        }
        #expect(throws: ChatAnswerDraftError.self) {
            try model.putAnswer(
                ChatAnswer(
                    text: "/clear", title: "T",
                    source: .choice(
                        row: row, question: ChatViewSamples.sample(.choice).block, id: "a"),
                    card: claude))
        }
        #expect(model.draft.isEmpty)
        #expect(model.answer == nil)
    }

    @Test("The form of a rich view uses the same path")
    func form() throws {
        let name = try #require(ChatViewName(rawValue: "k7m2q-9xdp4"))
        for value in ["Beta", "Stable"] {
            let text = try ChatAnswerDraft.text(
                title: "Release", fields: [.init(label: "Channel", value: .text(value))])
            try model.putAnswer(
                ChatAnswer(text: text, title: "Release", source: .view(name), card: claude))
        }
        #expect(model.draft == #"My answer to "Release": Channel: Stable."#)
        #expect(model.answer?.source == .view(name))
    }

    // MARK: The voice

    @Test("The voice does not send an answer, does not change it, and does not remove it")
    func voice() throws {
        func write(_ mode: VoiceChatDraftRequest.Mode = .replace) -> ChatVoiceDraft.Place {
            model.write(
                .init(
                    text: "Fix it.", mode: mode, position: 1, card: claude, turn: 1,
                    isVisible: true))
        }
        func sendGuard() -> ChatScreenModel.VoiceSendGuard {
            model.voiceSendGuard(turn: 99, isVisible: true, agents: agents)
        }
        try put(0)
        #expect(sendGuard() == .nothing)
        #expect(!model.isVoiceDraft)
        #expect(write() == .held)
        #expect(write(.append) == .held)
        #expect(model.clearVoice() == 2)
        #expect(model.clearVoice() == nil)
        #expect(model.draft == Self.flat)

        // An answer below a message of the voice makes all of it a text of the user.
        model.draft = ""
        #expect(write() == .field)
        #expect(sendGuard() == .ready)
        try put(1)
        #expect(model.draft == "Fix it.\n" + Self.card)
        #expect(sendGuard() == .nothing)
        #expect(!model.isVoiceDraft)
    }

    @Test("An answer stops a send by voice that waits")
    func hold() async throws {
        _ = model.write(
            .init(
                text: "Fix it.", mode: .replace, position: 1, card: claude, turn: 1,
                isVisible: true))
        async let end = model.holdVoiceSend { _ in try await Task.sleep(for: .seconds(600)) }
        try await until("hold") { model.voice.hold != nil }
        try put(0)
        #expect(await end == .changed)
    }

    // MARK: The state of a question

    private static let old: [String] = ["choice: Go on?", "a | Yes", "b | No"]

    private func reply(_ lines: [String]? = nil) throws -> ChatEvent.Kind {
        let sample = try lines.map(ChatViewSamples.view) ?? ChatViewSamples.sample(.choice)
        return .agentReply(text: "Some words.\n\n" + sample.source)
    }

    /// The state of each question, as a new start of Rafu makes it.
    private func states(
        _ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = [], draft: ChatAnswer? = nil
    ) -> [ChatViewChoiceState] {
        let events = ChatFixtures.events(kinds)
        var replies: [ChatEvent.ID: ChatReadReply] = [:]
        for event in events {
            if case .agentReply(let text) = event.kind {
                replies[event.id] = ChatReadReply(source: text, program: nil)
            }
        }
        let content = ChatRowMapper(events: events, pending: pending).content(replies: replies)
        return content.rows.flatMap { row in
            row.parts.compactMap { part -> ChatViewChoiceState? in
                guard case .view(let block, _) = part, block.kind == .choice else { return nil }
                return content.turn.choice(block, in: row.id, draft: draft)
            }
        }
    }

    private func user(_ text: String) -> ChatEvent.Kind {
        .userMessage(text: text, attachments: [])
    }

    @Test("Answered, earlier and open come from the conversation itself")
    func state() throws {
        let question = try reply()
        #expect(states([question]) == [.open(marked: nil)])
        #expect(states([question, user(Self.card)]) == [.answered("b")])
        #expect(states([question, user("Hello. " + Self.card)]) == [.answered("b")])
        #expect(states([question, user("First the tests")]) == [.earlier])
        // The last question is open, also when an earlier one has the same words.
        #expect(
            states([question, user(Self.flat), question]) == [.answered("a"), .open(marked: nil)])
        #expect(
            states([question, user("No"), question, user(Self.card)]) == [.earlier, .answered("b")]
        )
        #expect(
            states([question, try reply(Self.old)]) == [.earlier, .open(marked: nil)])
        // A message before the question answers nothing.
        #expect(states([user(Self.card), question]) == [.open(marked: nil)])
    }

    @Test("A sent answer shows at once, and one that did not go leaves the question open")
    func pending() throws {
        let question = try reply()
        func message(
            _ state: ChatPendingMessage.State, _ author: ChatPendingMessage.Author = .user
        ) -> [ChatPendingMessage] {
            [
                ChatPendingMessage(
                    text: Self.flat, author: author, sentAt: ChatFixtures.time(50), state: state)
            ]
        }
        #expect(states([question], pending: message(.waiting)) == [.answered("a")])
        #expect(states([question], pending: message(.held(.stopped))) == [.answered("a")])
        #expect(states([question], pending: message(.notSent("x"))) == [.open(marked: nil)])
        #expect(
            states([question], pending: message(.waiting, .agent(cardID: UUID(), name: "Codex")))
                == [.earlier])
    }

    // MARK: The state of the form in a rich view

    private static let formAnswer = "My answer to \"Release\": Channel: Beta."

    /// The views whose form has an answer, as a new start of Rafu finds them.
    private func answered(
        _ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = []
    ) -> Set<String> {
        let events = ChatFixtures.events(kinds)
        var replies: [ChatEvent.ID: ChatReadReply] = [:]
        for event in events {
            if case .agentReply(let text) = event.kind {
                replies[event.id] = ChatReadReply(source: text, program: nil)
            }
        }
        let content = ChatRowMapper(events: events, pending: pending).content(replies: replies)
        return Set(content.turn.answeredViews.map(\.rawValue))
    }

    private func view(_ name: String, _ title: String = "Release") -> ChatEvent.Kind {
        .agentReply(text: "Select.\n\n```rafu\nview: \(title)\n\(name)\n```\n")
    }

    @Test("A form is sent when a later message of the user has its answer")
    func formState() {
        let (one, two) = ("aaaaa-22222", "bbbbb-33333")
        let answer = user(Self.formAnswer)
        #expect(answered([view(one)]) == [])
        #expect(answered([view(one), answer]) == [one])
        #expect(answered([view(one), user("Later")]) == [])
        #expect(answered([view(one, "Other"), answer]) == [])
        // Only a view before the message, and the last one with the title.
        #expect(answered([answer, view(one)]) == [])
        #expect(answered([view(one), answer, view(two)]) == [one])
        #expect(answered([view(one), view(two), answer]) == [two])
        #expect(answered([view(one), view(two), answer, answer]) == [two])
        // An answer in a later turn is still an answer.
        #expect(answered([view(one), user("First the tests"), answer]) == [one])
    }

    @Test("A sent answer closes the form at once, and one that did not go does not")
    func pendingForm() {
        func message(
            _ state: ChatPendingMessage.State, _ author: ChatPendingMessage.Author = .user
        ) -> [ChatPendingMessage] {
            [
                ChatPendingMessage(
                    text: Self.formAnswer, author: author, sentAt: ChatFixtures.time(50),
                    state: state)
            ]
        }
        let one = "aaaaa-22222"
        #expect(answered([view(one)], pending: message(.waiting)) == [one])
        #expect(answered([view(one)], pending: message(.held(.stopped))) == [one])
        #expect(answered([view(one)], pending: message(.notSent("x"))) == [])
        #expect(
            answered(
                [view(one)], pending: message(.waiting, .agent(cardID: UUID(), name: "Codex")))
                == [])
    }

    @Test("Undo of a send brings the answer and its mark back")
    func undoneSend() throws {
        try put(0)
        let sender = ChatFixtureSender()
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        model.open(codex)
        _ = model.send(agents: agents, board: board, session: WorkspaceSession(), sender: sender)
        #expect(sender.sent.map(\.text) == [Self.flat])
        #expect(sender.sent.map(\.card) == [claude])
        #expect(model.answer == nil)
        model.draft = Self.flat
        #expect(marked() == "a")
    }

    // MARK: In the window

    /// The chat screen with a question of Claude Code, in a window that never shows.
    @MainActor
    private final class Screen {
        let model = ChatScreenModel()
        let sender = ChatFixtureSender()
        let rig: ChatViewRig
        let agent = ChatFixtures.agent(
            "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done)

        init(_ kinds: [ChatEvent.Kind]) {
            let conversation = ChatFixtureConversation(events: ChatFixtures.events(kinds))
            rig = ChatViewRig(
                width: 800, height: 700,
                EnsembleChatScreen(
                    board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                    session: WorkspaceSession(), panel: ChatPanelSelection(),
                    services: .fixture(
                        directory: ChatFixtureDirectory([agent]),
                        conversations: ChatFixtureConversations([agent.id: conversation]),
                        sender: sender),
                    keptModel: model))
        }

        var window: NSWindow { rig.hosting.window! }

        var field: ChatMessageTextField? {
            func find(_ view: NSView) -> ChatMessageTextField? {
                (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
            }
            return find(rig.hosting)
        }

        func words(with wanted: String) async throws -> [String] {
            for _ in 0..<100 {
                let words = await rig.words()
                if words.contains(where: { $0.contains(wanted) }) { return words }
            }
            Issue.record("no \(wanted)")
            return []
        }

        func key(_ code: UInt16, _ characters: String, isRepeat: Bool = false) throws {
            for type in isRepeat ? [NSEvent.EventType.keyDown] : [.keyDown, .keyUp] {
                window.sendEvent(
                    try #require(
                        NSEvent.keyEvent(
                            with: type, location: .zero, modifierFlags: [], timestamp: 0,
                            windowNumber: window.windowNumber, context: nil,
                            characters: characters, charactersIgnoringModifiers: characters,
                            isARepeat: isRepeat, keyCode: code)))
            }
        }
    }

    private static let row = "a, Flat, no box, part of the text"

    @Test("A press writes one undo step, moves the keyboard to the field and sends nothing")
    func press() async throws {
        let screen = Screen([try reply()])
        _ = try await screen.words(with: Self.row)
        #expect(screen.rig.press(Self.row))
        #expect(screen.model.draft == Self.flat)
        let editor = try #require(screen.field?.editor)
        #expect(editor.string == Self.flat)
        #expect(screen.sender.sent.isEmpty)
        let undo = try #require(editor.undoManager)
        #expect(await waitUntil { undo.groupingLevel == 0 })
        #expect(
            screen.rig.press("b, Quiet card, thin line, small head, recommended by Claude Code"))
        #expect(await waitUntil { undo.groupingLevel == 0 })
        #expect(editor.string == Self.card)
        undo.undo()
        #expect(editor.string == Self.flat)
        #expect(screen.model.answer?.text == Self.flat)
        undo.undo()
        #expect(editor.string.isEmpty)
        #expect(screen.model.answer == nil)
        undo.redo()
        #expect(screen.model.answer?.text == Self.flat)
        _ = try await screen.words(with: "This text has your answer to")
        #expect(screen.rig.press("Remove the answer from the message field"))
        #expect(screen.model.draft.isEmpty)
    }

    @Test("A refused answer shows a notice and writes nothing")
    func notice() async throws {
        let screen = Screen([try reply(["choice: Who?", "a | Ask @codex", "b | Nobody"])])
        _ = try await screen.words(with: "a, Ask @codex")
        #expect(screen.rig.press("a, Ask @codex"))
        _ = try await screen.words(with: "This answer has an @name.")
        #expect(screen.model.draft.isEmpty)
    }

    @Test("Tab reaches the answers; Space and Return choose; a held Return does not send")
    func keys() async throws {
        for (code, characters) in [(UInt16(49), " "), (36, "\r")] {
            let screen = Screen([try reply()])
            _ = try await screen.words(with: Self.row)
            let field = try #require(screen.field)
            #expect(screen.window.makeFirstResponder(field))
            var isChosen = false
            for _ in 0..<40 where !isChosen {
                try screen.key(48, "\t")
                await PreviewRig.settle(screen.rig.hosting, 2)
                guard field.editor == nil else { continue }
                try screen.key(code, characters)
                await PreviewRig.settle(screen.rig.hosting, 2)
                isChosen = !screen.model.draft.isEmpty
            }
            #expect(isChosen)
            #expect(screen.model.draft == Self.flat)
            #expect(field.editor != nil)
            #expect(screen.sender.sent.isEmpty)
            try screen.key(36, "\r", isRepeat: true)
            #expect(screen.sender.sent.isEmpty)
            #expect(screen.model.draft == Self.flat)
            try screen.key(36, "\r")
            #expect(screen.sender.sent.map(\.text) == [Self.flat])
        }
    }

    /// Off the screen, SwiftUI does not move its focus from one view to the next
    /// with Tab. The arrows of the rows do not need that.
    @Test("The arrows go to the other answers")
    func arrows() async throws {
        let screen = Screen([try reply()])
        _ = try await screen.words(with: Self.row)
        for (count, answer) in [(0, "a"), (1, "b"), (2, "c"), (3, "c")] {
            screen.model.draft = ""
            #expect(screen.window.makeFirstResponder(try #require(screen.field)))
            try screen.key(48, "\t")
            await PreviewRig.settle(screen.rig.hosting, 2)
            for _ in 0..<count {
                try screen.key(125, "\u{F701}")
                await PreviewRig.settle(screen.rig.hosting, 2)
            }
            try screen.key(36, "\r")
            #expect(marked(screen.model) == answer)
        }
    }

    @Test("The words of the chip reach 4.5:1 on its tint, in each theme")
    func contrast() {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let ui = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark).ui
            for agent in ChatFixtures.agents {
                let hex = ChatAgentTint.hex(for: agent.cli, ui: ui, isDark: true)
                let chip = ChatTone(hex: ui.elevatedBackground).mixed(
                    with: ChatTone(hex: hex), 0.1)
                #expect(ChatTone(hex: ui.textPrimary).contrast(with: chip) >= 4.5, "\(choice)")
                #expect(ChatTone(hex: ui.textSecondary).contrast(with: chip) >= 3, "\(choice)")
            }
        }
    }

    private func marked(_ model: ChatScreenModel) -> String? {
        if case .choice(_, _, let id)? = model.answer?.source { id } else { nil }
    }
}
