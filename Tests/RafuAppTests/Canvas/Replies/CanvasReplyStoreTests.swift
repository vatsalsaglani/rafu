import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The store with invented agents: no file, no process, no real clock, and
/// nothing that speaks.
@Suite("Replies on the board: the store")
@MainActor
struct CanvasReplyStoreTests {
    private typealias World = ReplyStoreWorld

    @Test("A new reply shows, and no timer runs at rest")
    func newReply() async {
        let world = World()
        #expect(world.clock.pendingTimers == 0)
        world.ask(world.claude)
        await world.start()
        #expect(world.store.replies.groups.isEmpty)
        #expect(world.clock.pendingTimers == 0)

        await world.say(world.claude)
        #expect(world.cards == [world.claude.cardID])
        #expect(world.store.replies.open?.card == world.claude.cardID)
        #expect(world.clock.pendingTimers == 1)
        world.clock.advance(by: 10)
        await world.settle()
        #expect(world.store.replies.groups.isEmpty)
        #expect(world.log.said == ["Claude replied: Done."])
        #expect(world.log.marked == [world.claude.cardID])
        #expect(world.conversations.fixture(world.claude.cardID).unreadCount == 0)
        #expect(world.clock.pendingTimers == 0)
        world.store.stop()
        #expect(world.clock.pendingTimers == 0)
    }

    @Test("Its own mark does not remove the replies that the user reads")
    func ownMark() async throws {
        let world = World()
        world.ask(world.claude)
        world.ask(world.codex)
        await world.start()
        await world.say(world.claude)
        await world.say(world.codex)
        let codex = try #require(world.store.replies.groups.last).id
        world.store.perform(.toggle(codex))
        await world.settle()
        #expect(world.log.marked == [world.codex.cardID])
        world.store.perform(.toggle(codex))
        await world.settle()
        #expect(world.cards == [world.claude.cardID, world.codex.cardID])
    }

    @Test("A look in Chat removes the slip")
    func readInChat() async {
        let world = World()
        world.ask(world.claude)
        world.ask(world.codex)
        await world.start()
        await world.say(world.claude)
        await world.say(world.codex)
        world.conversations.fixture(world.codex.cardID).markRead()
        await world.settle()
        #expect(world.cards == [world.claude.cardID])
        #expect(world.log.marked.isEmpty)
    }

    @Test("What came while the board was closed comes as a digest")
    func digestAfterStop() async {
        let world = World()
        world.ask(world.claude)
        world.ask(world.codex)
        await world.start()
        world.store.stop()
        await world.say(world.claude, "Seen in Chat.")
        world.conversations.fixture(world.claude.cardID).markRead()
        await world.say(world.claude, "One.")
        await world.say(world.codex, "Two.")
        #expect(world.store.replies.groups.isEmpty, "It does not read while it is stopped")
        world.clock.advance(by: 61)
        await world.start()
        #expect(world.store.replies.digest?.rows.map(\.count) == [1, 1])
        #expect(world.log.said == ["2 replies from 2 agents while you were away."])
        #expect(world.clock.pendingTimers == 0)
    }

    @Test("A window that is not key holds the time")
    func windowIsNotKey() async {
        let world = World()
        world.ask(world.claude)
        await world.start()
        world.store.setWindowIsKey(false)
        await world.say(world.claude)
        world.clock.advance(by: 40)
        #expect(world.cards.count == 1)
        #expect(world.store.replies.open == nil)
        #expect(world.clock.pendingTimers == 0)
        world.store.setWindowIsKey(true)
        #expect(world.clock.pendingTimers == 1)
        world.clock.advance(by: 5)
        #expect(world.cards.isEmpty)
    }

    @Test("A key in the field holds the time, and starts no other timer")
    func keys() async {
        let world = World()
        world.ask(world.claude)
        await world.start()
        await world.say(world.claude)
        for index in 0..<10 {
            world.clock.advance(by: 1)
            world.screen.draft = String(repeating: "a", count: index + 1)
            await world.settle()
            #expect(world.clock.pendingTimers == 1)
        }
        #expect(world.cards.count == 1)
        world.clock.advance(by: 10)
        #expect(world.cards.isEmpty)
    }

