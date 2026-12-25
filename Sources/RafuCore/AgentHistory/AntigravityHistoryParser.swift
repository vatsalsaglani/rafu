import Foundation

/// Turns Antigravity index rows into summaries and reads one transcript.
///
/// Transcript: `brain/<id>/.system_generated/logs/transcript_full.jsonl`, one
/// JSON object for each step (checked with `agy` 1.5.20). Keys: `type`,
/// `source`, `status`, `step_index`, `created_at`, `content`, and on model
/// steps `thinking`, `tool_calls` (`[{name, args}]`), `model` and token
/// counts. Types seen:
/// - `USER_INPUT`: the prompt. `content` wraps the typed text in
///   `<USER_REQUEST>…</USER_REQUEST>`, followed by `<ADDITIONAL_METADATA>` and
///   `<USER_SETTINGS_CHANGE>` blocks that the user did not type.
/// - `PLANNER_RESPONSE`: thinking, a reply, tool calls.
/// - `GENERIC`: the result of a tool call (inferred from the order; no vendor
///   document says so). `status` `ERROR` and an `error` string mark a failure.
/// - `SYSTEM_MESSAGE`: skipped.
/// Every other `type` (subagent and compaction steps are not yet seen) is
/// skipped, never a failure.
enum AntigravityHistoryParser {
    /// A conversation id Rafu uses in a path and a resume line: the resume
    /// id rules, and not made of dots only (`..` would leave `brain/`).
    static func isUsableID(_ id: String) -> Bool {
        AgentHistoryResumeCommand.isSafeSessionID(id) && id.contains { $0 != "." }
    }

    /// The transcript file of one conversation.
    static func transcriptURL(brainDirectory: URL, conversationID: String) -> URL {
        brainDirectory
            .appendingPathComponent(conversationID, isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("transcript_full.jsonl", isDirectory: false)
    }

    // MARK: Summary

    /// The summary for one row. The caller checked that `fileURL` (from
    /// `transcriptURL`) is a regular file and not a symbolic link.
    static func summary(
        row: AntigravityHistoryRow, fileURL: URL, size: Int64, modificationDate: Date
    ) -> AgentHistorySessionSummary? {
        guard isUsableID(row.conversationID), row.stepCount > 0
        else { return nil }
        let title = [row.title, row.preview].lazy
            .map { AgentHistoryText.singleLine($0, limit: AgentHistoryEntryText.titleLimit) }
            .first { !$0.isEmpty }
        return AgentHistorySessionSummary(
            key: AgentHistorySessionKey(provider: .antigravity, sessionID: row.conversationID),
            title: title.map(AgentHistoryJSON.native) ?? "Untitled Session",
            projectPath: projectPath(workspaceURIs: row.workspaceURIs),
            startedAt: nil,
            updatedAt: date(row.lastModifiedTime),
            gitBranch: nil,
            // Steps, not messages: tool calls and results count too.
            messageCount: row.stepCount,
            isMessageCountEstimated: true,
            fileURL: fileURL,
            fileSize: size,
            modificationDate: modificationDate)
    }

    /// The first `file://` entry of the JSON array with an absolute path,
    /// percent-decoded and normalized. With two workspace folders the first
    /// one is used; that it is the folder `agy` started in is not verified.
    static func projectPath(workspaceURIs: String) -> String? {
        guard let data = workspaceURIs.data(using: .utf8),
            let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any]
        else { return nil }
        for case let entry as String in entries {
            guard let url = URL(string: entry), url.scheme?.lowercased() == "file",
                url.host.map({ $0.isEmpty || $0 == "localhost" }) ?? true
            else { continue }
            let path = url.path(percentEncoded: false)
            guard path.hasPrefix("/") else { continue }
            return AgentHistoryJSON.native(AgentHistoryPath.normalized(path))
        }
        return nil
    }

    /// `projectPath(workspaceURIs:)` when the array has exactly one `file:`
    /// entry. With two, nobody knows in which one `agy` started.
    static func onlyProjectPath(workspaceURIs: String) -> String? {
        guard let data = workspaceURIs.data(using: .utf8),
            let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
            entries.count(where: {
                ($0 as? String).flatMap(URL.init(string:))?.scheme?.lowercased() == "file"
            }) == 1
        else { return nil }
        return projectPath(workspaceURIs: workspaceURIs)
    }

