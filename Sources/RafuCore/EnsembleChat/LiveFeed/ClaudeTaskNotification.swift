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
/// A shell command and a monitor give the same text, with another task id.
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
        guard let taskID = Self.tag("task-id", in: head) else { return nil }
        switch Self.tag("status", in: head) {
        case "completed": state = .done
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
    }

    private static func tag(_ name: String, in text: Substring) -> String? {
        guard let start = text.range(of: "<\(name)>"),
            let end = text.range(of: "</\(name)>", range: start.upperBound..<text.endIndex)
        else { return nil }
        let value = text[start.upperBound..<end.lowerBound]
        return value.isEmpty || value.utf8.count > 256 ? nil : String(value)
    }
}