    @Test("An open draft keeps a new reply closed")
    func draft() async {
        let world = World()
        world.screen.draft = "To"
        world.ask(world.claude)
        await world.start()
        await world.say(world.claude)
        #expect(world.cards.count == 1)
        #expect(world.store.replies.open == nil)
    }

    @Test("The notice about messages that wait is a slip also")
    func messageNotice() async throws {
        let world = World()
        await world.start()
        let controller = try #require(world.codex.controllerID)
        _ = world.requests.open(
            CanvasAgentRequest(
                kind: .notice, reason: AntigravityMessageNudge.noticeReason, text: "1 message",
                offersSessionAllow: false, offersCancel: false), controllerID: controller)
        await world.settle()
        world.clock.advance(by: 2.9)
        #expect(world.store.replies.groups.isEmpty)
        world.clock.advance(by: 0.1)
        let group = try #require(world.store.replies.groups.first)
        #expect(group.kind == .question && group.request?.title == "Ensemble messages wait")
        world.store.stop()
    }

    @Test("A request of an agent is a question, and its answer closes it")
    func question() async throws {
        let world = World()
        await world.start()
        let controller = try #require(world.codex.controllerID)
        let request = CanvasAgentRequest(kind: .command, command: "rm SECRET")
        _ = world.requests.open(request, controllerID: controller)
        await world.settle()
        world.clock.advance(by: 0.7)
        let group = try #require(world.store.replies.groups.first)
        #expect(group.id == .init(card: world.codex.cardID, kind: .question))
        #expect(group.request?.key == request.key)
        #expect(world.log.said == ["Codex asks: Run command."])
        world.clock.advance(by: 1)
        world.requests.close(controllerID: controller, key: request.key)
        await world.settle()
        #expect(world.store.replies.groups.isEmpty)
        #expect(world.clock.pendingTimers == 0)
    }

    @Test("A message between agents is one message, and an old one or a held one is none")
    func messages() async throws {
        let world = World()
        world.send(from: world.claude, to: world.codex, "Before the board opened.")
        await world.start()
        #expect(world.store.replies.pairs.all.isEmpty)
        let id = UUID()
        world.send(from: world.claude, to: world.codex, "PING", id: id, state: .held)
        await world.settle()
        #expect(world.store.replies.pairs.all.isEmpty)
        world.send(from: world.claude, to: world.codex, "PING", id: id)
        await world.settle()
        world.send(from: world.codex, to: world.claude, "PONG")
        await world.settle()
        let pair = try #require(world.store.replies.pairs.all.first)
        #expect(pair.count == 2 && pair.messages.map(\.line) == ["PING", "PONG"])
        #expect(world.store.replies.groups.isEmpty && world.log.marked.isEmpty)
        // A session file that comes again has the messages also, and gives nothing.
        world.add(
            .peerMessage(
                .init(
                    direction: .received, peerName: "@codex", text: "PONG", state: .delivered,
                    form: .channelUserLine)), to: world.claude)
        await world.settle()
        #expect(world.store.replies.pairs.all.first?.count == 2)
        #expect(world.clock.pendingTimers == 1)
        world.clock.advance(by: 4)
        #expect(world.store.replies.pairs.all.isEmpty)
        #expect(world.clock.pendingTimers == 0 && world.log.said.isEmpty)

        // What agents said while the board did not show is old also.
        world.store.stop()
        world.send(from: world.codex, to: world.claude, "While away.")
        await world.start()
        #expect(world.store.replies.pairs.all.isEmpty)
    }

    @Test("Which terminal the user can read")
    func readable() throws {
        let world = World()
        let card = try world.addCard()
        world.board.visibleSize = CGSize(width: 1000, height: 700)
        func at(_ scale: Double, _ x: Double = 0, _ y: Double = 0) -> Bool {
            world.board.setViewport(.init(scale: scale, x: x, y: y))
            return CanvasReplyStore.isReadable(card, on: world.board)
        }
        #expect(at(1))
        #expect(at(CanvasTerminalLiveRule.readableScale))
        #expect(!at(0.49), "The card shows its short form")
        #expect(!at(1, -900) && !at(1, 0, -900), "The middle of the card is not in view")
        world.board.visibleSize = .zero
        #expect(!at(1))
    }

