import Foundation

/// The text that Claude Code writes when a background task ends (checked on
/// 2026-12-26 with 2.1.358):
///
///     <task-notification>
///     <task-id>…</task-id>
///     <tool-use-id>…</tool-use-id>      absent in about a third
///     <status>completed</status>        or `failed`, `stopped`, `killed`
///     <summary>…</summary>
///     <result>…</result>                absent when the task was stopped
///     <usage><subagent_tokens>…</subagent_tokens><tool_uses>…</tool_uses>…</usage>
///     </task-notification>
///
/// A shell command and a monitor give the same text, with another task id
/// (checked on 2026-12-29 with 2.1.328 to 2.1.358):
/// - The summary of a command ends with `completed (exit code 0)`, `completed
///   (exit code 1: No matches found)` or `failed with exit code 1`.
/// - An event of a monitor has `<event>` and no `<status>`.
/// - A subagent that waits for its own background work has the status
///   `completed` too, but its summary says `is waiting on its own background
///   work`. In 92 of 97 cases another notification came later. So it works.
struct ClaudeTaskNotification: Equatable {
    let taskID: String
    let toolUseID: String?
    let state: ChatSubagent.State
    /// Nil when there is none, or when the text only says that the report came
    /// in another line.
    let result: String?
    let tokens: Int?
    let toolUseCount: Int?
    let durationMs: Int?
    /// Only for a shell command.
    let exitCode: Int?

    private static let handedBack =
        "This agent's report was delivered to you as a message from"

    /// Nil for any other text, and for a status that Rafu does not know.
    init?(_ text: String) {
        guard text.hasPrefix("<task-notification>") else { return nil }
        // The result is free text and can have any tag in it.
        var head = Substring(text)
        var tail = Substring(text)
        var result: Substring?
        if let start = text.range(of: "<result>") {
            head = text[..<start.lowerBound]
            tail = ""
            if let end = text.range(
                of: "</result>", options: .backwards, range: start.upperBound..<text.endIndex)
            {
                result = text[start.upperBound..<end.lowerBound]
                tail = text[end.upperBound...]
            }
        }
        let summary = Self.summary(in: head)
        // The summary and the event are free text too. They come after the ids.
        for tag in ["<summary>", "<event>"] {
            if let start = head.range(of: tag) { head = head[..<start.lowerBound] }
        }
        guard let taskID = Self.tag("task-id", in: head) else { return nil }
        switch Self.tag("status", in: head) {
        case "completed":
            state = summary.hasSuffix("\" is waiting on its own background work") ? .working : .done
        case "failed": state = .failed
        case "stopped", "killed": state = .stopped
        default: return nil
        }
        self.taskID = taskID
        toolUseID = Self.tag("tool-use-id", in: head)
        let report = result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.result = report.isEmpty || report.hasPrefix(Self.handedBack) ? nil : report
        tokens = Self.tag("subagent_tokens", in: tail).flatMap(Int.init)
        toolUseCount = Self.tag("tool_uses", in: tail).flatMap(Int.init)
        durationMs = Self.tag("duration_ms", in: tail).flatMap(Int.init)
        exitCode =
            summary.firstMatch(
                of:
                    /(?:completed \(exit code (-?[0-9]{1,9})(?::[^\n]*)?\)|failed with exit code (-?[0-9]{1,9}))$/
            ).flatMap { ($0.1 ?? $0.2).flatMap { Int($0) } }
    }

    /// An event of a monitor: the id of its task, and what it says. Nil for any
    /// other text.
    static func event(_ text: String) -> (taskID: String, text: String)? {
        guard text.hasPrefix("<task-notification>"),
            let start = text.range(of: "<event>"),
            let end = text.range(
                of: "</event>", options: .backwards, range: start.upperBound..<text.endIndex)
        else { return nil }
        var head = text[..<start.lowerBound]
        if let summary = head.range(of: "<summary>") { head = head[..<summary.lowerBound] }
        guard let taskID = tag("task-id", in: head), tag("status", in: head) == nil else {
            return nil
        }
        let event = text[start.upperBound..<end.lowerBound]
        return (taskID, event.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func summary(in head: Substring) -> String {
        guard let start = head.range(of: "<summary>"),
            let end = head.range(
                of: "</summary>", options: .backwards, range: start.upperBound..<head.endIndex)
        else { return "" }
        return head[start.upperBound..<end.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tag(_ name: String, in text: Substring) -> String? {
        guard let start = text.range(of: "<\(name)>"),
            let end = text.range(of: "</\(name)>", range: start.upperBound..<text.endIndex)
        else { return nil }
        let value = text[start.upperBound..<end.lowerBound]
        return value.isEmpty || value.utf8.count > 256 ? nil : String(value)
    }
}
