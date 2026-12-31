import Foundation

/// Claude Code (2.1.357) puts a long paste in
/// `\n\n<pasted_content id="f244">\n…\n</pasted_content id="f244">\n`. The id is
/// also in the end tag, so other markup does not match.
enum ChatPasteWrapper {
    /// The text without the tags. Nil when it has no complete wrapper.
    static func removed(from text: String) -> String? {
        let head = "<pasted_content id=\""
        guard text.contains(head) else { return nil }
        var result = ""
        var rest = Substring(text)
        var isFound = false
        while let start = rest.range(of: head) {
            let id = rest[start.upperBound...].prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let tail = rest[id.endIndex...]
            guard !id.isEmpty, tail.hasPrefix("\">\n"),
                let end = tail.range(of: "\n</pasted_content id=\"\(id)\">")
            else {
                result += rest[..<start.upperBound]
                rest = rest[start.upperBound...]
                continue
            }
            isFound = true
            result += rest[..<start.lowerBound]
            // An empty paste has one line break between its tags.
            let body = tail.index(tail.startIndex, offsetBy: 3)
            if body < end.lowerBound { result += tail[body..<end.lowerBound] }
            rest = tail[end.upperBound...]
        }
        guard isFound else { return nil }
        return (result + rest).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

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
/// - An `assistant` line has the model in `message.model` and the effort in
///   `effort`, next to `message`.
///
/// Subagents (checked on 2026-12-26 with 2.1.358):
/// - The call is the tool `Agent`. Its result has `toolUseResult` beside
///   `message`: `status` `async_launched` with `agentId`, or `completed` with the
///   report and the figures when the agent waited for it.
/// - The end is a `ClaudeTaskNotification`, in a `user` line or in a queued
///   command. One subagent can have several.
/// - The report often comes before it, in a line with the origin
///   `{"kind":"peer","senderTaskId":…,"handback":true,"handbackReportText":…}`.
///   A later message of the subagent has only `body`.
/// - The lines of the subagent are in a file of its own, with `isSidechain`.
///
/// Background commands and monitors (checked on 2026-12-29 with 2.1.328 to
/// 2.1.358):
/// - A `Bash` call that runs in the background has `backgroundTaskId` (9 letters
///   and digits) in `toolUseResult`, and since 2.1.35x `backgroundOutputPath`. A
///   call that goes to the background later has them too.
/// - A `Monitor` call has `{"taskId","timeoutMs","persistent"}` there.
/// - The end is a `ClaudeTaskNotification`. The end of a monitor at its time
///   limit is mostly not recorded.
/// - `TaskStop` has `{"task_id","task_type","command","message"}` as its result.
///   For a command, no notification follows.
/// - After a compaction, an attachment `task_status` names each command that
///   still runs.
///
/// The `additionalContext` of a `Stop` hook (checked on 2026-12-31) is an
/// attachment `hook_additional_context` with `hookEvent` and `content`, a list of
/// texts. The attachment `hook_success` before it has the output again.
///
/// Files for the user: see `ClaudeSharedFiles`.
///
/// A `derived-from` line is skipped on purpose. It was seen only after a
/// compaction, so it does not prove a `/clear`.
struct ClaudeCodeChatReader: ChatLineReader {
    /// The file is the file of a subagent.
    private let isSubagent: Bool
    private var calls = ChatOpenCalls()
    private var subagents = ChatSubagentCalls()
    private var tasks = ChatBackgroundTaskCalls()
    /// The calls that can become a background task.
    private var commands: [String: Command] = [:]
    /// The calls that share files with the user.
    private var shares: [String: ChatSharedFiles] = [:]
    private var lastUsage: ChatUsage?
    private var lastSettings: ChatAgentSettings?
    private var title = ChatSessionTitle()
    private var folder = ChatReaderFolder()
    /// A boundary line that waits for its summary line, so that one compaction
    /// gives one event.
    private var openBoundary: (line: UInt64, timestamp: Date?)?

    private struct Command {
        let kind: ChatBackgroundTask.Kind
        let name: String?
        let command: String?
    }

    init(isSubagent: Bool = false) { self.isSubagent = isSubagent }

    mutating func read(_ entry: [String: Any], into events: inout ChatLineEvents) {
        guard isSubagent || !AgentHistoryJSON.bool(entry["isSidechain"]) else { return }
        folder.read(entry["cwd"])
        events.folder = folder.path
        let timestamp = AgentHistoryJSON.date(entry["timestamp"])
        switch AgentHistoryJSON.string(entry["type"]) {
        case "custom-title", "ai-title":
            guard !isSubagent, let newer = ChatSessionTitle(claudeLine: entry) else { return }
            let old = title
            title.update(with: newer)
            // The program repeats the line.
            if title != old { events.append(.title(title), at: timestamp) }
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
            guard let attachment = AgentHistoryJSON.dictionary(entry["attachment"]) else { return }
            if AgentHistoryJSON.string(attachment["type"]) == "task_status" {
                return readStatus(attachment, at: timestamp, into: &events)
            }
            if AgentHistoryJSON.string(attachment["type"]) == "hook_additional_context" {
                return readHookContext(attachment, at: timestamp, into: &events)
            }
            guard AgentHistoryJSON.string(attachment["type"]) == "queued_command" else { return }
            let mode = AgentHistoryJSON.string(attachment["commandMode"])
            if mode == "task-notification" {
                closeBoundary(into: &events)
                readNotification(attachment["prompt"], at: timestamp, into: &events)
                return
            }
            guard mode == "prompt",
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

    /// The answer of a `Stop` hook. Only the note of Rafu counts: other hooks of
    /// the user write here too.
    private mutating func readHookContext(
        _ attachment: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard AgentHistoryJSON.string(attachment["hookEvent"]) == "Stop" else { return }
        let texts =
            AgentHistoryJSON.array(attachment["content"])?.compactMap(AgentHistoryJSON.string)
            ?? [AgentHistoryJSON.string(attachment["content"])].compactMap { $0 }
        guard let blocks = texts.lazy.compactMap(ChatViewCheckNote.blocks).first else { return }
        closeBoundary(into: &events)
        events.append(.viewCheck(blocks: blocks), at: timestamp)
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
        if kind == "task-notification" {
            readNotification(content, at: timestamp, into: &events)
            return
        }
        if kind == "peer", let origin {
            readReport(origin, at: timestamp, into: &events)
            return
        }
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
                let callID = AgentHistoryJSON.string(block["tool_use_id"])
                if subagents.contains(callID: callID) {
                    readLaunch(entry, block: block, at: timestamp, into: &events)
                    continue
                }
                let command = callID.flatMap { commands.removeValue(forKey: $0) }
                let result = AgentHistoryJSON.dictionary(entry["toolUseResult"])
                if let callID, let command, let result,
                    let task = Self.task(callID, command, result)
                {
                    _ = calls.close(callID: callID, output: "", isError: false)
                    tasks.open(task, at: timestamp)
                    events.append(.backgroundTask(task), at: timestamp)
                    continue
                }
                if let callID, let share = shares.removeValue(forKey: callID),
                    !AgentHistoryJSON.bool(block["is_error"]),
                    let shared = ClaudeSharedFiles.result(share, result)
                {
                    _ = calls.close(callID: callID, output: "", isError: false)
                    events.append(.sharedFiles(shared), at: timestamp)
                    continue
                }
                if let result { readStop(result, at: timestamp, into: &events) }
                let step = calls.close(
                    callID: callID,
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

    // MARK: Background commands and monitors

    /// The steps of a subagent show without them.
    private static func command(_ block: [String: Any]) -> Command? {
        let input = AgentHistoryJSON.dictionary(block["input"])
        let kind: ChatBackgroundTask.Kind
        switch AgentHistoryJSON.string(block["name"]) {
        case "Bash": kind = .command
        case "Monitor": kind = .monitor
        default: return nil
        }
        return Command(
            kind: kind, name: ChatReaderText.label(input?["description"]),
            command: ChatBackgroundTaskCalls.command(input?["command"]))
    }

    private static func task(_ callID: String, _ command: Command, _ result: [String: Any])
        -> ChatBackgroundTask?
    {
        let isMonitor = command.kind == .monitor
        guard
            let taskID = AgentHistoryJSON.string(
                result[isMonitor ? "taskId" : "backgroundTaskId"]),
            ChatTaskOutputFile.isPlainID(taskID)
        else { return nil }
        var limit: Int?
        if isMonitor {
            guard let timeout = AgentHistoryJSON.int(result["timeoutMs"]) else { return nil }
            if !AgentHistoryJSON.bool(result["persistent"]), timeout > 0 { limit = timeout }
        }
        return ChatBackgroundTask(
            callID: callID, taskID: taskID, kind: command.kind,
            name: command.name ?? ChatReaderText.label(command.command) ?? "Command",
            command: command.command, timeLimitMs: limit,
            output: isMonitor
                ? nil
                : ChatTaskOutputFile.claude(
                    recorded: AgentHistoryJSON.string(result["backgroundOutputPath"]),
                    taskID: taskID))
    }

    private mutating func readStop(
        _ result: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard AgentHistoryJSON.string(result["task_type"]) != nil,
            let taskID = AgentHistoryJSON.string(result["task_id"]),
            let report = tasks.end(taskID, .stopped, at: timestamp)
        else { return }
        events.append(.backgroundTask(report), at: timestamp)
    }

    /// A command that still runs after a compaction. It is news only when its
    /// start is in a part of the file that Rafu did not read.
    private mutating func readStatus(
        _ attachment: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard !isSubagent, AgentHistoryJSON.string(attachment["taskType"]) == "local_bash",
            AgentHistoryJSON.string(attachment["status"]) == "running",
            let taskID = AgentHistoryJSON.string(attachment["taskId"]),
            ChatTaskOutputFile.isPlainID(taskID), !tasks.contains(taskID)
        else { return }
        let shell = AgentHistoryJSON.dictionary(attachment["shell"])
        let command = ChatBackgroundTaskCalls.command(shell?["command"])
        let task = ChatBackgroundTask(
            callID: AgentHistoryJSON.nonEmptyString(shell?["toolUseId"]) ?? taskID, taskID: taskID,
            kind: .command,
            name: ChatReaderText.label(attachment["description"]) ?? ChatReaderText.label(command)
                ?? "Command",
            command: command, isStartKnown: false,
            output: ChatTaskOutputFile.claude(
                recorded: AgentHistoryJSON.string(attachment["outputFilePath"]), taskID: taskID))
        tasks.open(task, at: timestamp)
        events.append(.backgroundTask(task), at: timestamp)
    }

    // MARK: Subagents

    /// Nil when the call does not have the known form. It is then a plain step.
    private static func subagent(_ block: [String: Any]) -> ChatSubagent? {
        guard AgentHistoryJSON.string(block["name"]) == "Agent",
            let callID = AgentHistoryJSON.nonEmptyString(block["id"]),
            let input = AgentHistoryJSON.dictionary(block["input"]),
            let name = ChatReaderText.label(input["description"])
        else { return nil }
        let background = input["run_in_background"]
        return ChatSubagent(
            callID: callID, name: name, type: ChatReaderText.label(input["subagent_type"]),
            model: ChatReaderText.label(input["model"]), state: .working,
            // The program writes the text "true".
            isBackground: AgentHistoryJSON.bool(background)
                || AgentHistoryJSON.string(background) == "true")
    }

    private mutating func readLaunch(
        _ entry: [String: Any], block: [String: Any], at timestamp: Date?,
        into events: inout ChatLineEvents
    ) {
        let result = AgentHistoryJSON.dictionary(entry["toolUseResult"])
        let status = AgentHistoryJSON.string(result?["status"])
        // Not seen for this tool: the general mark of a failed call.
        let isError = AgentHistoryJSON.bool(block["is_error"])
        guard isError || status == "async_launched" || status == "completed" else { return }
        let report = subagents.update(AgentHistoryJSON.string(block["tool_use_id"])) { it, _ in
            it.agentID = AgentHistoryJSON.nonEmptyString(result?["agentId"])
            it.type = ChatReaderText.label(result?["agentType"]) ?? it.type
            it.model = ChatReaderText.label(result?["resolvedModel"]) ?? it.model
            if isError {
                it.state = .failed
                it.result = ChatReaderText.result(
                    ClaudeCodeHistoryParser.toolResultText(block["content"]))
            } else if status == "completed" {
                it.state = .done
                it.durationMs = AgentHistoryJSON.int(result?["totalDurationMs"])
                it.toolUseCount = AgentHistoryJSON.int(result?["totalToolUseCount"])
                it.tokens = AgentHistoryJSON.int(result?["totalTokens"])
                it.result = ChatReaderText.result(Self.reportText(result?["content"]))
            } else {
                it.isBackground = true
            }
        }
        if let report { events.append(.subagent(report), at: timestamp) }
    }

    /// The program can add a block of its own after the report.
    private static func reportText(_ content: Any?) -> String {
        (AgentHistoryJSON.array(content) ?? [])
            .compactMap { AgentHistoryJSON.string(AgentHistoryJSON.dictionary($0)?["text"]) }
            .filter { !$0.hasPrefix("[Harness note") }
            .joined(separator: "\n\n")
    }

    private mutating func readNotification(
        _ content: Any?, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let text = AgentHistoryJSON.string(content) else { return }
        if let event = ClaudeTaskNotification.event(text) {
            let report = tasks.update(event.taskID) { task in
                task.eventCount += 1
                let cut = ChatReaderText.cut(event.text, bytes: ChatBackgroundTaskCalls.eventBytes)
                task.events.append(cut.isTruncated ? cut.text + "…" : cut.text)
                let excess = task.events.count - ChatBackgroundTask.eventLimit
                if excess > 0 { task.events.removeFirst(excess) }
            }
            if let report { events.append(.backgroundTask(report), at: timestamp) }
            return
        }
        guard let end = ClaudeTaskNotification(text) else { return }
        if let report = tasks.end(end.taskID, end.state, exitCode: end.exitCode, at: timestamp) {
            events.append(.backgroundTask(report), at: timestamp)
            return
        }
        let callID = subagents.callID(agentID: end.taskID) ?? end.toolUseID
        let report = subagents.update(callID) {
            it, _ in
            it.agentID = end.taskID
            it.state = end.state
            it.durationMs = end.durationMs ?? it.durationMs
            it.toolUseCount = end.toolUseCount ?? it.toolUseCount
            it.tokens = end.tokens ?? it.tokens
            it.result = end.result.map(ChatReaderText.result)
        }
        if let report { events.append(.subagent(report), at: timestamp) }
    }

    private mutating func readReport(
        _ origin: [String: Any], at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        let text =
            AgentHistoryJSON.nonEmptyString(origin["handbackReportText"])
            ?? AgentHistoryJSON.nonEmptyString(origin["body"])
        guard let text else { return }
        let sender = AgentHistoryJSON.string(origin["senderTaskId"])
        let report = subagents.update(subagents.callID(agentID: sender)) { it, _ in
            it.result = ChatReaderText.result(text)
        }
        if let report { events.append(.subagent(report), at: timestamp) }
    }

    private func typedText(_ text: String) -> [String] {
        // A long paste is the text of the user, also when it starts with a tag.
        if let plain = ChatPasteWrapper.removed(from: text) {
            return plain.isEmpty ? [] : [plain]
        }
        return switch ClaudeCodeHistoryParser.classify(text) {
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
                if let subagent = Self.subagent(block) {
                    subagents.open(subagent, at: timestamp)
                    events.append(.subagent(subagent), at: timestamp)
                    continue
                }
                let input = block["input"]
                let step = ChatReaderText.step(
                    callID: AgentHistoryJSON.string(block["id"]),
                    toolName: AgentHistoryJSON.nonEmptyString(block["name"]) ?? "tool",
                    summary: AgentHistoryEntryText.toolInputPreview(input), input: input)
                calls.open(step)
                if !isSubagent, let callID = step.callID, let command = Self.command(block) {
                    if commands.count >= ChatOpenCalls.limit { commands.removeAll() }
                    commands[callID] = command
                }
                // In the file of a subagent it stays a step.
                if !isSubagent, let share = ClaudeSharedFiles.call(block), let callID = step.callID
                {
                    if shares.count >= ChatOpenCalls.limit { shares.removeAll() }
                    shares[callID] = share
                }
                events.append(.step(step), at: timestamp)
            default:
                continue
            }
        }
        readUsage(message["usage"], at: timestamp, into: &events)
        // `<synthetic>` marks a line that the program wrote itself.
        if let settings = ChatAgentSettings(
            program: .claudeCode, model: message["model"], effort: entry["effort"]),
            settings.model != "<synthetic>", settings != lastSettings
        {
            lastSettings = settings
            events.append(.settings(settings), at: timestamp)
        }
    }

    /// Each block of one reply repeats the same figures.
    private mutating func readUsage(
        _ value: Any?, at timestamp: Date?, into events: inout ChatLineEvents
    ) {
        guard let usage = AgentHistoryJSON.dictionary(value) else { return }
        // The three input figures are separate parts.
        let input = AgentHistoryJSON.int(usage["input_tokens"])
        let cacheWrite = AgentHistoryJSON.int(usage["cache_creation_input_tokens"])
        let cacheRead = AgentHistoryJSON.int(usage["cache_read_input_tokens"])
        let output = AgentHistoryJSON.int(usage["output_tokens"])
        let tokens = [input, cacheWrite, cacheRead, output].compactMap(\.self).reduce(0, +)
        let figure = ChatUsage(
            tokens: tokens, input: input, cacheRead: cacheRead, cacheWrite: cacheWrite,
            output: output)
        guard tokens > 0, figure != lastUsage else { return }
        lastUsage = figure
        events.append(.usage(figure), at: timestamp)
    }
}
