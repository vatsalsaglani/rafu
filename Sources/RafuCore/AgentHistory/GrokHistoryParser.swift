import Foundation

/// Turns Grok Build index entries into summaries and reads one transcript.
///
/// Transcript: `projects/<folder>/agent-transcripts/<id>/<id>.jsonl`, one JSON
/// object for each line (checked with `grok` 2.0.13; the file holds no time
/// and no tool result):
/// - `{"role":"user","message":{"content":[{"type":"text","text":…}]}}`. The
///   text wraps the typed prompt in `<user_query>…</user_query>`, after a
///   `<timestamp>…</timestamp>` block that Grok Build added.
/// - `{"role":"assistant","message":{"content":[{"type":"text",…}, …]}}`.
/// - Assistant `content` can also hold `{"type":"tool_use","id","name",
///   "input"}` items.
/// Any other `role` or item type is skipped, never a failure.
///
/// Grok Build writes this file on its own schedule. One checked session with
/// a turn had none, and a session with no turn has an empty one, so a missing
/// or empty file is a normal state (`noTranscriptNotice`).
enum GrokHistoryParser {
    /// What the Agent Session tab says when the session has no transcript
    /// lines on disk.
    static let noTranscriptNotice =
        "Grok Build has no transcript on disk for this session. Resume it to read it."

    /// The file name that stands in for the transcript when none exists.
    static let metaFileName = "meta.json"

    /// A summary whose `fileURL` is `meta.json`, not a transcript.
    static func hasTranscriptFile(_ fileURL: URL) -> Bool {
        fileURL.lastPathComponent != metaFileName
    }

    // MARK: Summary

    /// `messageCount` is the number of transcript lines, `nil` when there is
    /// no transcript file.
    static func summary(
        entry: GrokHistoryEntry, messageCount: Int?, isMessageCountEstimated: Bool
    ) -> AgentHistorySessionSummary {
        AgentHistorySessionSummary(
            key: AgentHistorySessionKey(provider: .grokBuild, sessionID: entry.sessionID),
            title: entry.title ?? "Untitled Session",
            projectPath: entry.projectPath,
            startedAt: entry.createdAt,
            updatedAt: entry.updatedAt,
            gitBranch: nil,
            messageCount: messageCount ?? 0,
            isMessageCountEstimated: isMessageCountEstimated,
            fileURL: entry.transcript?.url ?? entry.metaURL,
            fileSize: entry.transcript?.size ?? entry.metaSize,
            modificationDate: entry.transcript?.modificationDate ?? entry.metaModificationDate)
    }

    // MARK: Transcript

    static func transcript(
        fileURL: URL, key: AgentHistorySessionKey, limits: AgentTranscriptLimits
    ) throws -> AgentTranscript {
        guard hasTranscriptFile(fileURL) else {
            return AgentTranscript(
                key: key, items: [], truncation: nil, skippedLineCount: 0,
                notice: noTranscriptNotice)
        }
        var builder = AgentTranscriptBuilder(limits: limits)
        var skipped = 0
        let reachedByteLimit = try AgentHistoryFileReader.forEachLine(
            fileURL, maxBytes: limits.maximumBytes
        ) { line in
            guard let entry = AgentHistoryJSON.object(line) else {
                skipped += 1
                return true
            }
            append(entry, to: &builder)
            return !builder.isFull
        }
        let truncation: AgentTranscript.TruncationReason? =
            builder.isFull ? .itemLimit : (reachedByteLimit ? .byteLimit : nil)
        // An empty file: the session has no turn yet, or Grok Build has not
        // written its lines.
        let isEmpty = builder.items.isEmpty && skipped == 0
        return AgentTranscript(
            key: key, items: builder.items, truncation: truncation, skippedLineCount: skipped,
            notice: isEmpty ? noTranscriptNotice : nil)
    }