    @Test("The store looks at the board when it rests, one time for a whole move")
    func boardRests() async throws {
        let world = World()
        let card = try world.addCard()
        world.directory.entries = [world.agent(on: card), world.codex]
        world.board.visibleSize = CGSize(width: 1000, height: 700)
        world.board.setViewport(.init(scale: 1, x: 0, y: 0))
        world.board.focus(card)
        let claude = world.directory.entries[0]
        world.ask(claude)
        await world.start()
        #expect(world.clock.pendingTimers == 0)
        await world.say(claude)
        #expect(world.store.replies.groups.isEmpty && world.log.marked == [card])
        #expect(world.clock.pendingTimers == 0)

        for step in 1...20 {
            world.board.setViewport(.init(scale: 1, x: Double(step) * -60, y: 0))
            await world.settle()
            #expect(world.clock.pendingTimers == 1, "One timer for the move, not one for a step")
            #expect(world.store.replies.groups.isEmpty)
        }
        // The first look finds that the board moved, the second one that it rests.
        world.clock.advance(by: 0.7)
        #expect(world.cards == [card])
        world.store.stop()
        #expect(world.clock.pendingTimers == 0)
    }

    @Test("A card that goes out of view loses the keyboard, and its last reply still shows")
    func cardLeavesView() async throws {
        for isInView in [true, false] {
            let world = World()
            let card = try world.addCard()
            let claude = world.agent(on: card)
            world.directory.entries = [claude]
            world.board.visibleSize = CGSize(width: 1000, height: 700)
            world.board.setViewport(.init(scale: 1, x: 0, y: 0))
            world.board.focus(card)
            world.ask(claude)
            await world.start()
            await world.say(claude)
            #expect(world.cards.isEmpty)
            if !isInView { world.board.setViewport(.init(scale: 1, x: -2_000, y: 0)) }
            world.board.backToBoard()
            await world.settle()
            #expect(world.cards == (isInView ? [] : [card]))
            world.store.stop()
        }
    }

    @Test("Only a new message that Rafu did not type is a problem")
    func problem() async throws {
        let world = World()
        let conversation = world.conversations.fixture(world.codex.cardID)
        func message(_ author: ChatPendingMessage.Author = .user) -> ChatPendingMessage {
            ChatPendingMessage(
                text: "Do it.", author: author, sentAt: world.clock.now,
                state: .notSent("The agent stopped."))
        }
        conversation.addPending(message())
        await world.start()
        #expect(world.store.replies.groups.isEmpty)
        conversation.addPending(message(.agent(cardID: UUID(), name: "Claude")))
        await world.settle()
        #expect(world.store.replies.groups.isEmpty)
        conversation.addPending(message())
        await world.settle()
        #expect(world.store.replies.groups.map(\.kind) == [.problem])
    }

    @Test("Escape and Reply go through the store")
    func escapeAndReply() async throws {
        let world = World()
        world.ask(world.claude)
        await world.start()
        #expect(!world.store.dismissFront())
        await world.say(world.claude)
        #expect(world.store.dismissFront())
        #expect(world.store.replies.groups.isEmpty)
        await world.say(world.claude)
        #expect(world.log.addressed.isEmpty)
        world.store.perform(.reply(try #require(world.store.replies.front)))
        #expect(world.log.addressed == [world.claude.cardID])
    }

    @Test("An agent that leaves the board takes its slip")
    func agentLeaves() async {
        let world = World()
        world.screen.draft = "To"
        world.ask(world.claude)
        await world.start()
        await world.say(world.claude)
        world.directory.entries = [world.codex]
        await world.settle()
        #expect(world.store.replies.groups.isEmpty)
        #expect(world.log.marked.isEmpty)
    }

    @Test("Each board has its own store")
    func stores() {
        let world = World()
        let stores = CanvasReplyStores()
        let other = CanvasBoardState(document: CanvasDocument(title: "Other"))
        let store = stores.store(for: world.board, session: world.session)
        #expect(stores.store(for: world.board, session: world.session) === store)
        #expect(stores.store(for: other, session: world.session) !== store)
        #expect("\(store)" == "CanvasReplyStore")
    }
}
