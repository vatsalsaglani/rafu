import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Message field: agents and sending")
@MainActor
struct CanvasMessageFieldTests {
    private static let agents = [
        MountedFieldBoard.Agent(
            name: "Orb redesign", cli: .claudeCode, status: .working,
            rect: .init(x: 0, y: 0, width: 400, height: 260)),
        .init(
            name: "Astra review", cli: .codex, status: .needsYou(.approval),
            rect: .init(x: 2_000, y: 900, width: 400, height: 260)),
    ]

    private func sender(_ mounted: MountedFieldBoard) -> CanvasMessageFieldSender {
        CanvasMessageFieldSender(
            state: mounted.field, model: mounted.model, services: mounted.services)
    }

    @Test("A message to an agent goes through the sender of the chat, and the board shows it")
    func existingAgent() async {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        #expect(await mounted.settle { mounted.board.visibleSize.width > 0 })
        let card = mounted.board.cards[1]
        let result = sender(mounted).send(
            "Look at this", attachments: [], to: card.id, on: mounted.board,
            session: mounted.session)
        guard case .sent = result else { return #expect(Bool(false), "\(result)") }
        #expect(mounted.sender.sent.map(\.text) == ["Look at this"])
        #expect(mounted.sender.sent.map(\.card) == [card.id])
        #expect(mounted.field.focusCard == card.id)
        #expect(mounted.field.messagedCard == card.id)
        // The whole card is above the field.
        let viewport = mounted.board.viewport
        let size = mounted.board.visibleSize
        #expect(card.rect.x * viewport.scale + viewport.x >= 0)
        #expect(
            (card.rect.y + card.rect.height) * viewport.scale + viewport.y
                <= size.height - CanvasMessageFieldMove.fieldHeight)
    }

