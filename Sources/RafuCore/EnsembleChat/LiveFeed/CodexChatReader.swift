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
/// Subagents (checked on 2026-12-26 with 0.180.0):
/// - `function_call` with `namespace` `collaboration`: `spawn_agent`, `wait_agent`,
///   `send_message`. Their `message` is encrypted, so it never shows.
/// - `event_msg` / `item_completed` with the item `SubAgentActivity`: `kind`
///   `started` (`id` is the call id) or `completed`, with `agent_thread_id` and
///   `agent_path` (`/root/first`).
/// - `response_item` / `agent_message` with `author` = the path, after the
///   `completed` record. Its text has `Message Type: FINAL_ANSWER`, then
///   `Payload:` and the result.
/// - The file of a subagent starts with a copy of the parent's history. Its own
///   part starts at `thread_settings_applied` with its own `thread_id`.
///
/// Text comes from `response_item` lines only. `event_msg` lines can repeat it.
struct CodexChatReader: ChatLineReader {
    /// The file is the file of a subagent, and its own part did not start yet.
    private var isInCopy: Bool
    private var calls = ChatOpenCalls()
    private var subagents = ChatSubagentCalls()
    /// The call of the newest subagent with a path.
    private var subagentPaths: [String: String] = [:]
    /// The calls whose output is not a step.
    private var quietCalls: Set<String> = []
    private var lastUsage: ChatUsage?
    private var lastSettings: ChatAgentSettings?
    private var speed: CodexSpeed?

    init(isSubagent: Bool = false) { isInCopy = isSubagent }

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        guard let payload = AgentHistoryJSON.dictionary(entry["payload"]) else { return }
        if isInCopy {
            guard Self.startsOwnPart(payload, threadID: events.sessionID) else { return }
            isInCopy = false
        }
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
            if AgentHistoryJSON.string(payload["type"]) == "item_completed" {
                return readActivity(payload["item"], at: timestamp, into: &events)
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
        case "function_call"
        where AgentHistoryJSON.string(payload["namespace"]) == "collaboration":
            readCollaboration(payload, at: timestamp, into: &events)
        case "agent_message":
            readReport(payload, at: timestamp, into: &events)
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
            let callID = AgentHistoryJSON.string(payload["call_id"])
            if let callID, quietCalls.remove(callID) != nil { return }
            let output = CodexHistoryParser.outputText(payload["output"])
            let step = calls.close(
                callID: callID, output: output.text,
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

    // MARK: Subagents

    private static func startsOwnPart(_ payload: [String: Any], threadID: String) -> Bool {
        switch AgentHistoryJSON.string(payload["type"]) {
        case "thread_settings_applied":
            return AgentHistoryJSON.string(payload["thread_id"]) == threadID
        case "task_started":
            // The copied turn of the parent has no parent turn.
            let turn = AgentHistoryJSON.dictionary(payload["turn_attribution"])
            return AgentHistoryJSON.nonEmptyString(turn?["parent_turn_id"]) != nil
        default: return false
        }
    }

    private mutating func readCollaboration(
        _ payload: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        let name = AgentHistoryJSON.nonEmptyString(payload["name"]) ?? "tool"
        let callID = AgentHistoryJSON.string(payload["call_id"])
        var input = AgentHistoryJSON.string(payload["arguments"])
            .flatMap(AgentHistoryJSON.object(jsonText:))
        input?["message"] = nil
        switch name {
        case "wait_agent":
            if let callID { keepQuiet(callID) }
        case "spawn_agent":
            // The `started` record makes the row. Without it, the output shows
            // this call as a step.
            calls.open(
                ChatReaderText.step(
                    callID: callID, toolName: name,
                    summary: AgentHistoryEntryText.toolInputPreview(input), input: input))
        default:
            append(callID: callID, name: name, input: input, at: timestamp, into: &events)
        }
    }

    private mutating func keepQuiet(_ callID: String) {
        if quietCalls.count >= ChatOpenCalls.limit { quietCalls.removeAll() }
        quietCalls.insert(callID)
    }

    /// Any other `kind` is ignored: only these two were seen for a subagent.
    private mutating func readActivity(
        _ item: Any?, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let item = AgentHistoryJSON.dictionary(item),
            AgentHistoryJSON.string(item["type"]) == "SubAgentActivity",
            let threadID = AgentHistoryJSON.nonEmptyString(item["agent_thread_id"])
        else { return }
        switch AgentHistoryJSON.string(item["kind"]) {
        case "started":
            guard let callID = AgentHistoryJSON.nonEmptyString(item["id"]),
                let path = AgentHistoryJSON.nonEmptyString(item["agent_path"]),
                let name = ChatReaderText.label(path.split(separator: "/").last.map(String.init))
            else { return }
            keepQuiet(callID)
            let subagent = ChatSubagent(
                callID: callID, agentID: threadID, name: name,
                model: ChatReaderText.label(item["model"]), state: .working, isBackground: true)
            subagents.open(subagent, at: timestamp)
            if subagentPaths.count >= ChatSubagentCalls.limit { subagentPaths.removeAll() }
            subagentPaths[path] = callID
            events.append(.subagent(subagent), at: timestamp)
        case "completed":
            let report = subagents.update(subagents.callID(agentID: threadID)) { it, call in
                it.state = .done
                it.durationMs = call.durationMs(to: timestamp)
            }
            if let report { events.append(.subagent(report), at: timestamp) }
        default:
            return
        }
    }

    private mutating func readReport(
        _ payload: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let path = AgentHistoryJSON.string(payload["author"]),
            let callID = subagentPaths[path],
            let text = CodexHistoryParser.messageText(payload),
            text.hasPrefix("Message Type: FINAL_ANSWER\n"),
            let start = text.range(of: "\nPayload:\n")
        else { return }
        let report = subagents.update(callID) { it, _ in
            it.result = ChatReaderText.result(String(text[start.upperBound...]))
        }
        if let report { events.append(.subagent(report), at: timestamp) }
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
