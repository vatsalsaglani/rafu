import Foundation

/// Turns the lines of one program's session file into chat events.
///
/// A reader sees each line one time, in order, and keeps only small state: the
/// open tool calls and the last figures. A line type it does not know gives no
/// event and is never a failure.
protocol ChatLineReader: Sendable {
    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents)
}

/// The events of one line, with their ids.
struct ChatLineEvents {
    let sessionID: String
    let line: UInt64
    /// See `ChatEvent.folder`.
    var folder: String?
    private(set) var events: [ChatEvent] = []

    init(sessionID: String, line: UInt64) {
        self.sessionID = sessionID
        self.line = line
    }

    mutating func append(_ kind: ChatEvent.Kind, at timestamp: Date?) {
        append(kind, at: timestamp, line: line, part: events.count)
    }

    /// Adds the event of an earlier line that a reader held back.
    mutating func appendHeld(_ kind: ChatEvent.Kind, at timestamp: Date?, line: UInt64) {
        append(kind, at: timestamp, line: line, part: 0)
    }

    private mutating func append(
        _ kind: ChatEvent.Kind, at timestamp: Date?, line: UInt64, part: Int
    ) {
        var kind = kind
        // The same for each program: a line that Rafu typed, or the text of the
        // `Stop` hook, is no message of the user.
        if case .userMessage(let text, _) = kind, let blocks = ChatViewCheckNote.blocks(in: text) {
            kind = .viewCheck(blocks: blocks)
        }
        let isReply = if case .agentReply = kind { true } else { false }
        events.append(
            ChatEvent(
                id: .init(sessionID: sessionID, line: line, part: part),
                // Rises in one file. The consumer numbers across sessions.
                order: line << 20 | UInt64(min(part, 0xF_FFFF)),
                timestamp: timestamp, kind: kind, folder: isReply ? folder : nil))
    }
}

/// The folder that the lines of a session file record.
struct ChatReaderFolder: Sendable {
    private(set) var path: String?

    /// - Parameter value: The `cwd` of a line. The rows share one text for one folder.
    mutating func read(_ value: Any?) {
        guard let new = AgentHistoryJSON.nonEmptyString(value), new != path,
            ChatAttachmentRef.problem(inPath: new) == nil
        else { return }
        path = AgentHistoryJSON.native(new)
    }
}

/// The tool calls that have no result yet, so that the event with the result is
/// complete.
struct ChatOpenCalls: Sendable {
    /// Calls that never get a result (an interrupted turn) must not pile up.
    static let limit = 256

    private var steps: [String: ChatStep] = [:]

    mutating func open(_ step: ChatStep) {
        guard let callID = step.callID else { return }
        if steps.count >= Self.limit { steps.removeAll() }
        steps[callID] = step
    }

    mutating func close(callID: String?, output: String, isError: Bool) -> ChatStep {
        let call = callID.flatMap { steps.removeValue(forKey: $0) }
        return ChatReaderText.step(
            call ?? ChatStep(callID: callID, toolName: "tool", summary: ""),
            output: output, isError: isError)
    }
}

/// The subagents that one session started, so that a later report is complete.
struct ChatSubagentCalls: Sendable {
    static let limit = 256

    struct Call: Sendable {
        /// Without its result: the consumer keeps that one.
        fileprivate(set) var subagent: ChatSubagent
        let start: Date?
    }

    private var calls: [String: Call] = [:]
    private var callIDs: [String: String] = [:]
    /// The call ids, the oldest first.
    private var order: [String] = []

    mutating func open(_ subagent: ChatSubagent, at start: Date?) {
        if calls[subagent.callID] == nil { order.append(subagent.callID) }
        calls[subagent.callID] = Call(subagent: subagent, start: start)
        if let id = subagent.agentID { callIDs[id] = subagent.callID }
        guard order.count > Self.limit else { return }
        let oldest = order.removeFirst()
        calls[oldest] = nil
        callIDs = callIDs.filter { $0.value != oldest }
    }

    func contains(callID: String?) -> Bool { callID.map { calls[$0] != nil } ?? false }

    func callID(agentID: String?) -> String? { agentID.flatMap { callIDs[$0] } }

    /// The new report. Nil when the call is not known.
    mutating func update(
        _ callID: String?, _ change: (inout ChatSubagent, Call) -> Void
    ) -> ChatSubagent? {
        guard let callID, var call = calls[callID] else { return nil }
        var subagent = call.subagent
        change(&subagent, call)
        if let id = subagent.agentID { callIDs[id] = callID }
        call.subagent = subagent
        call.subagent.result = nil
        calls[callID] = call
        return subagent
    }
}

