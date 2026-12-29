import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A real board view with invented agents that reply. No terminal and no program
/// starts, and nothing speaks: VoiceOver is off in a test.
@MainActor
final class RepliesOnBoard {
    static let agents = (0..<6).map { index in
        MountedFieldBoard.Agent(
            name: "Agent \(index)", cli: index.isMultiple(of: 2) ? .claudeCode : .codex,
            status: .doneUnread,
            rect: .init(
                x: Double(index % 3) * 380 + 20, y: Double(index / 3) * 240 + 60, width: 340,
                height: 200))
    }

    let mounted: MountedFieldBoard
    private var line: UInt64 = 0

    init(
        _ look: CanvasCardAppearance = .init(showsMessageField: true),
        agents: [MountedFieldBoard.Agent] = RepliesOnBoard.agents, theme: String = "indigo",
        size: CGSize = CGSize(width: 1200, height: 760), motion: RafuMotionLevel = .full
    ) async {
        mounted = MountedFieldBoard(
            look, agents, theme: theme, size: size, standsIn: true, motion: motion)
        await mounted.rest()
        // The window of a test is never the key one.
        store?.setWindowIsKey(true)
        for index in agents.indices { add(.userMessage(text: "Do it.", attachments: []), index) }
        await mounted.rest()
    }

    var store: CanvasReplyStore? { CanvasReplyStores.shared.existing(for: mounted.board) }
    var replies: CanvasReplyBoard { store?.replies ?? CanvasReplyBoard() }

    func id(_ agent: Int) -> CanvasReplyGroup.ID {
        .init(card: mounted.board.cards[agent].id, kind: .reply)
    }

    func add(_ kind: ChatEvent.Kind, _ agent: Int) {
        line += 1
        let conversation = mounted.conversations.fixture(mounted.board.cards[agent].id)
        conversation.events.append(
            ChatEvent(
                id: .init(sessionID: "s\(agent)", line: line), order: line, timestamp: Date(),
                kind: kind))
        if case .agentReply = kind { conversation.unreadCount += 1 }
    }

    @discardableResult
    func say(_ agent: Int, _ text: String = "Done. All tests pass.") async -> Bool {
        let count = replies[id(agent)]?.items.count ?? 0
        add(.agentReply(text: text), agent)
        let came = await mounted.settle { (self.replies[self.id(agent)]?.items.count ?? 0) > count }
        await mounted.rest()
        return came
    }

    func question(_ agent: Int) -> CanvasReplyGroup.ID {
        .init(card: mounted.board.cards[agent].id, kind: .question)
    }

    /// A request with the key that the app uses: the terminal of the agent.
    func ask(_ agent: Int, _ request: CanvasAgentRequest) async {
        let card = mounted.board.cards[agent].id
        guard
            let controller = mounted.directory.entries.first(where: { $0.id == card })?.controllerID
        else { return }
        asked.append(controller)
        AgentRequestStore.shared.clear(controllerID: controller)
        _ = await mounted.settle { self.replies[self.question(agent)] == nil }
        _ = AgentRequestStore.shared.open(request, controllerID: controller)
        _ = await mounted.settle { self.replies[self.question(agent)] != nil }
        await mounted.rest()
    }

    func send(_ from: Int, _ to: Int, _ text: String) async {
        let entries = mounted.directory.entries
        func party(_ index: Int) -> ChatPeerMessageLog.Party {
            .init(
                controllerID: entries[index].controllerID ?? UUID(), cardID: entries[index].id,
                name: entries[index].mention)
        }
        if peerLog == nil {
            peerLog = ChatPeerMessageLog()
            mounted.services.peerLog = peerLog
            await mounted.rest()
        }
        peerLog?.record(
            id: UUID(), date: Date(), text: text, state: .delivered, from: party(from),
            to: party(to))
        await mounted.rest()
    }

    private var peerLog: ChatPeerMessageLog?

    func words() -> [String] { mounted.words() }

    private var asked: [UUID] = []

    func close() {
        for controller in asked { AgentRequestStore.shared.clear(controllerID: controller) }
        mounted.close()
    }
}

@Suite("Replies on the board: the views", .serialized)
@MainActor
struct CanvasReplyViewTests {
    private static let long = (1...60).map { "Line \($0) of a long reply." }
        .joined(separator: "\n\n")

