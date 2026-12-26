import Foundation

/// Codex rollout lines (checked on 2026-12-23 with 0.178.0 and 0.180.0).
///
/// Shapes beyond those of `CodexHistoryParser`:
/// - `{"type":"event_msg","payload":{"type":"token_count","info":{
///   "last_token_usage":{"total_tokens","input_tokens","cached_input_tokens",
///   "output_tokens"},"model_context_window"},
///   "rate_limits":{"primary":{"used_percent"},"secondary"}}}`.
/// - `{"type":"compacted","payload":{"message":…}}`. The message was empty in
///   each capture, so a summary is not promised.
/// - `{"type":"turn_context","payload":{"model","effort"}}` at each turn.
/// - `thread_settings_applied` (`CodexSessionSettings`) with the speed.
///
/// Text comes from `response_item` lines only. `event_msg` lines can repeat it.
struct CodexChatReader: ChatLineReader {
    private var calls = ChatOpenCalls()
    private var lastUsage: ChatUsage?
    private var lastSettings: ChatAgentSettings?
    private var speed: CodexSpeed?

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        guard let payload = AgentHistoryJSON.dictionary(entry["payload"]) else { return }
        let timestamp = AgentHistoryJSON.date(entry["timestamp"])
        switch AgentHistoryJSON.string(entry["type"]) {
        case "response_item":
            readItem(payload, at: timestamp, into: &events)
        case "compacted":
            let summary = AgentHistoryJSON.nonEmptyString(payload["message"])
            events.append(.compaction(summary: summary.map(ChatReaderText.message)), at: timestamp)
        case "turn_context":
            guard
                let settings = ChatAgentSettings(
                    program: .codex, model: payload["model"], effort: payload["effort"],
                    speed: speed)
            else { return }
            show(settings, at: timestamp, into: &events)
        case "event_msg":
            if let applied = CodexSessionSettings(payload: payload) {
                speed = applied.speed
                // Before the first turn, the effort is not known.
                guard var settings = lastSettings else { return }
                settings.speed = speed
                return show(settings, at: timestamp, into: &events)
            }
            guard AgentHistoryJSON.string(payload["type"]) == "token_count",
                let usage = usage(payload), usage != lastUsage
            else { return }
            lastUsage = usage
            events.append(.usage(usage), at: timestamp)
        default:
            return
        }
    }

    private mutating func show(
        _ settings: ChatAgentSettings, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard settings != lastSettings else { return }
        lastSettings = settings
        events.append(.settings(settings), at: timestamp)
    }

    private mutating func readItem(
        _ payload: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        switch AgentHistoryJSON.string(payload["type"]) {
        case "message":
            switch AgentHistoryJSON.string(payload["role"]) {
            case "user":
                guard let text = userText(payload) else { return }
                if let message = ChatPeerFrame.message(in: text, form: .prefixedUserLine) {
                    events.append(.peerMessage(message), at: timestamp)
                } else {
                    events.append(
                        .userMessage(text: ChatReaderText.message(text), attachments: []),
                        at: timestamp)
                }
            case "assistant":
                guard let text = CodexHistoryParser.messageText(payload) else { return }
                events.append(.agentReply(text: ChatReaderText.message(text)), at: timestamp)
            default:
                return
            }
        case "function_call", "custom_tool_call":
            append(
                callID: payload["call_id"],
                name: AgentHistoryJSON.nonEmptyString(payload["name"]) ?? "tool",
                input: payload["arguments"] ?? payload["input"], at: timestamp, into: &events)
        case "local_shell_call":
            append(
                callID: payload["call_id"], name: "shell", input: payload["action"],
                at: timestamp, into: &events)
        case "web_search_call":
            append(
                callID: nil, name: "web_search", input: payload["action"], at: timestamp,
                into: &events)
        case "function_call_output", "custom_tool_call_output":
            let output = CodexHistoryParser.outputText(payload["output"])
            let step = calls.close(
                callID: AgentHistoryJSON.string(payload["call_id"]), output: output.text,
                isError: output.isError)
            events.append(.step(step), at: timestamp)
        case "reasoning":
            var parts: [String] = []
            for case let item as [String: Any] in AgentHistoryJSON.array(payload["summary"]) ?? [] {
                if let text = AgentHistoryJSON.nonEmptyString(item["text"]) { parts.append(text) }
            }
            guard !parts.isEmpty else { return }
            events.append(
                .thinking(text: ChatReaderText.message(parts.joined(separator: "\n\n"))),
                at: timestamp)
        default:
            return
        }
    }

    private mutating func append(
        callID: Any?, name: String, input: Any?, at timestamp: Date?,
        into events: inout ChatLineEvents
    ) {
        let step = ChatReaderText.step(
            callID: AgentHistoryJSON.string(callID), toolName: name,
            summary: AgentHistoryEntryText.toolInputPreview(input), input: input)
        calls.open(step)
        events.append(.step(step), at: timestamp)
    }

    /// The typed text, without a mark for an image next to it: the chat finds a
    /// sent message by its text. Nil for context that Codex added.
    private func userText(_ payload: [String: Any]) -> String? {
        var textOnly = payload
        if let content = AgentHistoryJSON.array(payload["content"]) {
            textOnly["content"] = content.filter {
                AgentHistoryJSON.string(AgentHistoryJSON.dictionary($0)?["type"]) != "input_image"
            }
        }
        guard CodexHistoryParser.messageText(textOnly) != nil else {
            return CodexHistoryParser.userText(payload)
        }
        return CodexHistoryParser.userText(textOnly)
    }

    private func usage(_ payload: [String: Any]) -> ChatUsage? {
        guard let info = AgentHistoryJSON.dictionary(payload["info"]),
            let last = AgentHistoryJSON.dictionary(info["last_token_usage"]),
            let tokens = AgentHistoryJSON.int(last["total_tokens"])
        else { return nil }
        // An account can have two limits. The fuller one stops the user first.
        let limits = AgentHistoryJSON.dictionary(payload["rate_limits"])
        let percents = ["primary", "secondary"].compactMap {
            (AgentHistoryJSON.dictionary(limits?[$0])?["used_percent"] as? NSNumber)?.doubleValue
        }
        // It is a part of `input_tokens`. The place of `cache_write_input_tokens` is
        // not known (it was always 0), so that one is not read.
        let cached = AgentHistoryJSON.int(last["cached_input_tokens"])
        return ChatUsage(
            tokens: tokens, contextWindow: AgentHistoryJSON.int(info["model_context_window"]),
            limitPercent: percents.max(),
            input: ChatUsage.newInput(AgentHistoryJSON.int(last["input_tokens"]), cached: cached),
            cacheRead: cached, output: AgentHistoryJSON.int(last["output_tokens"]))
    }
}
