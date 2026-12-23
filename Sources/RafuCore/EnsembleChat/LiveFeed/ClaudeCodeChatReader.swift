import Foundation

/// Claude Code session lines (checked on 2026-12-23 with 2.1.356 and 2.1.357).
///
/// Shapes beyond those of `ClaudeCodeHistoryParser`:
/// - A line that the program took from its queue during a turn is not a `user`
///   line. It is `{"type":"attachment","attachment":{"type":"queued_command",
///   "commandMode":"prompt","prompt":…,"origin":{"kind":…}}}`.
/// - `origin` is `{"kind":"human"}`, `{"kind":"channel","server":"rafu"}`, or a
///   kind that the user did not type (`task-notification`, `peer`).
/// - A compaction is a `system` line with `subtype` `compact_boundary`, then a
///   `user` line with `isCompactSummary`.
///
/// A `derived-from` line is skipped on purpose. It was seen only after a
/// compaction, so it does not prove a `/clear`.
struct ClaudeCodeChatReader: ChatLineReader {
    private var calls = ChatOpenCalls()
    private var lastUsage: ChatUsage?
    /// A boundary line that waits for its summary line, so that one compaction
    /// gives one event.
    private var openBoundary: (line: UInt64, timestamp: Date?)?

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        guard !AgentHistoryJSON.bool(entry["isSidechain"]) else { return }
        let timestamp = AgentHistoryJSON.date(entry["timestamp"])
        switch AgentHistoryJSON.string(entry["type"]) {
        case "system":
            guard AgentHistoryJSON.string(entry["subtype"]) == "compact_boundary" else { return }
            closeBoundary(into: &events)
            openBoundary = (events.line, timestamp)
        case "user":
            let message = AgentHistoryJSON.dictionary(entry["message"])
            if AgentHistoryJSON.bool(entry["isCompactSummary"]) {
                openBoundary = nil
                let summary = AgentHistoryJSON.nonEmptyString(message?["content"])
                events.append(
                    .compaction(summary: summary.map(ChatReaderText.message)), at: timestamp)
                return
            }
            closeBoundary(into: &events)
            readUser(entry, content: message?["content"], at: timestamp, into: &events)
        case "attachment":
            guard let attachment = AgentHistoryJSON.dictionary(entry["attachment"]),
                AgentHistoryJSON.string(attachment["type"]) == "queued_command",
                AgentHistoryJSON.string(attachment["commandMode"]) == "prompt",
                // Never guess that the user typed it.
                origin(of: attachment) != nil
            else { return }
            closeBoundary(into: &events)
            readUser(attachment, content: attachment["prompt"], at: timestamp, into: &events)
        case "assistant":
            closeBoundary(into: &events)
            readAssistant(entry, at: timestamp, into: &events)
        default:
            return
        }
    }

    private mutating func closeBoundary(into events: inout ChatLineEvents) {
        guard let boundary = openBoundary else { return }
        openBoundary = nil
        events.appendHeld(
            .compaction(summary: nil), at: boundary.timestamp, line: boundary.line)
    }

    private func origin(of entry: [String: Any]) -> [String: Any]? {
        AgentHistoryJSON.dictionary(entry["origin"])
    }

    /// `entry` holds `isMeta` and `origin`: the line, or its queued command.
    private mutating func readUser(
        _ entry: [String: Any], content: Any?, at timestamp: Date?,
        into events: inout ChatLineEvents
    ) {
        let origin = origin(of: entry)
        let kind = AgentHistoryJSON.string(origin?["kind"])
        if AgentHistoryJSON.bool(entry["isMeta"]) {
            guard kind == "channel", AgentHistoryJSON.string(origin?["server"]) == "rafu",
                let text = AgentHistoryJSON.string(content)
            else { return }
            events.append(.peerMessage(channelMessage(text)), at: timestamp)
            return
        }

        var texts: [String] = []
        var hasImage = false
        if let text = AgentHistoryJSON.string(content) {
            texts.append(contentsOf: typedText(text))
        }
        for case let block as [String: Any] in AgentHistoryJSON.array(content) ?? [] {
            switch AgentHistoryJSON.string(block["type"]) {
            case "text":
                guard let text = AgentHistoryJSON.string(block["text"]) else { continue }
                texts.append(contentsOf: typedText(text))
            case "image":
                hasImage = true
            case "tool_result":
                let step = calls.close(
                    callID: AgentHistoryJSON.string(block["tool_use_id"]),
                    output: ClaudeCodeHistoryParser.toolResultText(block["content"]),
                    isError: AgentHistoryJSON.bool(block["is_error"]))
                events.append(.step(step), at: timestamp)
            default:
                continue
            }
        }
        guard kind == nil || kind == "human" else { return }
        // The text stays as it was typed, because the chat finds a sent message
        // by its text.
        if texts.isEmpty, hasImage { texts = ["[Image]"] }
        guard !texts.isEmpty else { return }
        events.append(
            .userMessage(
                text: ChatReaderText.message(texts.joined(separator: "\n\n")), attachments: []),
            at: timestamp)
    }

    private func typedText(_ text: String) -> [String] {
        switch ClaudeCodeHistoryParser.classify(text) {
        case .prompt(let text), .command(let text): [text]
        case .toolResults, .meta: []
        }
    }

    /// `<channel source="rafu" message_id="…" source_id="…"
    /// source_mention="@…">`, the framed text, `</channel>`. An older Rafu wrote
    /// no first line, so the name then comes from the tag.
    private func channelMessage(_ content: String) -> ChatPeerMessage {
        var body = Substring(content)
        var tag: Substring = ""
        if body.hasPrefix("<channel "), let end = body.firstIndex(of: ">") {
            tag = body[..<end]
            body = body[body.index(after: end)...]
            if let close = body.range(of: "</channel>", options: .backwards),
                body[close.upperBound...].allSatisfy(\.isWhitespace)
            {
                body = body[..<close.lowerBound]
            }
        }
        if let message = ChatPeerFrame.message(in: String(body), form: .channelUserLine) {
            return message
        }
        func attribute(_ name: String) -> String? {
            guard let start = tag.range(of: " \(name)=\"") else { return nil }
            let value = tag[start.upperBound...].prefix { $0 != "\"" }
            return value.isEmpty ? nil : String(value)
        }
        return ChatPeerFrame.message(
            from: attribute("source_mention") ?? attribute("source_id") ?? "a connected peer",
            text: String(body), form: .channelUserLine)
    }

    private mutating func readAssistant(
        _ entry: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let message = AgentHistoryJSON.dictionary(entry["message"]) else { return }
        if let text = AgentHistoryJSON.nonEmptyString(message["content"]) {
            events.append(.agentReply(text: ChatReaderText.message(text)), at: timestamp)
        }
        for case let block as [String: Any] in AgentHistoryJSON.array(message["content"]) ?? [] {
            switch AgentHistoryJSON.string(block["type"]) {
            case "text":
                guard let text = AgentHistoryJSON.nonEmptyString(block["text"]) else { continue }
                events.append(.agentReply(text: ChatReaderText.message(text)), at: timestamp)
            case "thinking":
                let text = AgentHistoryJSON.nonEmptyString(block["thinking"])
                events.append(.thinking(text: text.map(ChatReaderText.message)), at: timestamp)
            case "tool_use", "server_tool_use":
                let input = block["input"]
                let step = ChatReaderText.step(
                    callID: AgentHistoryJSON.string(block["id"]),
                    toolName: AgentHistoryJSON.nonEmptyString(block["name"]) ?? "tool",
                    summary: AgentHistoryEntryText.toolInputPreview(input), input: input)
                calls.open(step)
                events.append(.step(step), at: timestamp)
            default:
                continue
            }
        }
        readUsage(message["usage"], at: timestamp, into: &events)
    }

    /// Each block of one reply repeats the same figures.
    private mutating func readUsage(
        _ value: Any?, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let usage = AgentHistoryJSON.dictionary(value) else { return }
        let tokens = [
            "input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens",
            "output_tokens",
        ].reduce(0) { $0 + (AgentHistoryJSON.int(usage[$1]) ?? 0) }
        let figure = ChatUsage(tokens: tokens)
        guard tokens > 0, figure != lastUsage else { return }
        lastUsage = figure
        events.append(.usage(figure), at: timestamp)
    }
}