    private func runs(_ id: CanvasID, _ work: () async -> Void) async -> (cards: Int, board: Int) {
        let cards = CanvasCardShell.bodyRuns[id] ?? 0
        let board = WorkspaceCanvasView.bodyRuns[id] ?? 0
        await work()
        return (
            (CanvasCardShell.bodyRuns[id] ?? 0) - cards,
            (WorkspaceCanvasView.bodyRuns[id] ?? 0) - board
        )
    }

    @Test("A reply comes, opens, closes and leaves: no card and no board runs")
    func noRedraw() async throws {
        var changes = ["not run"]
        // A test of another suite can change a shared store during one try. A card
        // that reads a reply runs in each try.
        for _ in 1...3 where !changes.isEmpty { changes = try await redraws() }
        #expect(changes.isEmpty)
    }

    /// The steps in which a card or the board ran.
    private func redraws() async throws -> [String] {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let board = world.mounted.board.id
        let store = try #require(world.store)
        #expect((CanvasCardShell.bodyRuns[board] ?? 0) > 0)
        var all: [String] = []
        var changes: [String] = []
        func look(_ name: String, _ work: () async -> Void) async {
            let runs = await runs(board, work)
            all.append("\(name) \(runs.cards)/\(runs.board)")
            if runs != (0, 0) { changes.append(all.last ?? name) }
        }
        await look("comes") { #expect(await world.say(0, Self.long)) }
        #expect(world.replies.open == world.id(0))
        await look("second") { #expect(await world.say(1)) }
        await look("closes") {
            store.perform(.toggle(world.id(0)))
            try? await Task.sleep(for: .milliseconds(700))
        }
        await look("opens") {
            store.perform(.toggle(world.id(1)))
            try? await Task.sleep(for: .milliseconds(700))
        }
        await look("list") {
            for agent in 2..<6 { await world.say(agent) }
            store.perform(.showAll(true))
            await world.mounted.rest()
        }
        await look("leaves") {
            while store.dismissFront() {}
            await world.mounted.rest()
        }
        #expect(world.replies.groups.isEmpty)
        print("RUNS card/board: \(all.joined(separator: ", "))")
        return changes
    }

    @Test("A pan with a reply on the board runs no card, and no board")
    func pan() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        #expect(await world.say(0))
        var result = (cards: 1, board: 1)
        // A test of another suite can change a shared store during one try.
        for _ in 1...3 where result != (0, 0) {
            result = await runs(world.mounted.board.id) {
                for _ in 1...10 {
                    var next = world.mounted.board.viewport
                    next.x += 3
                    world.mounted.board.setViewport(next)
                    world.mounted.window.contentView?.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .milliseconds(5))
                }
                await world.mounted.rest()
            }
        }
        #expect(result == (0, 0))
    }

