import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// `look()` runs in the turn of the test, so no test waits for a timer.
@Suite("Chat messages that wait for their agent")
@MainActor
struct ChatSendQueueTests {
    private final class World {
        var time = Date(timeIntervalSince1970: 1_000)
        var readiness = ChatTerminalReadiness.State.starting
        var owesReturn = false
        var isChangingSettings = false
        var typed: [String] = []
        var closed = 0
        /// What the queue said about the messages: one is of the user.
        var readsScreen: [Bool] = []
        var log: [String] = []
        var states: [UUID: [ChatPendingMessage.State]] = [:]
    }

    private let world = World()
    private let records = ChatStartRecords()
    private let fixture: CanvasAgentProfileBoard
    private let queue: ChatSendQueue

    init() async throws {
        fixture = try await CanvasAgentProfileBoard()
        var parts = ChatSendQueue.Parts()
        parts.readiness = { [world] _, readsScreen in
            world.readsScreen.append(readsScreen)
            return world.readiness
        }
        parts.owesReturn = { [world] _ in world.owesReturn }
        parts.isChangingSettings = { [world] _ in world.isChangingSettings }
        parts.type = { [world] _, line in
            world.typed.append(line)
            return true
        }
        parts.update = { [world] _, _, id, state in world.states[id, default: []].append(state) }
        parts.closeViews = { [world] _, _ in world.closed += 1 }
        parts.records = records
        parts.now = { [world] in world.time }
        parts.facts = { _ in "facts" }
        parts.log = { [world] in world.log.append($0) }
        queue = ChatSendQueue(parts: parts)
    }

    private var card: CanvasCardID { fixture.lead.id }

    private func add(_ text: String, author: ChatPendingMessage.Author = .user) -> UUID {
        let message = ChatPendingMessage(
            text: text, author: author, sentAt: world.time, state: .held(.starting))
        queue.add(message, to: card, on: fixture.board, session: fixture.session)
        return message.id
    }

    private func look(after seconds: TimeInterval = 0) {
        world.time += seconds
        queue.look()
    }

    @Test("Held messages are typed one time each, in order, one Return at a time")
    func typesInOrder() {
        let ids = [add("one"), add("two")]
        look()
        #expect(world.typed.isEmpty)
        world.readiness = .ready
        look()
        // The program can connect before it draws its input field.
        #expect(world.typed.isEmpty)
        look(after: 1)
        #expect(world.typed == ["one"])
        world.owesReturn = true
        look()
        #expect(world.typed == ["one"])
        world.owesReturn = false
        look()
        look(after: 60)
        #expect(world.typed == ["one", "two"])
        #expect(ids.map { world.states[$0] } == [[.waiting], [.waiting]])
        #expect(queue.count(for: card) == 0)
    }

    @Test("A message of the user closes the views when it is typed, not one of an agent")
    func closesViews() {
        world.readiness = .ready
        _ = add("go")
        _ = add("tidy up", author: .agent(cardID: UUID(), name: "Codex"))
        look()
        #expect(world.closed == 0)
        look(after: 1)
        #expect(world.typed == ["go"] && world.closed == 1)
        look(after: 60)
        look(after: 60)
        #expect(world.typed == ["go", "tidy up"] && world.closed == 1)
    }

    @Test("A line that Rafu types for another reason goes first, and the settle time follows it")
    func otherLines() {
        world.readiness = .ready
        _ = add("go")
        world.isChangingSettings = true
        look()
        look(after: 5)
        #expect(world.typed.isEmpty)
        #expect(world.states.values.map(\.self) == [[.held(.otherLine)]])
        world.isChangingSettings = false
        _ = fixture.board.queueTerminalLine("/effort high", for: card, now: Date())
        look(after: 5)
        #expect(world.typed.isEmpty)
        fixture.board.pendingTerminalLines[card] = nil
        look()
        #expect(world.typed.isEmpty)
        look(after: 1)
        look(after: 5)
        #expect(world.typed == ["go"])
    }

    @Test("Nothing is typed at a question, and the settle time starts again after it")
    func question() {
        let id = add("go")
        world.readiness = .ready
        look()
        world.readiness = .approval
        look(after: 5)
        look(after: 5)
        #expect(world.states[id] == [.held(.approval)])
        world.readiness = .ready
        look()
        #expect(world.typed.isEmpty)
        look(after: 1)
        #expect(world.typed == ["go"])
    }

    @Test("A question at the start holds the message, and the input box lets it go")
    func startQuestion() {
        let id = add("go")
        world.readiness = .question
        look()
        look(after: 60)
        #expect(world.typed.isEmpty)
        #expect(world.states[id] == [.held(.question)])
        world.readiness = .ready
        look()
        look(after: 1)
        #expect(world.typed == ["go"])
        #expect(world.states[id] == [.held(.question), .waiting])
    }