    /// `2026-11-29 09:07:13.892428+00:00` (the index) and
    /// `2026-11-29T09:07:13Z` (the transcript): a space or `T`, 0 to 9
    /// fraction digits, then `Z` or `±hh:mm`. Anything else gives `nil`.
    static func date(_ text: String) -> Date? {
        let scalars = Array(text.trimmingCharacters(in: .whitespaces).utf8)
        var index = 0
        func number(_ width: Int) -> Int? {
            guard index + width <= scalars.count else { return nil }
            var value = 0
            for offset in 0..<width {
                let byte = scalars[index + offset]
                guard byte >= 0x30, byte <= 0x39 else { return nil }
                value = value * 10 + Int(byte - 0x30)
            }
            index += width
            return value
        }
        func expect(_ allowed: Set<UInt8>) -> Bool {
            guard index < scalars.count, allowed.contains(scalars[index]) else { return false }
            index += 1
            return true
        }
        guard let year = number(4), expect([0x2D]), let month = number(2), expect([0x2D]),
            let day = number(2), expect([0x20, 0x54]), let hour = number(2), expect([0x3A]),
            let minute = number(2), expect([0x3A]), let second = number(2)
        else { return nil }
        var fraction = 0.0
        if index < scalars.count, scalars[index] == 0x2E {
            index += 1
            var scale = 0.1
            var digits = 0
            while index < scalars.count, scalars[index] >= 0x30, scalars[index] <= 0x39 {
                digits += 1
                guard digits <= 9 else { return nil }
                fraction += Double(scalars[index] - 0x30) * scale
                scale /= 10
                index += 1
            }
            guard digits > 0 else { return nil }
        }
        var offsetSeconds = 0
        guard index < scalars.count else { return nil }
        switch scalars[index] {
        case 0x5A, 0x7A:  // Z, z
            index += 1
        case 0x2B, 0x2D:  // +, -
            let sign = scalars[index] == 0x2B ? 1 : -1
            index += 1
            guard let hours = number(2), expect([0x3A]), let minutes = number(2),
                hours < 24, minutes < 60
            else { return nil }
            offsetSeconds = sign * (hours * 3_600 + minutes * 60)
        default:
            return nil
        }
        guard index == scalars.count, (1...12).contains(month), (1...31).contains(day),
            hour < 24, minute < 60, second < 61
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(secondsFromGMT: 0) else { return nil }
        calendar.timeZone = utc
        let components = DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components),
            calendar.component(.day, from: base) == day
        else { return nil }
        return base.addingTimeInterval(fraction - Double(offsetSeconds))
    }

    // MARK: Transcript

    static func transcript(
        fileURL: URL, key: AgentHistorySessionKey, limits: AgentTranscriptLimits
    ) throws -> AgentTranscript {
        var builder = AgentTranscriptBuilder(limits: limits)
        var state = StepState()
        var skipped = 0
        let reachedByteLimit = try AgentHistoryFileReader.forEachLine(
            fileURL, maxBytes: limits.maximumBytes
        ) { line in
            guard let entry = AgentHistoryJSON.object(line) else {
                skipped += 1
                return true
            }
            append(entry, to: &builder, state: &state)
            return !builder.isFull
        }
        let truncation: AgentTranscript.TruncationReason? =
            builder.isFull ? .itemLimit : (reachedByteLimit ? .byteLimit : nil)
        return AgentTranscript(
            key: key, items: builder.items, truncation: truncation, skippedLineCount: skipped)
    }

    /// Tool names of the last model step, so each following `GENERIC` result
    /// gets the name of the call it answers (in order).
    struct StepState {
        var pendingToolNames: [String] = []
    }

    /// Adds the items of one step. Shared with the handoff collector, so a
    /// handoff and the Agent Session tab agree.
    static func append(
        _ entry: [String: Any], to builder: inout AgentTranscriptBuilder, state: inout StepState
    ) {
        let timestamp = AgentHistoryJSON.string(entry["created_at"]).flatMap(date)
        switch AgentHistoryJSON.string(entry["type"]) {
        case "USER_INPUT":
            state.pendingToolNames.removeAll()
            guard let text = userText(entry["content"]) else { return }
            builder.append(role: .user, kind: .message, text: text, timestamp: timestamp)
        case "PLANNER_RESPONSE":
            state.pendingToolNames.removeAll()
            if let thinking = AgentHistoryJSON.nonEmptyString(entry["thinking"]) {
                builder.append(
                    role: .assistant, kind: .thinking, text: thinking, timestamp: timestamp)
            }
            if let content = AgentHistoryJSON.nonEmptyString(entry["content"]) {
                builder.append(
                    role: .assistant, kind: .message, text: content, timestamp: timestamp)
            }
            for case let call as [String: Any] in AgentHistoryJSON.array(entry["tool_calls"]) ?? []
            {
                let name = AgentHistoryJSON.nonEmptyString(call["name"]) ?? "tool"
                state.pendingToolNames.append(name)
                let input = call["args"]
                builder.append(
                    role: .assistant, kind: .toolCall,
                    text: toolInputPreview(input),
                    detail: AgentHistoryEntryText.toolInputDetail(input),
                    toolName: name, timestamp: timestamp)
            }
        case "GENERIC":
            let content = AgentHistoryJSON.string(entry["content"]) ?? ""
            let error = AgentHistoryJSON.nonEmptyString(entry["error"])
            let isError = AgentHistoryJSON.string(entry["status"]) == "ERROR" || error != nil
            var detail = content
            if let error {
                detail = detail.isEmpty ? error : detail + "\n\n" + error
            }
            let name = state.pendingToolNames.isEmpty ? nil : state.pendingToolNames.removeFirst()
            builder.append(
                role: .user, kind: .toolResult,
                text: AgentHistoryEntryText.resultPreview(detail),
                detail: detail, toolName: name, isError: isError, timestamp: timestamp)
        default:
            // SYSTEM_MESSAGE and every unknown step type.
            return
        }
    }

    /// `agy` names tool arguments in PascalCase (`CommandLine`, `Path`,
    /// `Prompt`, …), so the shared preview keys do not match. These are
    /// tried first; the shared rules are the fallback.
    static let previewKeys = [
        "CommandLine", "Path", "Prompt", "Message", "ToolName", "Name", "toolSummary",
    ]
    static let pathKeys = ["Path", "path", "file_path", "FilePath"]

    static func toolInputPreview(_ input: Any?) -> String {
        var arguments = input
        if let text = input as? String { arguments = AgentHistoryJSON.object(jsonText: text) }
        if let object = arguments as? [String: Any] {
            for key in previewKeys {
                if let text = AgentHistoryJSON.nonEmptyString(object[key]) {
                    return AgentHistoryText.singleLine(
                        text, limit: AgentHistoryEntryText.previewLimit)
                }
            }
        }
        return AgentHistoryEntryText.toolInputPreview(input)
    }

    /// The file path arguments of one step's tool calls. Only the path is
    /// read, never the file.
    static func toolFilePaths(_ entry: [String: Any]) -> [String] {
        guard AgentHistoryJSON.string(entry["type"]) == "PLANNER_RESPONSE" else { return [] }
        var paths: [String] = []
        for case let call as [String: Any] in AgentHistoryJSON.array(entry["tool_calls"]) ?? [] {
            var arguments = call["args"]
            if let text = arguments as? String {
                arguments = AgentHistoryJSON.object(jsonText: text)
            }
            guard let object = arguments as? [String: Any],
                let path = pathKeys.lazy.compactMap({ AgentHistoryJSON.nonEmptyString(object[$0]) })
                    .first
            else { continue }
            if !paths.contains(path) { paths.append(path) }
        }
        return paths
    }

    /// The typed prompt: the text inside `<USER_REQUEST>`, else the whole
    /// content unless it is only a block the CLI added.
    static func userText(_ value: Any?) -> String? {
        guard let content = AgentHistoryJSON.string(value) else { return nil }
        if let request = AgentHistoryEntryText.tagContent("USER_REQUEST", in: content) {
            return request.isEmpty ? nil : AgentHistoryJSON.native(request)
        }
        guard let text = AgentHistoryJSON.nonEmptyString(content),
            !AgentHistoryEntryText.isTagWrapped(text)
        else { return nil }
        return text
    }
}
