import Foundation

/// Antigravity transcript lines (checked on 2026-12-23 with `agy` 1.6.3).
///
/// Shapes beyond those of `AntigravityHistoryParser`:
/// - `update_steps` has the arguments `{"steps":[{"title","status"}]}`. Statuses
///   seen: `pending`, `in_progress`, `done`.
/// - A tool of a tool server is the call `call_mcp_tool` with the arguments
///   `{"ServerName","ToolName","Arguments"}`.
/// - A result starts with `Created At: …` and `Completed At: …` lines.
/// - `input_tokens` does not include `cache_read_tokens` (the second is often
///   the larger one).
/// - `PLANNER_RESPONSE` has the slug of the model in `model`. The effort is a part
///   of the slug (`gemini-4-neon-medium`), so it has no value of its own.
///
/// The calls have no id. A result belongs to the oldest open call of the last
/// model step, so the reader makes an id from the step.
struct AntigravityChatReader: ChatLineReader {
    private struct OpenCall {
        let step: ChatStep
        /// The call gave no step event: a task list, or a request for messages.
        /// Its result shows only when there is something to say.
        let isQuiet: Bool
        let receivesMessages: Bool
    }

    private var openCalls: [OpenCall] = []
    private var lastUsage: ChatUsage?
    private var lastSettings: ChatAgentSettings?

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        let timestamp = AgentHistoryJSON.string(entry["created_at"])
            .flatMap(AntigravityHistoryParser.date)
        switch AgentHistoryJSON.string(entry["type"]) {
        case "USER_INPUT":
            openCalls.removeAll()
            guard let text = AntigravityHistoryParser.userText(entry["content"]) else { return }
            events.append(
                .userMessage(text: ChatReaderText.message(text), attachments: []), at: timestamp)
        case "PLANNER_RESPONSE":
            openCalls.removeAll()
            if let text = AgentHistoryJSON.nonEmptyString(entry["thinking"]) {
                events.append(.thinking(text: ChatReaderText.message(text)), at: timestamp)
            }
            if let text = AgentHistoryJSON.nonEmptyString(entry["content"]) {
                events.append(.agentReply(text: ChatReaderText.message(text)), at: timestamp)
            }
            for case let call as [String: Any] in AgentHistoryJSON.array(entry["tool_calls"]) ?? []
            {
                readCall(call, at: timestamp, into: &events)
            }
            readUsage(entry, at: timestamp, into: &events)
            if let settings = ChatAgentSettings(program: .antigravity, model: entry["model"]),
                settings != lastSettings
            {
                lastSettings = settings
                events.append(.settings(settings), at: timestamp)
            }
        case "GENERIC":
            readResult(entry, at: timestamp, into: &events)
        default:
            return
        }
    }

    private mutating func readCall(
        _ call: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        var name = AgentHistoryJSON.nonEmptyString(call["name"]) ?? "tool"
        var input = call["args"]
        let arguments =
            AgentHistoryJSON.dictionary(input)
            ?? AgentHistoryJSON.string(input).flatMap(AgentHistoryJSON.object(jsonText:))
        var receivesMessages = false
        if name == "call_mcp_tool",
            let tool = AgentHistoryJSON.nonEmptyString(arguments?["ToolName"])
        {
            name = tool
            input = arguments?["Arguments"]
            receivesMessages = tool == "receive_messages"
        }
        var tasks: [ChatTask]?
        if name == "update_steps", let steps = AgentHistoryJSON.array(arguments?["steps"]) {
            tasks = steps.prefix(ChatReaderText.taskCount).compactMap { value in
                guard let step = AgentHistoryJSON.dictionary(value),
                    let title = AgentHistoryJSON.nonEmptyString(step["title"])
                else { return nil }
                return ChatReaderText.task(
                    title: title, status: AgentHistoryJSON.string(step["status"]))
            }
        }
        let step = ChatReaderText.step(
            callID: "\(events.line)-\(openCalls.count)", toolName: name,
            summary: AntigravityHistoryParser.toolInputPreview(input), input: input)
        openCalls.append(
            OpenCall(
                step: step, isQuiet: tasks != nil || receivesMessages,
                receivesMessages: receivesMessages))
        if let tasks {
            events.append(.taskList(tasks), at: timestamp)
        } else if !receivesMessages {
            events.append(.step(step), at: timestamp)
        }
    }

    private mutating func readResult(
        _ entry: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        let call = openCalls.isEmpty ? nil : openCalls.removeFirst()
        var output = withoutTimes(AgentHistoryJSON.string(entry["content"]) ?? "")
        if call?.receivesMessages == true,
            let message = ChatPeerFrame.message(in: output, form: .receiveToolResult)
        {
            events.append(.peerMessage(message), at: timestamp)
            return
        }
        let error = AgentHistoryJSON.nonEmptyString(entry["error"])
        let isError = AgentHistoryJSON.string(entry["status"]) == "ERROR" || error != nil
        if call?.isQuiet == true, !isError { return }
        if let error { output = output.isEmpty ? error : output + "\n\n" + error }
        let step = ChatReaderText.step(
            call?.step ?? ChatStep(callID: nil, toolName: "tool", summary: ""), output: output,
            isError: isError)
        events.append(.step(step), at: timestamp)
    }

    private func withoutTimes(_ content: String) -> String {
        var rest = Substring(content)
        while rest.hasPrefix("Created At: ") || rest.hasPrefix("Completed At: ") {
            guard let end = rest.firstIndex(where: \.isNewline) else { return "" }
            rest = rest[rest.index(after: end)...]
        }
        return String(rest)
    }

    private mutating func readUsage(
        _ entry: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        let input = AgentHistoryJSON.int(entry["input_tokens"])
        let cacheRead = AgentHistoryJSON.int(entry["cache_read_tokens"])
        let output = AgentHistoryJSON.int(entry["output_tokens"])
        let tokens = [input, cacheRead, output].compactMap(\.self).reduce(0, +)
        let usage = ChatUsage(tokens: tokens, input: input, cacheRead: cacheRead, output: output)
        guard tokens > 0, usage != lastUsage else { return }
        lastUsage = usage
        events.append(.usage(usage), at: timestamp)
    }
}