    @Test("The view tells the height, the scroll and the cut line of a reply")
    func measures() async throws {
        let world = await RepliesOnBoard(size: CGSize(width: 900, height: 600))
        defer { world.close() }
        #expect(await world.say(0, Self.long))
        #expect(await world.mounted.settle { world.replies[world.id(0)]?.measure?.scrolls == true })
        let height = try #require(world.replies[world.id(0)]?.measure?.height)
        let boardHeight = world.mounted.board.visibleSize.height
        #expect(abs(height - CanvasReplyLayout.bodyLimit(boardHeight: boardHeight)) < 0.5)
        #expect(world.replies.readingTime == nil, "The user did not see the end")

        // More text comes below. The text that the user reads does not move.
        #expect(await world.say(0, "One more."))
        #expect(world.replies[world.id(0)]?.measure?.height == height)

        #expect(await world.say(1, "Short."))
        #expect(await world.say(2, String(repeating: "word ", count: 30)))
        #expect(
            await world.mounted.settle { world.replies[world.id(2)]?.measure?.isLineCut == true })
        #expect(world.replies[world.id(1)]?.measure?.isLineCut == false)
        #expect(world.replies.open == world.id(0))
    }

    @Test("A reply never takes the keyboard, the agent of the field, or the draft")
    func keyboard() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        mounted.model.open(mounted.board.cards[3].id)
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })
        mounted.model.draft = "Look at"
        let responder = mounted.window.firstResponder
        #expect(await world.say(0, Self.long))
        #expect(await world.say(1))
        let store = try #require(world.store)
        store.perform(.toggle(world.id(1)))
        await mounted.rest()
        #expect(mounted.window.firstResponder === responder)
        #expect(mounted.field.hasKeys)
        #expect(mounted.model.openCardID == mounted.board.cards[3].id)
        #expect(mounted.model.draft == "Look at")
        // The user typed, so nothing opened by itself, and the agent changes only now.
        store.perform(.reply(world.id(1)))
        await mounted.rest()
        #expect(mounted.model.openCardID == mounted.board.cards[1].id)
        #expect(mounted.model.draft == "Look at")
        #expect(mounted.window.firstResponder === responder)
    }

    @Test("Escape in the field closes the front reply, then goes to the board")
    func escapeInField() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })
        #expect(await world.say(0))
        #expect(await world.say(1))
        let requests = mounted.field.boardRequest
        // Control-Tab leaves the field at once, and the replies stay.
        mounted.press("\t", code: 48, .control)
        #expect(mounted.field.boardRequest == requests + 1)
        #expect(world.replies.groups.count == 2)
        #expect(await mounted.settle { !(mounted.window.firstResponder is ChatMessageEditor) })
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })

        // The list of the names goes first.
        mounted.model.draft = "@agent"
        await mounted.rest()
        mounted.press("\u{1b}", code: 53)
        #expect(world.replies.groups.count == 2)
        mounted.model.draft = ""
        await mounted.rest()
        for left in [1, 0] {
            mounted.press("\u{1b}", code: 53)
            #expect(world.replies.groups.count == left)
            #expect(mounted.field.hasKeys)
        }
        await mounted.rest()
        mounted.press("\u{1b}", code: 53)
        #expect(mounted.field.boardRequest == requests + 2)
    }

    @Test("Escape on the board closes the front reply before it clears the selection")
    func escapeOnBoard() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        #expect(await world.say(0))
        mounted.field.returnToBoard()
        #expect(await mounted.settle { mounted.window.firstResponder !== mounted.window })
        let card = mounted.board.cards[2].id
        mounted.board.select([card])
        await mounted.rest()
        mounted.pressInWindow("\u{1b}", code: 53)
        #expect(world.replies.groups.isEmpty)
        #expect(mounted.board.selection == [card])
        mounted.pressInWindow("\u{1b}", code: 53)
        #expect(mounted.board.selection.isEmpty)
    }

    @Test("Off shows nothing and reads nothing; so does a board with no field")
    func off() async {
        for look in [
            CanvasCardAppearance(showsMessageField: true, replies: .off), CanvasCardAppearance(),
        ] {
            let world = await RepliesOnBoard(look)
            defer { world.close() }
            #expect(world.store == nil)
        }
    }

    @Test("The replies come above the small button of a hidden field, and stop with the option")
    func hiddenField() async throws {
        var look = CanvasCardAppearance()
        look.offersMessageField = true
        let world = await RepliesOnBoard(look)
        defer { world.close() }
        #expect(await world.say(0))
        world.mounted.appearance.value.replies = .off
        await world.mounted.rest()
        let count = world.replies.groups.count
        world.add(.agentReply(text: "Later."), 1)
        await world.mounted.rest()
        #expect(world.replies.groups.count == count, "The store stopped")
        #expect(try !#require(world.store).dismissFront())
    }

    @Test("Slips: the pointer opens a slip, and it closes when the pointer goes")
    func slips() async throws {
        let world = await RepliesOnBoard(.init(showsMessageField: true, replies: .slips))
        defer { world.close() }
        #expect(await world.say(0))
        let store = try #require(world.store)
        #expect(world.replies.open == nil)
        store.pointer(isOn: true, world.id(0))
        await world.mounted.rest()
        #expect(world.replies.open == world.id(0))
        store.pointer(isOn: false, world.id(0))
        #expect(world.replies.open == nil)
    }

    @Test("The object that the pointer comes to counts, not the one that it leaves later")
    func pointerOrder() async throws {
        let world = await RepliesOnBoard(.init(showsMessageField: true, replies: .slips))
        defer { world.close() }
        #expect(await world.say(0))
        #expect(await world.say(1))
        let store = try #require(world.store)
        store.pointer(isOn: true, world.id(0))
        store.pointer(isOn: true, world.id(1))
        store.pointer(isOn: false, world.id(0))
        #expect(world.replies.open == world.id(1))
    }

    @Test("Each menu item has a key of its own, and none is for an answer to a question")
    func menu() throws {
        #expect(CanvasNavigationShortcuts.replies.count == 7)
        let source = try AppearanceSource.read("Canvas/Replies/CanvasReplyStack.swift")
        let menu = try #require(source.range(of: "struct CanvasReplyMenu"))
        let text = source[menu.lowerBound...]
        #expect(!text.contains("Allow") && !text.contains("Deny"))
        #expect(text.components(separatedBy: ".keyboardShortcut(").count == 8)
    }

    @Test("The live preview shows its own replies, and starts nothing")
    func preview() {
        let sample = PreviewSample()
        for mode in [CanvasReplyMode.flow, .slips] {
            let store = sample.replies(mode)
            #expect(store.replies.groups.count == 2)
            #expect((store.replies.open == nil) == (mode == .slips))
            store.perform(.dismiss(store.replies.groups[0].id))
            store.setPointer(store.replies.groups[0].id)
            #expect(!store.dismissFront())
            #expect(store.replies.groups.count == 2)
        }
    }

    // MARK: Questions, notices and problems

    @Test("A question has its buttons in view, runs no card, and Escape does not close it")
    func question() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        #expect(await world.say(0, Self.long))
        let store = try #require(world.store)
        var result = (cards: 1, board: 1)
        for _ in 1...3 where result != (0, 0) {
            result = await runs(world.mounted.board.id) {
                await world.ask(
                    1, CanvasAgentRequest(kind: .command, command: "swift test --filter A"))
            }
        }
        #expect(result == (0, 0))
        #expect(world.replies.groups.map(\.kind) == [.reply, .question])
        #expect(world.replies.open == world.id(0), "The text that the user reads stays")
        await world.mounted.listen()
        let words = world.words()
        #expect(words.contains("Agent 1 asks"))
        for word in ["Allow", "Deny", "Later"] { #expect(words.contains(word), "\(word)") }
        while store.dismissFront() {}
        #expect(world.replies.groups.map(\.kind) == [.question])
        // Later hides it, and the request waits on the card.
        store.perform(.dismiss(world.question(1)))
        #expect(world.replies.groups.isEmpty)
        let controller = try #require(world.mounted.directory.entries[1].controllerID)
        #expect(AgentRequestStore.shared.current(for: controller) != nil)
    }

    @Test("Allow answers the request that the slip shows, through the store of the card")
    func allow() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let request = CanvasAgentRequest(kind: .command, command: "swift test --filter A")
        await world.ask(1, request)
        let controller = try #require(world.mounted.directory.entries[1].controllerID)
        #expect(AgentRequestStore.shared.decision(for: controller, key: request.key) == nil)
        // The time in which a click on a new slip does nothing.
        try await Task.sleep(for: .seconds(ApprovalClickGuard.quietInterval + 0.1))
        await world.mounted.listen()
        #expect(world.mounted.pressControl("Allow"))
        #expect(
            await world.mounted.settle {
                AgentRequestStore.shared.decision(for: controller, key: request.key) != nil
            })
    }

    @Test("A request that needs more room than a slip has one button, to the card")
    func longQuestion() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        await world.ask(
            1, CanvasAgentRequest(kind: .command, command: String(repeating: "word ", count: 90)))
        await world.mounted.listen()
        let words = world.words()
        #expect(words.contains("Show the card"))
        #expect(!words.contains("Allow") && !words.contains("Deny"))
    }

    @Test("The question of the Ensemble link has its two buttons and no Allow")
    func linkQuestion() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        await world.ask(0, CanvasLinkQuestion.request())
        await world.mounted.listen()
        let words = world.words()
        #expect(words.contains(CanvasLinkQuestion.text))
        #expect(words.count { $0 == CanvasLinkQuestion.useNewTitle } == 1)
        #expect(words.count { $0 == CanvasLinkQuestion.keepTitle } == 1)
        #expect(!words.contains("Allow") && !words.contains("Deny"))
    }

    @Test("A message that Rafu did not type shows with its reason and a way to the terminal")
    func problem() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let card = world.mounted.board.cards[0].id
        world.mounted.conversations.fixture(card).pending.append(
            ChatPendingMessage(
                text: "Check it", author: .user, sentAt: Date(), state: .notSent("No prompt.")))
        #expect(await world.mounted.settle { !world.replies.groups.isEmpty })
        await world.mounted.rest()
        await world.mounted.listen()
        let words = world.words()
        #expect(words.contains("Not delivered to Agent 0"))
        for word in ["No prompt.", "Show terminal"] { #expect(words.contains(word), "\(word)") }
    }

    @Test("The chip names the agent of the messages, and not one of two with the same name")
    func peers() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        for direction in [ChatPeerMessage.Direction.sent, .received] {
            world.add(
                .peerMessage(
                    .init(
                        direction: direction, peerName: "Agent 1", text: "Does it pass?",
                        state: .delivered, form: .bridgeLog)), 0)
        }
        // A long reply has no reading time, so it stays.
        #expect(await world.say(0, Self.long))
        await world.mounted.listen()
        #expect(world.words().contains("2 messages with Agent 1"))
        #expect(!world.words().contains("To Agent 1: Does it pass?"))
        #expect(world.mounted.pressControl("2 messages with Agent 1"))
        #expect(await world.mounted.settle { world.words().contains("To Agent 1: Does it pass?") })
        #expect(world.words().contains("From Agent 1: Does it pass?"))

        let peer = try #require(world.replies[world.id(0)]?.items.last?.peers.first)
        func agent(_ name: String) -> CanvasReplyAgent {
            .init(name: name, cli: .codex, controllerID: nil, isWorking: false)
        }
        let one = [CanvasCardID(): agent("Agent 1"), CanvasCardID(): agent("Agent 2")]
        #expect(CanvasReplyPeers.agent(of: peer, in: one)?.name == "Agent 1")
        let two = [CanvasCardID(): agent("Agent 1"), CanvasCardID(): agent("Agent 1")]
        #expect(CanvasReplyPeers.agent(of: peer, in: two) == nil)
    }

    @Test("Agents that write to each other: a slip comes, opens by a click only, runs no card")
    func pair() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let store = try #require(world.store)
        #expect(await world.say(2, Self.long))
        await world.send(0, 1, "First.")
        var result = (cards: 1, board: 1)
        // A test of another suite can change a shared store during one try.
        for _ in 1...3 where result != (0, 0) {
            result = await runs(world.mounted.board.id) {
                await world.send(1, 0, "Does it pass?")
                await world.send(1, 0, "It does.")
            }
        }
        #expect(result == (0, 0))
        let pair = try #require(world.replies.pairs.all.first)
        #expect(world.replies.pairs.all.count == 1)
        #expect(world.replies.pairs.open == nil && world.replies.open == world.id(2))
        #expect(world.replies.groups.map(\.kind) == [.reply])

        await world.mounted.listen()
        #expect(!world.words().contains("Agent 0 to Agent 1: First."))
        #expect(world.mounted.pressControl("Agent 1 to Agent 0, \(pair.count) messages"))
        #expect(
            await world.mounted.settle { world.words().contains("Agent 0 to Agent 1: First.") })
        #expect(world.replies.pairs.open == pair.id && world.replies.open == nil)
        #expect(store.dismissFront(), "Escape folds the messages first")
        #expect(world.replies.pairs.open == nil && world.replies.groups.count == 1)
    }

    @Test("A question that closes in its first second shows its answer, and no button")
    func closedQuestion() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        await world.mounted.listen()
        let request = CanvasAgentRequest(kind: .command, command: "swift test")
        await world.ask(1, request)
        #expect(world.words().contains("Allow"))
        let controller = try #require(world.mounted.directory.entries[1].controllerID)
        AgentRequestStore.shared.close(controllerID: controller, key: request.key)
        #expect(await world.mounted.settle { world.replies.groups.first?.isClosed != false })
        // A slow machine can take all of the second.
        if world.replies.groups.first?.isClosed == true {
            await world.mounted.rest()
            let words = world.words()
            #expect(!words.contains("Allow") && !words.contains("Deny"))
        }
        #expect(await world.mounted.settle { world.replies.groups.isEmpty })
    }
}
