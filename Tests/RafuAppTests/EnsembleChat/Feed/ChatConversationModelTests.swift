import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat conversation")
@MainActor
struct ChatConversationModelTests {
    private final class Clock {
        var time = Date(timeIntervalSince1970: 1_000)
    }

    private let clock = Clock()

    private func model(items: Int = 2_000, bytes: Int = 4 << 20) -> ChatConversationModel {
        ChatConversationModel(
            limits: ChatConversationLimits(items: items, bytes: bytes),
            now: { [clock] in clock.time })
    }

    private static func session(_ id: String) -> ChatSessionRef {
        ChatSessionRef(program: .codex, sessionID: id, fileURL: URL(filePath: "/x/\(id).jsonl"))
    }

    private static func event(
        _ kind: ChatEvent.Kind, _ line: UInt64, at seconds: TimeInterval? = nil, in id: String = "a"
    ) -> ChatEvent {
        ChatEvent(
            id: .init(sessionID: id, line: line), order: line,
            timestamp: seconds.map(Date.init(timeIntervalSince1970:)), kind: kind)
    }

    private static func reply(
        _ text: String, _ line: UInt64, at seconds: TimeInterval? = nil, in id: String = "a"
    ) -> ChatEvent {
        event(.agentReply(text: text), line, at: seconds, in: id)
    }

    private static func received(
        _ text: String, from name: String = "@codex", _ line: UInt64, at seconds: TimeInterval
    ) -> ChatEvent {
        event(
            .peerMessage(
                ChatPeerMessage(
                    direction: .received, peerName: name, text: text, state: .delivered,
                    form: .prefixedUserLine)), line, at: seconds)
    }

    private static func bridge(
        _ text: String, _ direction: ChatPeerMessage.Direction = .received,
        name: String = "@codex", card: CanvasCardID = CanvasCardID(), at seconds: TimeInterval
    ) -> ChatPeerLogEntry {
        ChatPeerLogEntry(
            id: UUID(), date: Date(timeIntervalSince1970: seconds), peerCardID: card,
            message: ChatPeerMessage(
                direction: direction, peerName: name, text: text, state: .delivered,
                form: .bridgeLog))
    }

    private static func texts(_ model: ChatConversationModel) -> [String] {
        model.events.map { event in
            switch event.kind {
            case .agentReply(let text), .userMessage(let text, _): text
            case .peerMessage(let message):
                "\(message.form == .bridgeLog ? "b" : "f"):\(message.text)"
            case .step(let step): "\(step.callID ?? "-")=\(step.result?.text ?? "-")"
            case .sessionBoundary: "|"
            default: "?"
            }
        }
    }

    private static func isRising(_ model: ChatConversationModel) -> Bool {
        zip(model.events, model.events.dropFirst()).allSatisfy { $0.order < $1.order }
    }

    // MARK: Order