    @Test("A refused message moves nothing")
    func refused() {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        mounted.sender.refusal = "No"
        let before = mounted.board.viewport
        #expect(
            sender(mounted).send(
                "Hi", attachments: [], to: mounted.board.cards[1].id, on: mounted.board,
                session: mounted.session) == .refused("No"))
        #expect(mounted.field.focusCard == nil)
        #expect(mounted.board.viewport == before)
    }

    @Test("A message that waits for an approval stays held, as in the chat")
    func held() {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        mounted.sender.hold = .approval
        let result = sender(mounted).send(
            "Later", attachments: [], to: mounted.board.cards[1].id, on: mounted.board,
            session: mounted.session)
        guard case .held(let message) = result else { return #expect(Bool(false), "\(result)") }
        #expect(message.state == .held(.approval))
        #expect(mounted.field.messagedCard == mounted.board.cards[1].id)
    }

    @Test("A new agent starts one time, by the send, and gets the message")
    func newAgent() throws {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        let field = mounted.field
        field.chooseNew(.codex)
        let placeholder = field.newCard
        mounted.model.open(placeholder)
        let agents = CanvasMessageFieldAgents(
            onBoard: mounted.directory.entries, state: field, model: mounted.model,
            standardProgram: .claudeCode)
        #expect(agents.all.count == 3)
        #expect(agents.open?.id == placeholder)
        #expect(agents.open?.name == "New Codex")
        #expect(agents.open?.cli == .codex)
        #expect(mounted.board.cards.count == 2, "A choice alone starts nothing")

        var started: [ConductorCLIID] = []
        var refuses = true
        var fieldSender = sender(mounted)
        fieldSender.start = { cli, _, board, _ in
            guard !refuses else { return .refused("No place") }
            started.append(cli)
            let card = CanvasCard(
                title: "Codex", rect: .init(x: 500, y: 0, width: 400, height: 260),
                content: .terminal(groupID: TerminalGroupID()))
            try? board.edit { $0.cards.append(card) }
            return .started(card.id)
        }
        func send(_ text: String) -> ChatSendResult {
            fieldSender.send(
                text, attachments: [], to: placeholder, on: mounted.board,
                session: mounted.session)
        }
        #expect(send("Hi") == .refused("No place"))
        #expect(field.newProgram == .codex, "The choice stays for a second try")
        refuses = false
        // What the sender would refuse must not start an agent.
        #expect(send(" \n ") == .refused(ChatMessageSender.emptyReason))
        #expect(send("a\u{1B}b") == .refused(ChatMessageSender.lineReason))
        #expect(started.isEmpty)

        _ = send("Review the diff")
        #expect(started == [.codex])
        let card = try #require(mounted.board.cards.last)
        #expect(mounted.sender.sent.map(\.card) == [card.id])
        #expect(mounted.conversations.fixture(card.id).pending.map(\.text) == ["Review the diff"])
        #expect(mounted.model.openCardID == card.id)
        #expect(field.messagedCard == card.id)
        #expect(field.newProgram == nil)
        #expect(field.newCard != placeholder, "A second send cannot start the same one again")
    }

    @Test("An empty Ensemble offers a new agent")
    func emptyBoard() {
        let model = ChatScreenModel()
        let agents = CanvasMessageFieldAgents(
            onBoard: [], state: CanvasMessageFieldState(), model: model,
            standardProgram: .antigravity)
        #expect(agents.open?.isNew == true)
        #expect(agents.open?.cli == .antigravity)
        #expect(
            CanvasMessageField.hint(agents.open)
                == "The agent starts in a terminal that you can see"
        )
    }

    @Test("The hint says why a message waits")
    func hints() {
        #expect(CanvasMessageField.hint(ChatFixtures.claude) == nil)
        #expect(
            CanvasMessageField.hint(ChatFixtures.neon) == "Answer the request on the card first")
        #expect(
            CanvasMessageField.hint(ChatFixtures.neon, hasReplies: true)
                == "Answer the request first")
        #expect(CanvasMessageField.hint(ChatFixtures.stopped) == "It starts when you send")
    }

    @Test("The agent list goes with the arrow keys")
    func menuKeys() {
        let (first, second) = (CanvasCardID(), CanvasCardID())
        let all = CanvasMessageFieldChoice.all(
            agents: [first, second], programs: [.claudeCode, .codex])
        func moved(_ move: CanvasMessageFieldChoice.Move, _ from: CanvasMessageFieldChoice?)
            -> CanvasMessageFieldChoice?
        {
            .moved(move, from: from, in: all)
        }
        #expect(moved(.down, nil) == .agent(first))
        #expect(moved(.down, .agent(first)) == .agent(second))
        #expect(moved(.down, .agent(second)) == .new(.claudeCode))
        #expect(moved(.down, .new(.claudeCode)) == .new(.claudeCode))
        #expect(moved(.right, .new(.claudeCode)) == .new(.codex))
        #expect(moved(.right, .new(.codex)) == .new(.codex))
        #expect(moved(.left, .new(.claudeCode)) == .new(.claudeCode))
        #expect(moved(.up, .new(.codex)) == .agent(second))
        #expect(moved(.up, .agent(first)) == .agent(first))
        #expect(CanvasMessageFieldChoice.moved(.up, from: nil, in: []) == nil)
    }

    @Test("Hide and show change the option, and nothing else")
    func toggle() {
        let name = TestDefaultsSuite.name("message-field")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(defaults: UserDefaults(suiteName: name)!)
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb"))
        let states = CanvasMessageFieldStates()
        let state = states.state(for: board)
        #expect(!settings.effective.boardMessageField)
        #expect(CanvasMessageFieldState.menuTitle(isShown: false) == "Show Message Field")

        CanvasMessageFieldState.toggle(on: board, settings: settings, states: states)
        #expect(settings.effective.boardMessageField)
        #expect(state.wantsKeys)
        #expect(!state.wasHidden)
        state.address(CanvasCardID())

        CanvasMessageFieldState.toggle(on: board, settings: settings, states: states)
        #expect(!settings.effective.boardMessageField)
        #expect(state.wasHidden)
        #expect(!state.wantsKeys)
        #expect(state.focusCard == nil)
        #expect(states.state(for: board) === state)
    }

    @Test("With no stored key the board has no field, no mascot and the plain empty state")
    func defaults() {
        let name = TestDefaultsSuite.name("message-field")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(defaults: UserDefaults(suiteName: name)!)
        #expect(CanvasCardAppearance(settings.effective) == CanvasCardAppearance())
        settings.set(.boardMascot, to: .flag(true))
        #expect(!CanvasCardAppearance(settings.effective).showsMascot, "Not without the field")
        settings.set(.boardMessageField, to: .flag(true))
        #expect(CanvasCardAppearance(settings.effective).showsMascot)
    }

    @Test("The board shows the card above the field at a size that the user can read")
    func move() throws {
        let rect = CanvasRect(x: 100, y: 50, width: 400, height: 260)
        let size = CGSize(width: 1_200, height: 800)
        var current = CanvasViewport()
        current.scale = 0.18
        let next = try #require(
            CanvasMessageFieldMove.viewport(toShow: rect, from: current, in: size))
        #expect(next.scale == 0.9)
        #expect(abs((rect.x + rect.width / 2) * next.scale + next.x - 600) < 0.01)
        #expect(abs((rect.y + rect.height / 2) * next.scale + next.y - 344) < 0.01)
        current.scale = 1
        let kept = try #require(
            CanvasMessageFieldMove.viewport(toShow: rect, from: current, in: size))
        #expect(kept.scale == 1)
        let big = CanvasRect(x: 0, y: 0, width: 4_000, height: 3_000)
        let fitted = try #require(
            CanvasMessageFieldMove.viewport(toShow: big, from: current, in: size))
        #expect(big.width * fitted.scale <= size.width)
        #expect(CanvasMessageFieldMove.viewport(toShow: rect, from: current, in: .zero) == nil)
    }
}

