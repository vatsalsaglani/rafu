import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat pending messages")
struct ChatPendingReconcilerTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func pending(_ text: String, after seconds: TimeInterval = 0) -> ChatPendingMessage {
        ChatPendingMessage(text: text, sentAt: start + seconds)
    }

    private func event(
        _ line: UInt64, _ kind: ChatEvent.Kind, at seconds: TimeInterval? = nil
    ) -> ChatEvent {
        ChatEvent(
            id: .init(sessionID: "s", line: line), order: line,
            timestamp: seconds.map { start + $0 }, kind: kind)
    }

    private func userLine(
        _ line: UInt64, _ text: String, at seconds: TimeInterval? = nil
    ) -> ChatEvent {
        event(line, .userMessage(text: text, attachments: []), at: seconds)
    }

    private func recorded(_ line: UInt64) -> ChatPendingMessage.State {
        .recorded(.init(sessionID: "s", line: line))
    }

    @Test("An equal text sent twice matches two lines, the oldest entry first")
    func equalTextTwice() {
        let sent = [pending("yes"), pending("yes", after: 1)]
        let first = ChatPendingReconciler.reconcile(
            sent, with: [userLine(4, "yes")], now: start + 2)
        #expect(first.map(\.state) == [recorded(4), .waiting])
        // The same line again must not use up the second entry.
        let again = ChatPendingReconciler.reconcile(
            first, with: [userLine(4, "yes")], now: start + 3)
        #expect(again == first)
        let second = ChatPendingReconciler.reconcile(
            again, with: [userLine(9, "yes")], now: start + 4)
        #expect(second.map(\.state) == [recorded(4), recorded(9)])
        #expect(second.map(\.id) == sent.map(\.id))
    }

    @Test("White space does not stop a match, other text does")
    func normalizedText() {
        let result = ChatPendingReconciler.reconcile(
            [pending(" run  the\ntests "), pending("Run the tests")],
            with: [userLine(1, "run the tests\n")], now: start)
        #expect(result.map(\.state) == [recorded(1), .waiting])
    }

    @Test("A late line still confirms its message")
    func lateLine() {
        let late = start + ChatPendingReconciler.confirmationInterval
        let expired = ChatPendingReconciler.reconcile([pending("go")], with: [], now: late)
        #expect(expired.map(\.state) == [.unconfirmed])
        let result = ChatPendingReconciler.reconcile(
            expired, with: [userLine(2, "go")], now: late + 60)
        #expect(result.map(\.state) == [recorded(2)])
    }

    @Test("A waiting entry comes before an older unconfirmed one")
    func waitingBeforeUnconfirmed() {
        var old = pending("go")
        old.setState(.unconfirmed, at: start)
        let result = ChatPendingReconciler.reconcile(
            [old, pending("go", after: 200)], with: [userLine(2, "go")], now: start + 201)
        #expect(result.map(\.state) == [.unconfirmed, recorded(2)])
    }

    @Test("A line that is never recorded leaves an unconfirmed entry, never none")
    func neverRecorded() {
        let interval = ChatPendingReconciler.confirmationInterval
        let sent = [pending("one"), pending("two", after: 1)]
        let before = ChatPendingReconciler.reconcile(
            sent, with: [userLine(1, "one")], now: start + interval)
        #expect(before.map(\.state) == [recorded(1), .waiting])
        let after = ChatPendingReconciler.reconcile(
            before, with: [], now: start + interval * 100)
        #expect(after.map(\.state) == [recorded(1), .unconfirmed])
    }

    @Test("A caller can set how long an entry waits")
    func customInterval() {
        func state(after seconds: TimeInterval) -> ChatPendingMessage.State? {
            ChatPendingReconciler.reconcile(
                [pending("go")], with: [], now: start + seconds, confirmationInterval: 90
            ).first?.state
        }
        #expect(state(after: 89) == .waiting)
        #expect(state(after: 90) == .unconfirmed)
    }

    @Test("A peer message or a reply with the same text does not match")
    func peerMessageDoesNotMatch() {
        let events = [
            event(
                1,
                .peerMessage(
                    ChatPeerMessage(
                        direction: .received, peerName: "codex", text: "go", state: .delivered,
                        form: .prefixedUserLine))),
            event(2, .agentReply(text: "go")),
            event(3, .compaction(summary: "go")),
        ]
        let result = ChatPendingReconciler.reconcile([pending("go")], with: events, now: start)
        #expect(result.map(\.state) == [.waiting])
    }

    @Test("A line from before the message does not match")
    func olderLineDoesNotMatch() {
        let result = ChatPendingReconciler.reconcile(
            [pending("go")], with: [userLine(1, "go", at: -30), userLine(2, "go", at: 0.5)],
            now: start + 1)
        #expect(result.map(\.state) == [recorded(2)])
    }

    @Test("A lost message and the same text again: the line belongs to the later one")
    func lostThenSentAgain() {
        let sent = [pending("hey"), pending("hey", after: 40)]
        let line = userLine(4, "hey", at: 41)
        let result = ChatPendingReconciler.reconcile(sent, with: [line], now: start + 42)
        #expect(result.map(\.state) == [.unconfirmed, recorded(4)])
        // The file is read again.
        #expect(
            ChatPendingReconciler.reconcile(result, with: [line], now: start + 43) == result)
    }

    @Test("A recorded message ends the wait of the ones before it, not after it")
    func laterLineEndsWait() {
        let sent = [pending("a"), pending("b", after: 1), pending("c", after: 2)]
        let result = ChatPendingReconciler.reconcile(
            sent, with: [userLine(1, "b", at: 3)], now: start + 3)
        #expect(result.map(\.state) == [.unconfirmed, recorded(1), .waiting])
        // Lines of one read can be in another order.
        let swapped = ChatPendingReconciler.reconcile(
            sent, with: [userLine(1, "b", at: 3), userLine(2, "a", at: 3)], now: start + 3)
        #expect(swapped.map(\.state) == [recorded(2), recorded(1), .waiting])
    }

    @Test("A held message matches no line, and waits from the time Rafu types it")
    func heldMessage() {
        var held = ChatPendingMessage(text: "go", sentAt: start, state: .held(.starting))
        let line = userLine(1, "go", at: 5)
        #expect(
            ChatPendingReconciler.reconcile([held], with: [line], now: start + 1_000)
                == [held])
        held.setState(.waiting, at: start + 500)
        #expect(held.typingDate == start + 500)
        let typed = ChatPendingReconciler.reconcile([held], with: [line], now: start + 510)
        #expect(typed.map(\.state) == [.waiting])
        let done = ChatPendingReconciler.reconcile(
            typed, with: [userLine(2, "go", at: 501)], now: start + 510)
        #expect(done.map(\.state) == [recorded(2)])
    }

    @Test("Equal texts of two authors keep their authors, by time")
    func equalTextOfTwoAuthors() {
        let agent = ChatPendingMessage.Author.agent(cardID: UUID(), name: "Claude Code")
        let sent = [
            ChatPendingMessage(text: "go", author: agent, sentAt: start),
            pending("go", after: 10),
        ]
        let first = ChatPendingReconciler.reconcile(
            sent, with: [userLine(1, "go", at: 2)], now: start + 11)
        #expect(first.map(\.state) == [recorded(1), .waiting])
        #expect(first[0].author == agent)
    }
}