extension ChatSubagentCalls.Call {
    func durationMs(to end: Date?) -> Int? {
        guard let start, let end, end >= start else { return nil }
        return Int((end.timeIntervalSince(start) * 1_000).rounded())
    }
}

/// Builds bounded text for the readers.
enum ChatReaderText {
    /// The UTF-8 limit of one message.
    static let messageBytes = 128 << 10
    /// The UTF-8 limit of the arguments, and of the result, of one step.
    static let stepBytes = 16 << 10
    static let taskCount = 200

    static func message(_ text: String) -> String {
        let cut = cut(text, bytes: messageBytes)
        return cut.isTruncated ? cut.text + "…" : cut.text
    }

    static func step(
        callID: String?, toolName: String, summary: String, input: Any?
    ) -> ChatStep {
        ChatStep(
            callID: callID, toolName: AgentHistoryText.singleLine(toolName, limit: 120),
            summary: summary,
            detail: AgentHistoryEntryText.toolInputDetail(input).map {
                cut($0, bytes: stepBytes).text
            })
    }

    static func step(_ call: ChatStep, output: String, isError: Bool) -> ChatStep {
        ChatStep(
            callID: call.callID, toolName: call.toolName, summary: call.summary,
            detail: call.detail, result: result(output),
            isError: isError, subagentLabel: call.subagentLabel)
    }

    static func result(_ text: String) -> ChatStepResult {
        let result = cut(text, bytes: stepBytes)
        return ChatStepResult(text: result.text, isTruncated: result.isTruncated)
    }

    /// A name, a type or a model of a subagent.
    static func label(_ value: Any?) -> String? {
        AgentHistoryJSON.nonEmptyString(value).map {
            AgentHistoryJSON.native(AgentHistoryText.singleLine($0, limit: 200))
        }
    }

    static func task(title: String, status: String?) -> ChatTask {
        // `done` is Antigravity's word, `completed` is Grok Build's.
        let state: ChatTask.State =
            switch status {
            case "pending": .pending
            case "in_progress": .inProgress
            case "done", "completed": .completed
            default: .other
            }
        return ChatTask(title: AgentHistoryText.singleLine(title, limit: 500), state: state)
    }

    /// Cuts at a whole character. The copy does not keep the full text alive.
    static func cut(_ text: String, bytes: Int) -> (text: String, isTruncated: Bool) {
        guard text.utf8.count > bytes else { return (AgentHistoryJSON.native(text), false) }
        var end = text.utf8.index(text.startIndex, offsetBy: bytes)
        while end > text.startIndex, end.samePosition(in: text.unicodeScalars) == nil {
            end = text.utf8.index(before: end)
        }
        return (AgentHistoryJSON.native(String(text[..<end])), true)
    }
}

/// The text that Rafu's bridge writes around a message between agents
/// (`CanvasBridgeMessage.framedText`).
enum ChatPeerFrame {
    private static let opening = "Ensemble message from "

    /// Nil when the text does not start with Rafu's own first line. The name is
    /// the mention (`@name`), or the peer id when there is no mention.
    static func message(in text: String, form: ChatPeerMessage.Form) -> ChatPeerMessage? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(opening) else { return nil }
        let end = text.firstIndex(where: \.isNewline) ?? text.endIndex
        guard let name = peerName(text[..<end].dropFirst(opening.count)) else { return nil }
        return message(from: name, text: String(text[end...]), form: form)
    }

    static func message(
        from name: String, text: String, form: ChatPeerMessage.Form
    ) -> ChatPeerMessage {
        ChatPeerMessage(
            direction: .received, peerName: AgentHistoryText.singleLine(name, limit: 120),
            text: ChatReaderText.message(text.trimmingCharacters(in: .whitespacesAndNewlines)),
            state: .delivered, form: form)
    }

    private static func peerName(_ head: Substring) -> String? {
        if head.hasPrefix("@") {
            let handle = head.dropFirst().prefix { $0.isLetter || $0.isNumber || $0 == "-" }
            let rest = head.dropFirst(1 + handle.count)
            guard !handle.isEmpty, rest.hasPrefix(" (peer id ") || rest.hasPrefix(".") else {
                return nil
            }
            return "@" + handle
        }
        if head.hasPrefix("peer id ") {
            let id = head.dropFirst("peer id ".count).prefix { $0 != "." }
            return UUID(uuidString: String(id)) == nil ? nil : String(id)
        }
        return head.hasPrefix("a connected peer.") ? "a connected peer" : nil
    }
}