    @Test("A new session comes after the old one, with a rising order")
    func sessionChange() {
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.reply("1", 8), Self.reply("2", 9)]))
        model.apply(.sessionChanged(Self.session("b"), .cleared(previous: nil)))
        model.apply(.appended([Self.reply("3", 0, in: "b")]))
        #expect(Self.texts(model) == ["1", "2", "|", "3"])
        #expect(Self.isRising(model))

        // Only the session of the source goes, when the new file is read.
        model.apply(.reset)
        #expect(Self.texts(model) == ["1", "2", "|", "3"])
        model.apply(.appended([Self.reply("3b", 0, in: "b")]))
        #expect(Self.texts(model) == ["1", "2", "|", "3b"])
        #expect(Self.isRising(model))
    }

    @Test("A file that is replaced again and again never empties the chat")
    func replacedFile() {
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.reply("1", 0), Self.reply("2", 1)]))
        for count in 3...6 {
            model.apply(.reset)
            #expect(model.isCatchingUp && model.events.count == count - 1)
            // Another change in the meantime does not show a part of the file.
            model.setBridgeEntries([])
            model.apply(.appended([Self.reply("1", 0)]), isAtEnd: false)
            model.endMonitors()
            #expect(model.events.count == count - 1)
            model.apply(.appended((1..<count).map { Self.reply("\($0 + 1)", UInt64($0)) }))
            #expect(!model.isCatchingUp)
            #expect(Self.texts(model) == (1...count).map(String.init))
        }
        // The new file has no line that shows, or it cannot be read.
        model.apply(.reset)
        model.apply(.appended([]))
        #expect(model.events.isEmpty)
        model.apply(.appended([Self.reply("1", 0)]))
        model.apply(.reset)
        model.apply(.problem(.fileUnreadable))
        #expect(model.events.isEmpty && !model.isCatchingUp)
    }

    @Test("The model stays when the item limit removes old items, and a new session has none")
    func settings() {
        let model = model(items: 2)
        let settings = ChatAgentSettings(program: .codex, model: "gpt-a", effort: "low")
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.event(.settings(settings), 0)]))
        model.apply(.appended((1...5).map { Self.reply("\($0)", $0) }))
        #expect(model.settings == settings)
        #expect(Self.texts(model) == ["4", "5"])
        #expect(model.droppedCount == 3)
        model.apply(.sessionChanged(Self.session("b"), .cleared(previous: nil)))
        #expect(model.settings == nil)
    }

    @Test("A step with its result takes the place of the call")
    func stepResult() {
        let step = { (id: String, result: String?) in
            ChatEvent.Kind.step(
                ChatStep(
                    callID: id, toolName: "t", summary: "s",
                    result: result.map { ChatStepResult(text: $0) }))
        }
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.event(step("x", nil), 0), Self.event(step("y", nil), 1)]))
        model.apply(.appended([Self.reply("r", 2), Self.event(step("x", "ok"), 3)]))
        #expect(Self.texts(model) == ["x=ok", "y=-", "r"])
        #expect(model.events.first?.id.line == 0)
        #expect(Self.isRising(model))
    }

    // MARK: Bridge messages

    @Test("Bridge messages go to their time, and a message in the file shows one time")
    func bridgeMerge() {
        let card = CanvasCardID()
        let model = model()
        model.setBridgeEntries([
            Self.bridge("early", at: 5), Self.bridge(" twice\n", at: 11),
            Self.bridge("twice", at: 21), Self.bridge("mine", .sent, at: 22),
            Self.bridge("by id", name: "Builder", card: card, at: 23),
            Self.bridge("other peer", name: "@grok", at: 24),
        ])
        #expect(model.events.count == 6)
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(
            .appended([
                Self.reply("r1", 0, at: 10), Self.received("twice", 1, at: 12),
                Self.received("mine", 2, at: 22.5),
                Self.received("by id", from: card.rawValue.uuidString, 3, at: 23.5),
                Self.received("other peer", 4, at: 24.5), Self.reply("r2", 5, at: 30),
            ]))
        #expect(
            Self.texts(model) == [
                "b:early", "r1", "f:twice", "b:twice", "b:mine", "f:mine", "f:by id",
                "b:other peer", "f:other peer", "r2",
            ])
        #expect(Self.isRising(model))
    }

    @Test("A long message that the reader cut shows one time")
    func bridgeCutText() {
        let long = String(repeating: "x", count: 200_000)
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.received(ChatPeerText.comparable(long), 0, at: 10)]))
        model.setBridgeEntries([Self.bridge(long + "\n", at: 9)])
        #expect(model.events.count == 1)
        // An expired message leaves the log, and then the chat.
        model.setBridgeEntries([Self.bridge("held", at: 11)])
        #expect(model.events.count == 2)
        model.setBridgeEntries([])
        #expect(model.events.count == 1)
    }

    @Test("Without times, new lines use the arrival time and old lines stay together")
    func bridgeWithoutTimes() {
        let model = model()
        model.setBridgeEntries([Self.bridge("m", at: 1_005)])
        model.apply(.sessionChanged(Self.session("a"), .started))
        clock.time = Date(timeIntervalSince1970: 1_010)
        model.apply(.appended([Self.reply("old", 0)]), isOld: true)
        model.apply(.appended([Self.reply("new", 1)]))
        #expect(Self.texts(model) == ["old", "b:m", "new"])
    }

    // MARK: Limits

    // MARK: Background tasks

    private static func task(
        _ id: String, _ kind: ChatBackgroundTask.Kind = .command,
        state: ChatBackgroundTask.State = .working, limit: Int? = nil
    ) -> ChatEvent.Kind {
        .backgroundTask(
            ChatBackgroundTask(
                callID: id, taskID: "task" + id, kind: kind, name: id, state: state,
                timeLimitMs: limit))
    }

    private static func states(_ model: ChatConversationModel) -> [ChatBackgroundTask.State] {
        model.events.compactMap { event in
            if case .backgroundTask(let task) = event.kind { task.state } else { nil }
        }
    }

    @Test("A background command takes the place of its step, and counts until it ends")
    func backgroundCommand() {
        let model = model()
        model.setLive(true)
        model.apply(.sessionChanged(Self.session("a"), .started))
        let step = ChatStep(callID: "c", toolName: "Bash", summary: "make")
        model.apply(.appended([Self.event(.step(step), 1, at: 10), Self.reply("Go", 2, at: 11)]))
        model.apply(.appended([Self.event(Self.task("c"), 3, at: 12)]))
        #expect(model.events.count == 2)
        #expect(model.events.first?.id.line == 1)
        #expect(model.events.first?.timestamp == Date(timeIntervalSince1970: 10))
        #expect(model.runningWork == AgentBackgroundWork(commands: 1))
        #expect(model.workEvents.count == 1)
        model.apply(.appended([Self.event(Self.task("c", state: .failed), 4, at: 20)]))
        #expect(model.events.count == 2 && model.runningWork.isEmpty)
        #expect(Self.states(model) == [.failed])
    }

    @Test("Nothing runs any more when the program is gone or is a new one")
    func backgroundCutOff() {
        let model = model()
        model.setLive(true)
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(
            .appended([
                Self.event(Self.task("old"), 1, at: 10), Self.event(Self.task("new"), 2, at: 30),
            ]))
        model.setProgramStart(Date(timeIntervalSince1970: 20))
        #expect(Self.states(model) == [.stopped, .working])
        model.setLive(false)
        #expect(Self.states(model) == [.stopped, .stopped])
    }

    @Test("A monitor ends at its time limit, and one with no limit does not")
    func monitorLimit() {
        let model = model()
        model.setLive(true)
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(
            .appended([
                Self.event(Self.task("m", .monitor, limit: 60_000), 1, at: 1_000),
                Self.event(Self.task("n", .monitor), 2, at: 1_000),
            ]))
        #expect(model.runningWork == AgentBackgroundWork(monitors: 2))
        clock.time += 59
        model.endMonitors()
        #expect(model.runningWork.monitors == 2)
        clock.time += 1
        model.endMonitors()
        #expect(Self.states(model) == [.done, .working])
        model.stop()
    }

    @Test("The oldest items go at the item limit and at the byte limit")
    func limits() {
        let model = model(items: 3)
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.setBridgeEntries([Self.bridge("before", at: 1), Self.bridge("last", at: 99)])
        model.apply(.appended((0..<5).map { Self.reply("\($0)", $0, at: 10 + Double($0)) }))
        #expect(Self.texts(model) == ["3", "4", "b:last"])
        #expect(model.droppedCount == 3)
        // The file is read again, so the count starts again.
        model.apply(.reset)
        model.apply(.appended([]))
        #expect(model.droppedCount == 0)

        let small = self.model(bytes: 10)
        small.apply(.sessionChanged(Self.session("a"), .started))
        small.apply(.appended([Self.reply("123456", 0), Self.reply("789012", 1)]))
        #expect(Self.texts(small) == ["789012"])
        #expect(small.droppedCount == 1)
    }

    // MARK: Unread

    @Test("Old lines of an agent that the user never opened are read; later replies are not")
    func unreadFirstVisit() {
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([Self.reply("1", 0, at: 1)]), isOld: true)
        #expect(model.unreadCount == 0)
        #expect(model.readPoint == .init(sessionID: "a", line: 0))
        model.apply(
            .appended([
                Self.event(.userMessage(text: "u", attachments: []), 1, at: 1_001),
                Self.reply("2", 2, at: 1_002), Self.received("p", 3, at: 1_003),
            ]))
        model.setBridgeEntries([
            Self.bridge("n", at: 1_004), Self.bridge("s", .sent, at: 1_004),
            Self.bridge("before the chat", at: 999),
        ])
        #expect(model.unreadCount == 3)

        clock.time = Date(timeIntervalSince1970: 1_010)
        model.markRead()
        #expect(model.unreadCount == 0)
        #expect(model.readPoint == .init(sessionID: "a", line: 3))
        model.apply(.appended([Self.reply("3", 4, at: 1_011)]))
        #expect(model.unreadCount == 1)
    }

    @Test("The mark of an earlier run decides which old lines are read")
    func unreadRestored() {
        let model = model()
        model.restore(.init(sessionID: "a", line: 1))
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended((0..<4).map { Self.reply("\($0)", $0) }), isOld: true)
        #expect(model.unreadCount == 2)

        let other = self.model()
        other.restore(.init(sessionID: "z", line: 50))
        other.apply(.sessionChanged(Self.session("a"), .started))
        other.apply(.appended([Self.reply("1", 0)]), isOld: true)
        #expect(other.unreadCount == 1)
    }

    // MARK: Sent messages

    @Test("A sent message waits, is recorded by its line, or is not confirmed after 90 seconds")
    func pending() throws {
        let model = model()
        defer { model.stop() }
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.addPending(ChatPendingMessage(text: "hello  there", sentAt: clock.time))
        model.addPending(ChatPendingMessage(text: "lost", sentAt: clock.time))
        #expect(model.events.isEmpty)
        #expect(model.problem == nil)

        let line = Self.event(.userMessage(text: "hello there", attachments: []), 0)
        model.apply(.appended([line]))
        #expect(model.pending.map(\.state) == [.recorded(line.id), .waiting])

        clock.time += 89
        model.confirmPending()
        #expect(model.pending.last?.state == .waiting)
        clock.time += 1
        model.confirmPending()
        #expect(model.pending.last?.state == .unconfirmed)
    }

    @Test("An idle agent gets 30 seconds, and never a time in which it worked")
    func pendingWhileIdle() {
        let model = model()
        defer { model.stop() }
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.addPending(ChatPendingMessage(text: "queued", sentAt: clock.time))
        // It works for 40 seconds, so the message can be in its queue.
        clock.time += 40
        model.setIdle(true)
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.waiting])
        clock.time += 29
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.waiting])
        model.setIdle(false)
        clock.time += 5
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.waiting])
        model.setIdle(true)
        model.addPending(ChatPendingMessage(text: "lost", sentAt: clock.time))
        clock.time += 30
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.unconfirmed, .unconfirmed])
    }

    @Test("Lines that the source left out count as dropped until the file is read again")
    func skippedLines() {
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.noteSkippedLines(7)
        model.apply(.appended([Self.reply("1", 7)]))
        #expect(model.droppedCount == 7)
        // A later read that leaves nothing out does not change it.
        model.noteSkippedLines(0)
        model.apply(.appended([Self.reply("2", 8)]))
        #expect(model.droppedCount == 7)
        model.apply(.reset)
        model.apply(.appended([]))
        #expect(model.droppedCount == 0)
    }

    @Test("The list of sent messages has a limit, and a waiting message goes last")
    func pendingLimit() {
        let model = model()
        defer { model.stop() }
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.addPending(ChatPendingMessage(text: "waits", sentAt: clock.time))
        for index in 0..<UInt64(ChatConversationModel.pendingLimit) {
            model.addPending(ChatPendingMessage(text: "m\(index)", sentAt: clock.time))
            model.apply(
                .appended([Self.event(.userMessage(text: "m\(index)", attachments: []), index)]))
        }
        #expect(model.pending.count == ChatConversationModel.pendingLimit)
        #expect(model.pending.first?.text == "waits")
    }

    @Test("A problem goes away with the next events")
    func problem() {
        let model = model()
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.problem(.formatNotRecognized))
        #expect(model.problem == .formatNotRecognized)
        model.apply(.appended([Self.reply("1", 0)]))
        #expect(model.problem == nil)
    }

    @Test("A held message waits 90 seconds from the moment Rafu types it")
    func heldThenTyped() {
        let model = model()
        defer { model.stop() }
        let held = ChatPendingMessage(text: "go", sentAt: clock.time, state: .held(.starting))
        model.addPending(held)
        clock.time += 300
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.held(.starting)])
        model.updatePending(id: held.id, state: .waiting)
        model.updatePending(id: UUID(), state: .unconfirmed)
        clock.time += 89
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.waiting])
        clock.time += 1
        model.confirmPending()
        #expect(model.pending.map(\.state) == [.unconfirmed])
    }

    @Test("Lines with no time that are read again do not confirm a later message")
    func secondRead() {
        let model = model()
        defer { model.stop() }
        let old = Self.event(.userMessage(text: "go", attachments: []), 0)
        model.apply(.sessionChanged(Self.session("a"), .started))
        model.apply(.appended([old]))
        model.addPending(ChatPendingMessage(text: "go", sentAt: clock.time))
        model.apply(.reset)
        model.apply(.appended([old]))
        #expect(model.pending.map(\.state) == [.waiting])
        let new = Self.event(.userMessage(text: "go", attachments: []), 1)
        model.apply(.appended([new]))
        #expect(model.pending.map(\.state) == [.recorded(new.id)])
    }
}