    /// Adds the items of one line. Shared with the handoff collector, so a
    /// handoff and the Agent Session tab agree.
    static func append(_ entry: [String: Any], to builder: inout AgentTranscriptBuilder) {
        guard let role = role(entry["role"]),
            let message = AgentHistoryJSON.dictionary(entry["message"])
        else { return }
        for item in contentItems(message["content"]) {
            switch AgentHistoryJSON.string(item["type"]) {
            case "text":
                guard
                    let text = role == .user
                        ? userText(item["text"]) : AgentHistoryJSON.nonEmptyString(item["text"])
                else { continue }
                builder.append(role: role, kind: .message, text: text)
            case "tool_use":
                guard role == .assistant else { continue }
                let name = AgentHistoryJSON.nonEmptyString(item["name"]) ?? "tool"
                let input = item["input"]
                builder.append(
                    role: .assistant, kind: .toolCall,
                    text: AgentHistoryEntryText.toolInputPreview(input),
                    detail: AgentHistoryEntryText.toolInputDetail(input), toolName: name)
            default:
                continue
            }
        }
    }

    private static func role(_ value: Any?) -> AgentTranscriptItem.Role? {
        switch AgentHistoryJSON.string(value) {
        case "user": .user
        case "assistant": .assistant
        default: nil
        }
    }

    /// `content` is a list of items; a plain string is tolerated as one text
    /// item.
    private static func contentItems(_ value: Any?) -> [[String: Any]] {
        if let text = value as? String { return [["type": "text", "text": text]] }
        return (AgentHistoryJSON.array(value) ?? []).compactMap { $0 as? [String: Any] }
    }

    /// The typed prompt: the text inside `<user_query>`, else the whole text
    /// without its `<timestamp>` block, unless nothing else is left.
    static func userText(_ value: Any?) -> String? {
        guard let content = AgentHistoryJSON.string(value) else { return nil }
        if let query = AgentHistoryEntryText.tagContent("user_query", in: content) {
            return query.isEmpty ? nil : AgentHistoryJSON.native(query)
        }
        // No query tag: drop a leading `<timestamp>` block Grok Build added.
        var rest = content
        if let open = rest.range(of: "<timestamp>"),
            rest[rest.startIndex..<open.lowerBound].allSatisfy(\.isWhitespace),
            let close = rest.range(of: "</timestamp>", range: open.upperBound..<rest.endIndex)
        {
            rest = String(rest[close.upperBound...])
        }
        guard let text = AgentHistoryJSON.nonEmptyString(rest),
            !AgentHistoryEntryText.isTagWrapped(text)
        else { return nil }
        return text
    }

    /// The file path arguments of one line's tool calls. Only the path is
    /// read, never the file.
    static func toolFilePaths(_ entry: [String: Any]) -> [String] {
        guard role(entry["role"]) == .assistant,
            let message = AgentHistoryJSON.dictionary(entry["message"])
        else { return [] }
        var paths: [String] = []
        for item in contentItems(message["content"])
        where AgentHistoryJSON.string(item["type"]) == "tool_use" {
            guard let input = AgentHistoryJSON.dictionary(item["input"]),
                let path = ["path", "file_path"].lazy
                    .compactMap({ AgentHistoryJSON.nonEmptyString(input[$0]) }).first
            else { continue }
            if !paths.contains(path) { paths.append(path) }
        }
        return paths
    }

    // MARK: Message count

    /// The number of lines in the first `maximumBytes` of the file, scaled up
    /// for a larger file (then `isEstimated`). Counts newlines only; no line
    /// is parsed.
    static func lineCount(
        fileURL: URL, size: Int64, maximumBytes: Int = 4 << 20
    ) throws -> (count: Int, isEstimated: Bool) {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var count = 0
        var read = 0
        var lastByte: UInt8 = 0x0A
        while read < maximumBytes {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(1 << 20, maximumBytes - read)),
                !chunk.isEmpty
            else { break }
            read += chunk.count
            count += chunk.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
            lastByte = chunk[chunk.endIndex - 1]
        }
        if lastByte != 0x0A { count += 1 }
        guard Int64(read) < size else { return (count, false) }
        let scaled = Double(count) * Double(size) / Double(max(read, 1))
        return (Int(scaled.rounded()), true)
    }
}
