import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The store with invented agents: no file, no process, no real clock, and
/// nothing that speaks.
@Suite("Replies on the board: the store")
@MainActor
struct CanvasReplyStoreTests {
    @MainActor
    private final class World {
        let clock = LiveActivityTestClock()
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.reply-store-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        let claude = ChatFixtures.agent("Claude", cli: .claudeCode, program: .claudeCode)
        let codex = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
        let directory: ChatFixtureDirectory
        let conversations = ChatFixtureConversations([:])
        let requests = AgentRequestStore()
        let store: CanvasReplyStore
        private(set) var said: [String] {
            get { log.said }
            set { log.said = newValue }
        }
        var log: Log
        private var line: UInt64 = 0

        final class Log {
            var said: [String] = []
            var marked: [CanvasCardID] = []
            var addressed: [CanvasCardID] = []
        }

        init() {
            let log = Log()
            self.log = log
            directory = ChatFixtureDirectory([claude, codex])
            var parts = CanvasReplyStore.Parts()
            parts.services = .fixture(directory: directory, conversations: conversations)
            parts.requests = requests
            parts.clock = clock
            parts.appStart = clock.now
            parts.actions = .init(
                markReplyRead: { card, _, _ in log.marked.append(card) },
                announce: { text, _ in log.said.append(text) },
                address: { card, _ in log.addressed.append(card) },
                showCard: { _, _ in }, openChat: { _, _ in })
            store = CanvasReplyStore(board: board, session: session, parts: parts)
        }

        var screen: ChatScreenModel { EnsembleChatViewStates.shared.state(for: board).screen }
        var cards: [CanvasCardID] { store.replies.groups.map(\.card) }

        /// The reading runs on the next turns of the main actor.
        func start() async {
            store.start()
            await settle()
        }

        /// Nothing tells when a reading that changes nothing is done, so this
        /// gives each waiting task its turn.
        func settle() async { for _ in 0..<200 { await Task.yield() } }

        func add(_ kind: ChatEvent.Kind, to agent: ChatAgentEntry) {
            line += 1
            let conversation = conversations.fixture(agent.cardID)
            conversation.events.append(
                ChatEvent(
                    id: .init(sessionID: agent.name, line: line), order: line,
                    timestamp: clock.now, kind: kind))
            if case .agentReply = kind { conversation.unreadCount += 1 }
        }

        func ask(_ agent: ChatAgentEntry) {
            add(.userMessage(text: "Do it.", attachments: []), to: agent)
        }

        func say(_ agent: ChatAgentEntry, _ text: String = "Done.") async {
            add(.agentReply(text: text), to: agent)
            await settle()
        }
    }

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
        let group = try #require(world.store.replies.groups.first)
        #expect(group.id == .init(card: world.codex.cardID, kind: .question))
        #expect(group.request?.key == request.key)
        #expect(world.log.said == ["Codex asks: Run command."])
        world.requests.close(controllerID: controller, key: request.key)
        await world.settle()
        #expect(world.store.replies.groups.isEmpty)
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
