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
/// Subagents (checked on 2026-12-26 with `agy` 1.6.x):
/// - One `invoke_subagent` call for each, with `Role`, `TypeName` and `Prompt`.
/// - Its result says only that it started, with its `conversationId`.
/// - The end is a `SYSTEM_MESSAGE` with `[Message] timestamp=… sender=<that id>
///   priority=… content=<the report>`. A `sender` such as `<id>/task-7` is a
///   background command.
///
/// Background commands (checked on 2026-12-29):
/// - The result of `run_command` has the `status` `RUNNING` and the lines `Tool is
///   running as a background task with task id: <conversation>/task-7`, `Task
///   Description: …` and `Task logs … at: <path>`.
/// - The end is a `SYSTEM_MESSAGE` with that task as its `sender`: `Task id "…"
///   finished with result: …` or `Task id "…" was canceled with result: …`. No
///   exit code was seen. `Background command is still running …` is no end.
/// - `manage_task` that stops one gives `Task "…" cancelled.`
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
        var isSubagent = false
    }

    private var openCalls: [OpenCall] = []
    private var subagents = ChatSubagentCalls()
    /// The id of a task here is `<conversation>/task-7`.
    private var tasks = ChatBackgroundTaskCalls()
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
        case "SYSTEM_MESSAGE":
            readMessage(entry["content"], at: timestamp, into: &events)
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
        if name == "invoke_subagent", let callID = step.callID,
            let role = ChatReaderText.label(arguments?["Role"])
        {
            let subagent = ChatSubagent(
                callID: callID, name: role, type: ChatReaderText.label(arguments?["TypeName"]),
                state: .working, isBackground: true)
            subagents.open(subagent, at: timestamp)
            openCalls.append(
                OpenCall(step: step, isQuiet: true, receivesMessages: false, isSubagent: true))
            events.append(.subagent(subagent), at: timestamp)
            return
        }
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
        if let call, call.isSubagent {
            let report = subagents.update(call.step.callID) { it, _ in
                it.agentID = Self.conversationID(in: output)
                // Not seen for this tool: the general mark of a failed call.
                if isError {
                    it.state = .failed
                    it.result = ChatReaderText.result(error ?? output)
                }
            }
            if let report { events.append(.subagent(report), at: timestamp) }
            return
        }
        if let call, !isError, let task = Self.task(entry, call.step, output) {
            tasks.open(task, at: timestamp)
            events.append(.backgroundTask(task), at: timestamp)
            return
        }
        if let taskID = output.firstMatch(of: /^Task "?([^\s"]+)"? cancell?ed\./)?.1,
            let report = tasks.end(String(taskID), .stopped, at: timestamp)
        {
            events.append(.backgroundTask(report), at: timestamp)
        }
        if call?.isQuiet == true, !isError { return }
        if let error { output = output.isEmpty ? error : output + "\n\n" + error }
        let step = ChatReaderText.step(
            call?.step ?? ChatStep(callID: nil, toolName: "tool", summary: ""), output: output,
            isError: isError)
        events.append(.step(step), at: timestamp)
    }

    private static func task(_ entry: [String: Any], _ step: ChatStep, _ output: String)
        -> ChatBackgroundTask?
    {
        guard step.toolName == "run_command", let callID = step.callID,
            AgentHistoryJSON.string(entry["status"]) == "RUNNING",
            let id = output.firstMatch(
                of:
                    /^Tool is running as a background task with task id: ([0-9A-Fa-f-]{36})\/(task-[0-9]{1,9})(?:\n|$)/
            )
        else { return nil }
        let input = step.detail.flatMap(AgentHistoryJSON.object(jsonText:))
        let command = ChatBackgroundTaskCalls.command(plain(input?["CommandLine"]))
        let path = output.split(separator: "\n").lazy
            .prefix(8).first { $0.hasPrefix("Task logs ") }?
            .firstMatch(of: /\ at: (?:file:\/\/)?(\/.*)$/)?.1
        return ChatBackgroundTask(
            callID: callID, taskID: "\(id.1)/\(id.2)", kind: .command,
            name: ChatReaderText.label(plain(input?["toolSummary"])) ?? ChatReaderText.label(
                command)
                ?? "Command",
            command: command,
            output: ChatTaskOutputFile.antigravity(
                recorded: path.map(String.init), conversation: String(id.1), task: String(id.2)))
    }

    /// An argument can be JSON text inside the text: `"\"ls\""`.
    private static func plain(_ value: Any?) -> String? {
        guard let text = AgentHistoryJSON.string(value) else { return nil }
        guard text.count > 1, text.hasPrefix("\""), text.hasSuffix("\""),
            let inner = try? JSONSerialization.jsonObject(
                with: Data(text.utf8), options: .fragmentsAllowed) as? String
        else { return text }
        return inner
    }

    private static func conversationID(in text: String) -> String? {
        guard let match = text.firstMatch(of: /"conversationId"\s*:\s*"([0-9A-Fa-f-]{36})"/),
            UUID(uuidString: String(match.1)) != nil
        else { return nil }
        return String(match.1)
    }

    private mutating func readMessage(
        _ content: Any?, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let content = AgentHistoryJSON.string(content),
            let start = content.range(of: "<SYSTEM_MESSAGE>\n[Message] "),
            let end = content.range(
                of: "\n</SYSTEM_MESSAGE>", options: .backwards,
                range: start.upperBound..<content.endIndex),
            let body = content.range(
                of: " content=", range: start.upperBound..<end.lowerBound)
        else { return }
        let fields = content[start.upperBound..<body.lowerBound].split(separator: " ")
        func field(_ name: String) -> String? {
            fields.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
        }
        // The line is written when the parent reads the message, so it is late.
        let sent = AgentHistoryJSON.date(field("timestamp")) ?? timestamp
        if let sender = field("sender"), tasks.contains(sender) {
            let said = content[body.upperBound..<end.lowerBound]
            let state: ChatBackgroundTask.State
            if said.prefixMatch(of: /Task id "[^"\n]*" finished with result:/) != nil {
                state = .done
            } else if said.prefixMatch(of: /Task id "[^"\n]*" was canceled with result:/) != nil {
                state = .stopped
            } else {
                return
            }
            if let report = tasks.end(sender, state, at: sent) {
                events.append(.backgroundTask(report), at: timestamp)
            }
            return
        }
        let report = subagents.update(subagents.callID(agentID: field("sender"))) { it, call in
            it.state = .done
            it.durationMs = call.durationMs(to: sent)
            it.result = ChatReaderText.result(String(content[body.upperBound..<end.lowerBound]))
        }
        if let report { events.append(.subagent(report), at: timestamp) }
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
