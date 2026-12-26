import Testing

@testable import RafuCore

@Suite("Ensemble Chat conversation buffer")
struct ChatConversationBufferTests {
    private func replies(_ lines: Range<UInt64>, bytes: Int = 1) -> [ChatEvent] {
        lines.map {
            ChatEvent(
                id: .init(sessionID: "s", line: $0), order: $0, timestamp: nil,
                kind: .agentReply(text: String(repeating: "x", count: bytes)))
        }
    }

    @Test("The item limit drops the oldest events and counts them")
    func itemLimit() {
        var buffer = ChatConversationBuffer(itemLimit: 3, byteLimit: 1_000)
        buffer.append(replies(0..<3))
        #expect(buffer.droppedCount == 0)
        buffer.append(replies(3..<5))
        #expect(buffer.events.map(\.order) == [2, 3, 4])
        #expect(buffer.droppedCount == 2)
        #expect(buffer.byteCount == 3)
        buffer.append(replies(5..<15))
        #expect(buffer.events.map(\.order) == [12, 13, 14])
        #expect(buffer.droppedCount == 12)
    }

    @Test("The byte limit drops the oldest events and counts them")
    func byteLimit() {
        var buffer = ChatConversationBuffer(itemLimit: 100, byteLimit: 25)
        buffer.append(replies(0..<2, bytes: 10))
        #expect(buffer.droppedCount == 0)
        buffer.append(replies(2..<3, bytes: 10))
        #expect(buffer.events.map(\.order) == [1, 2])
        #expect(buffer.byteCount == 20)
        #expect(buffer.droppedCount == 1)
    }

    @Test("An event larger than the byte limit does not stay")
    func oversizedEvent() {
        var buffer = ChatConversationBuffer(itemLimit: 100, byteLimit: 25)
        buffer.append(replies(0..<1, bytes: 26))
        #expect(buffer.events.isEmpty)
        #expect(buffer.byteCount == 0)
        #expect(buffer.droppedCount == 1)
    }

    @Test("Reset empties the buffer and its count")
    func reset() {
        var buffer = ChatConversationBuffer(itemLimit: 1, byteLimit: 25)
        buffer.append(replies(0..<2))
        buffer.reset()
        #expect(buffer == ChatConversationBuffer(itemLimit: 1, byteLimit: 25))
    }
}