/// Real key events in the real board view.
@Suite("Message field: the keyboard", .serialized)
@MainActor
struct CanvasMessageFieldKeyTests {
    private static let agents = [
        MountedFieldBoard.Agent(
            name: "Orb redesign", cli: .claudeCode, status: .working,
            rect: .init(x: 40, y: 80, width: 400, height: 260))
    ]

    private func field(_ mounted: MountedFieldBoard) async throws -> ChatMessageTextField {
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })
        return try #require(mounted.views(ChatMessageTextField.self).first)
    }

    @Test("The field takes each letter, and no board tool starts")
    func typing() async throws {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        let field = try await field(mounted)
        let tool = CanvasWhiteboardTool.forBoard(mounted.board.id)
        let kind = tool.kind
        let count = mounted.board.cards.count
        // Each letter is a tool or a new card on the board.
        for (letter, code) in [("r", 15), ("n", 45), ("t", 17), ("a", 0), ("h", 4), ("v", 9)] {
            mounted.press(letter, code: UInt16(code))
            let editor = try #require(mounted.window.firstResponder as? ChatMessageEditor)
            editor.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        await mounted.rest()
        #expect(mounted.model.draft == "rntahv")
        #expect(tool.kind == kind)
        #expect(mounted.board.cards.count == count)
        #expect(field.currentEditor() != nil)
    }

    @Test("Escape and Control-Tab give the keyboard back to the board")
    func returns() async throws {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        for (character, code, flags) in [
            ("\u{1b}", UInt16(53), NSEvent.ModifierFlags()), ("\t", 48, .control),
        ] {
            _ = try await field(mounted)
            let requests = mounted.field.boardRequest
            mounted.press(character, code: code, flags)
            #expect(mounted.field.boardRequest == requests + 1)
            #expect(
                await mounted.settle {
                    !(mounted.window.firstResponder is ChatMessageEditor)
                })
            #expect(!mounted.field.hasKeys)
        }
        // The first Escape closes the list of names.
        _ = try await field(mounted)
        mounted.model.draft = "@o"
        await mounted.rest()
        let requests = mounted.field.boardRequest
        mounted.press("\u{1b}", code: 53)
        #expect(mounted.field.boardRequest == requests)
    }

    @Test("A hidden field gives the keyboard back, and a shown one takes it")
    func hide() async throws {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        _ = try await field(mounted)
        mounted.appearance.value.showsMessageField = false
        #expect(await mounted.settle { mounted.views(ChatMessageTextField.self).isEmpty })
        #expect(await mounted.settle { !mounted.field.hasKeys })
        #expect(!(mounted.window.firstResponder is NSText))
        mounted.field.requestKeys()
        mounted.appearance.value.showsMessageField = true
        #expect(await mounted.settle { mounted.field.hasKeys })
    }

    @Test("The field takes the keyboard from a card, and its agent has the focus look")
    func focusLook() async throws {
        let mounted = MountedFieldBoard(.init(showsMessageField: true), Self.agents)
        defer { mounted.close() }
        let card = mounted.board.cards[0].id
        mounted.board.focusedCardID = card
        mounted.board.contentIsActive = true
        await mounted.rest()
        #expect(mounted.field.focusCard == nil)
        _ = try await field(mounted)
        #expect(!mounted.board.contentIsActive)
        #expect(mounted.field.focusCard == card)
        await mounted.rest()
        #expect(mounted.field.hasKeys, "The board does not take the keyboard back")
        // Keys in a card end the look.
        mounted.board.focusedCardID = card
        mounted.board.contentIsActive = true
        #expect(await mounted.settle { mounted.field.focusCard == nil })
    }

    @Test(
        "The list of agents takes the arrow keys, Return and Escape, and the field gets them back")
    func menu() async throws {
        let agents =
            Self.agents + [
                MountedFieldBoard.Agent(
                    name: "Astra", cli: .codex, status: .done,
                    rect: .init(x: 900, y: 80, width: 400, height: 260))
            ]
        let mounted = MountedFieldBoard(.init(showsMessageField: true), agents)
        defer { mounted.close() }
        _ = try await field(mounted)
        mounted.field.isMenuOpen = true
        #expect(await mounted.settle { !mounted.field.hasKeys })
        await mounted.rest()
        mounted.pressInWindow("\u{f701}", code: 125)
        await mounted.rest()
        mounted.pressInWindow("\r", code: 36)
        #expect(await mounted.settle { !mounted.field.isMenuOpen })
        #expect(mounted.model.openCardID == mounted.board.cards[1].id)
        #expect(mounted.field.messagedCard == mounted.board.cards[1].id)
        #expect(await mounted.settle { mounted.field.hasKeys })
    }

    @Test("Only these keys leave the field")
    func keys() {
        typealias Keys = CanvasMessageFieldKeys
        #expect(Keys.key(code: 53, flags: []) == .escape)
        #expect(Keys.key(code: 53, flags: .command) == nil)
        #expect(Keys.key(code: 48, flags: .control) == .returnToBoard)
        #expect(Keys.key(code: 48, flags: [.control, .shift]) == nil)
        #expect(Keys.key(code: 48, flags: []) == nil)
        #expect(Keys.key(code: 36, flags: []) == nil)
    }
}