    @Test("The log has each reason with its seconds, and never the text")
    func log() {
        _ = add("a secret text")
        look(after: 3)
        world.readiness = .question
        look(after: 9)
        world.readiness = .ready
        look()
        look(after: 1)
        let lines = world.log.map { $0.split(separator: " ").dropFirst(3).joined(separator: " ") }
        #expect(
            lines == [
                "waits: starting; facts, 0 s", "waits: question; facts, 12 s", "typed, 13 s",
            ])
        #expect(!world.log.joined().contains("secret"))
        world.readiness = .stopped
        _ = add("two")
        look()
        #expect(world.log.last?.hasSuffix("not sent, agent stopped, 0 s") == true)
    }

    @Test("Rafu can read the screen only while a message of the user waits")
    func readsForUserOnly() {
        _ = add("tidy up", author: .agent(cardID: UUID(), name: "Codex"))
        look()
        #expect(world.readsScreen == [false])
        _ = add("go")
        look()
        #expect(world.readsScreen == [false, true])
    }

    @Test("The queue looks often only while the agent starts or asks at its start")
    func lookInterval() {
        func interval(_ readiness: ChatTerminalReadiness.State?) -> Duration {
            ChatSendQueue.lookInterval(isReady: false, readiness: readiness)
        }
        #expect(ChatSendQueue.lookInterval(isReady: true, readiness: .ready) < .seconds(1))
        #expect(interval(.starting) < .seconds(1) && interval(.question) < .seconds(1))
        #expect(
            [.approval, .stopped, .noAgent, nil].map(interval)
                == Array(repeating: .seconds(5), count: 4))
    }

    @Test("A message that waits 15 minutes is not sent, and is never typed later")
    func expiry() {
        let id = add("go")
        look(after: ChatSendQueue.lifetime - 1)
        #expect(world.states[id] == nil)
        look(after: 1)
        #expect(world.states[id] == [.notSent(ChatSendQueue.expiredReason)])
        world.readiness = .ready
        look()
        look(after: 5)
        #expect(world.typed.isEmpty)
    }

    @Test("A start that failed gives its reason to each message")
    func failedStart() {
        records.begin(card, on: fixture.board.id, cli: .codex, instruction: nil)
        records.setStarting(card, true)
        world.readiness = .stopped
        let ids = [add("one"), add("two")]
        look()
        #expect(ids.allSatisfy { world.states[$0] == [.held(.stopped)] })
        records.setStarting(card, false)
        records.giveUp(card, reason: "No.")
        look()
        #expect(ids.allSatisfy { world.states[$0]?.last == .notSent("No.") })
        #expect(queue.count(for: card) == 0)
    }

    @Test("A resume that failed keeps the message for a new conversation")
    func failedResume() {
        world.readiness = .noAgent
        records.begin(card, on: fixture.board.id, cli: .codex, instruction: nil)
        let id = add("go")
        records.giveUp(card, reason: "No.", isResumeFailure: true)
        look()
        look(after: ChatSendQueue.shellGrace + 1)
        #expect(world.states[id] == [.held(.notResumed)])
        #expect(queue.count(for: card) == 1 && world.typed.isEmpty)
        // The user selects Start New Conversation.
        records.begin(card, on: fixture.board.id, cli: .codex, instruction: nil)
        world.readiness = .ready
        look()
        look(after: 1)
        #expect(world.typed == ["go"])
    }

    @Test("A terminal that stops, or stays at a shell, does not get the message")
    func shell() {
        let first = add("one")
        world.readiness = .noAgent
        look()
        look(after: ChatSendQueue.shellGrace - 1)
        #expect(world.states[first] == nil)
        look(after: 1)
        #expect(world.states[first] == [.notSent(ChatSendQueue.noAgentReason)])
        let second = add("two")
        world.readiness = .stopped
        look()
        #expect(world.states[second] == [.notSent(ChatStartHealth.notRunning)])
        #expect(world.typed.isEmpty)
    }

    @Test("The state goes to the chat after the caller added the message")
    func changeAfterAdd() async {
        world.readiness = .approval
        let id = add("go")
        #expect(world.states[id] == nil)
        #expect(await waitUntil { world.states[id] == [.held(.approval)] })
    }

    @Test("The files of a held message are in use until it is typed")
    func files() throws {
        let file = try #require(ChatAttachmentRef(path: "/tmp/a.png", kind: .image))
        let line = ChatAttachmentLine.make(text: "Look", attachments: [file])
        let message = ChatPendingMessage(
            text: line, displayText: "Look", attachments: [file], sentAt: world.time,
            state: .held(.starting))
        queue.add(message, to: card, on: fixture.board, session: fixture.session)
        #expect(queue.attachmentPaths == ["/tmp/a.png"])
        world.readiness = .ready
        look()
        look(after: 1)
        #expect(world.typed == [line])
        #expect(queue.attachmentPaths.isEmpty)
    }

    @Test("A card that is gone drops its messages")
    func removedCard() {
        _ = add("go")
        fixture.board.refreshResources { $0.cards.removeAll() }
        look()
        #expect(queue.count(for: card) == 0)
    }
}
