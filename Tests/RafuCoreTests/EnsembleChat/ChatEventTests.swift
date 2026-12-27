import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat events")
struct ChatEventTests {
    private static let marker = "SECRET-MARKER"

    private static func kinds() throws -> [ChatEvent.Kind] {
        let attachment = try #require(ChatAttachmentRef(path: "/tmp/\(marker).png", kind: .image))
        return [
            .userMessage(text: marker, attachments: [attachment]),
            .agentReply(text: marker),
            .thinking(text: marker),
            .step(
                ChatStep(
                    callID: marker, toolName: marker, summary: marker, detail: marker,
                    result: ChatStepResult(text: marker), subagentLabel: marker)),
            .subagent(
                ChatSubagent(
                    callID: marker, agentID: marker, name: marker, type: marker, model: marker,
                    state: .done, result: ChatStepResult(text: marker))),
            .taskList([ChatTask(title: marker, state: .inProgress)]),
            .peerMessage(
                ChatPeerMessage(
                    direction: .received, peerName: marker, text: marker, state: .held,
                    form: .bridgeLog)),
            .compaction(summary: marker),
            .sessionBoundary(.cleared(previous: marker)),
            .usage(ChatUsage(tokens: 12, contextWindow: 100, limitPercent: 3)),
            .settings(ChatAgentSettings(program: .codex, model: marker, effort: marker)),
            .notice(marker),
        ]
    }

    /// Every way that a log line or a test failure can print a value.
    private static func printed(_ value: Any) -> String {
        var dumped = ""
        dump(value, to: &dumped)
        return [String(describing: value), String(reflecting: value), "\([value])", dumped]
            .joined(separator: "\n")
    }

    @Test("Printing an event never shows its text")
    func descriptionHasNoText() throws {
        for kind in try Self.kinds() {
            let event = ChatEvent(
                id: .init(sessionID: Self.marker, line: 0), order: 0, timestamp: nil, kind: kind)
            #expect(!Self.printed(event).contains(Self.marker))
            #expect(!Self.printed(kind).contains(Self.marker))
            #expect(
                !Self.printed(ChatSourceUpdate.appended([event])).contains(Self.marker))
            var buffer = ChatConversationBuffer()
            buffer.append([event])
            #expect(!Self.printed(buffer).contains(Self.marker))
        }
    }

    @Test("Printing a part of an event, or a pending message, never shows its text")
    func partsHaveNoText() throws {
        let values: [Any] = [
            try #require(ChatAttachmentRef(path: "/\(Self.marker)", kind: .file)),
            ChatStep(callID: Self.marker, toolName: Self.marker, summary: Self.marker),
            ChatStepResult(text: Self.marker),
            ChatTask(title: Self.marker, state: .pending),
            ChatPeerMessage(
                direction: .sent, peerName: Self.marker, text: Self.marker, state: .delivered,
                form: .channelUserLine),
            ChatPendingMessage(
                text: Self.marker,
                attachments: [
                    try #require(ChatAttachmentRef(path: "/\(Self.marker)", kind: .file))
                ],
                sentAt: .now),
            ChatSubagent(callID: Self.marker, name: Self.marker, state: .working),
            ChatAttachmentLine.Parts(text: Self.marker, attachments: []),
            ChatFrameLine.Parts(text: Self.marker, frameID: UUID()),
            ChatBoardChange(
                place: .newFrame, frameID: UUID(), title: Self.marker,
                outcome: .failed(reason: Self.marker)),
        ]
        for value in values { #expect(!Self.printed(value).contains(Self.marker)) }
    }

    @Test("The description gives the kind and the counts")
    func descriptionHasKindAndCounts() {
        let event = ChatEvent(
            id: .init(sessionID: "s", line: 0), order: 0, timestamp: nil,
            kind: .userMessage(text: "hello", attachments: []))
        #expect("\(event)" == "ChatEvent(userMessage, 5 bytes, 0 attachments)")
    }

    @Test("A subagent counts its text and not its ids, and says its size")
    func subagentBytesAndSummary() {
        let subagent = ChatSubagent(
            callID: "call", agentID: "agent", name: "name", type: "type", model: "model",
            state: .failed, result: ChatStepResult(text: "result"))
        let kind = ChatEvent.Kind.subagent(subagent)
        #expect(kind.textByteCount == "nametypemodelresult".utf8.count)
        #expect("\(kind)" == "subagent, 19 bytes")
        #expect("\(subagent)" == "ChatSubagent(19 bytes)")
        let bare = ChatSubagent(callID: "call", name: "name", state: .working)
        #expect(ChatEvent.Kind.subagent(bare).textByteCount == 4)
    }

    @Test("A board change counts its title and its reason")
    func boardChangeBytes() {
        let built = ChatBoardChange(
            place: .filledFrame, frameID: UUID(), title: "Flow",
            outcome: .built(nodeIDs: [UUID()], links: 1))
        #expect(ChatEvent.Kind.boardChange(built).textByteCount == 4)
        #expect("\(ChatEvent.Kind.boardChange(built))" == "boardChange, 4 bytes")
        let failed = ChatBoardChange(
            place: .board, frameID: nil, title: nil, outcome: .failed(reason: "Full"))
        #expect(failed.textByteCount == 4)
    }

    @Test("An attachment needs a short absolute path with no control character")
    func attachmentPath() {
        let longest = "/" + String(repeating: "a", count: ChatAttachmentLimits.pathBytes - 1)
        #expect(ChatAttachmentRef(path: "/tmp/a picture.png", kind: .image) != nil)
        #expect(ChatAttachmentRef(path: longest, kind: .file) != nil)
        #expect(ChatAttachmentRef(path: longest + "a", kind: .file) == nil)
        #expect(ChatAttachmentRef(path: "tmp/a.png", kind: .image) == nil)
        #expect(ChatAttachmentRef(path: "", kind: .file) == nil)
        for bad in ["\n", "\r", "\u{1B}", "\0", "\u{2028}"] {
            #expect(ChatAttachmentRef(path: "/tmp/a\(bad)b", kind: .file) == nil)
        }
    }
}