/// How many times a card runs. The field and the mascot must add nothing.
@Suite("Message field: the work of the cards", .serialized)
@MainActor
struct CanvasMessageFieldWorkTests {
    private static let agents = (0..<6).map { index in
        MountedFieldBoard.Agent(
            name: "Agent \(index)", cli: .claudeCode, status: .working,
            rect: .init(
                x: Double(index % 3) * 380 + 20, y: Double(index / 3) * 240 + 60, width: 340,
                height: 200))
    }

    private func runs(_ mounted: MountedFieldBoard, _ work: () async -> Void) async -> Int {
        let id = mounted.board.id
        let before = CanvasCardShell.bodyRuns[id] ?? 0
        await work()
        return (CanvasCardShell.bodyRuns[id] ?? 0) - before
    }

    private func moves(_ mounted: MountedFieldBoard, zooms: Bool) async -> Int {
        await runs(mounted) {
            for _ in 1...10 {
                var next = mounted.board.viewport
                next.x += 3
                if zooms { next.scale *= 0.99 }
                mounted.board.setViewport(next)
                mounted.window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(5))
            }
            await mounted.rest()
        }
    }

    /// A test of another suite can change a shared store during one try.
    private func panRunsNoCard(_ mounted: MountedFieldBoard) async -> Bool {
        for _ in 1...3 where await moves(mounted, zooms: false) == 0 { return true }
        return false
    }

    @Test("Typing, a state change, a walk and a pan run no card; a zoom runs as many as before")
    func counts() async throws {
        let plain = MountedFieldBoard(.init(), Self.agents)
        await plain.rest()
        #expect(await panRunsNoCard(plain))
        let before = await moves(plain, zooms: true)
        plain.close()

        let mounted = MountedFieldBoard(
            .init(showsMessageField: true, showsMascot: true), Self.agents)
        defer { mounted.close() }
        await mounted.rest()
        mounted.field.address(mounted.board.cards[1].id)
        await mounted.rest()
        #expect(await panRunsNoCard(mounted))
        let after = await moves(mounted, zooms: true)
        #expect(before > 0)
        #expect(after <= before, "\(after) with the field, \(before) without")

        let typing = await runs(mounted) {
            for letter in "Look at the edge" {
                mounted.model.draft.append(letter)
                mounted.window.contentView?.layoutSubtreeIfNeeded()
            }
            await mounted.rest()
        }
        #expect(typing == 0)
        // The state of an agent changes: only the mascot and the field run here.
        let hop = await runs(mounted) {
            let old = mounted.directory.entries[1]
            mounted.directory.entries[1] = ChatAgentEntry(
                cardID: old.cardID, controllerID: old.controllerID, name: old.name,
                mention: old.mention, cli: old.cli, program: old.program, status: .doneUnread,
                startedBy: .user, runState: .running, startedProgram: old.cli, isAgentSeen: true)
            await mounted.rest()
        }
        #expect(hop == 0)
        // The mascot goes to another card. The look does not change.
        let walk = await runs(mounted) {
            mounted.field.address(mounted.board.cards[1].id)
            let id = mounted.directory.entries[4].id
            mounted.directory.entries[4] = ChatAgentEntry(
                cardID: id, controllerID: nil, name: "Agent 4", mention: "agent-4",
                cli: .claudeCode, program: .claudeCode, status: .needsYou(.approval),
                startedBy: .user, runState: .running, startedProgram: .claudeCode,
                isAgentSeen: true)
            try? await Task.sleep(for: .milliseconds(900))
            await mounted.rest()
        }
        #expect(walk == 0)
        print("CARD RUNS zoom \(before) \(after), typing \(typing), hop \(hop), walk \(walk)")
    }
}
