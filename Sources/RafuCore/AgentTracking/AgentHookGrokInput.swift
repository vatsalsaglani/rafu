import Foundation

/// Grok Build's (`grok`) hook JSON. Grok sends camelCase keys and, beside
/// them, Claude Code's snake_case names (`session_id`, `hook_event_name` in
/// PascalCase, `cwd`, `tool_name`, `tool_use_id`, `notification_type`,
/// `last_assistant_message`; checked live with `grok` 2.0.13). It is mapped
/// to the Claude/Codex shape before the shared normalization.
///
/// Only identity and lifecycle are read. The prompt, `tool_input`,
/// `tool_response`, the transcript path and a notification's `message` are
/// never copied into the result. A `Stop` keeps its bounded
/// `last_assistant_message`, as for Claude Code.
public enum AgentHookGrokInput {
    /// The events of Rafu's Grok Build hook file (Grok's hook guide, events
    /// table). `StopCancelled` is mapped to `Interrupt`.
    public static let eventNames = [
        "SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse",
        "PostToolUseFailure", "Stop", "StopFailure", "StopCancelled", "Notification",
        "SubagentStart", "SubagentStop",
    ]

    /// The `Stop` reason of a normal turn end. After `SessionEnd` Grok fires
    /// one more `Stop` with `reason: "shutdown"`; that one, and every other
    /// reason, is dropped, or the session would come back after it ended.
    public static let turnEndReason = "end_turn"

    /// The environment key that Grok sets for each hook process
    /// (`session_start`, `stop`, …). Grok also runs Rafu's Claude Code hook
    /// entries (its Claude compatibility), and this key tells such a run
    /// apart from a Claude Code run.
    public static let hookEventEnvironmentKey = "GROK_HOOK_EVENT"

    static func normalize(_ input: [String: Any]) throws -> [String: Any] {
        guard let name = input["hook_event_name"] as? String, eventNames.contains(name) else {
            throw AgentHookEventError.unknownEvent
        }
        // A sub-agent's own session carries `subagentType`; the main session
        // never does. Only the two sub-agent events of the parent are kept.
        if input["subagentType"] != nil, name != "SubagentStart", name != "SubagentStop" {
            throw AgentHookEventError.unknownEvent
        }
        if name == "Stop", input["reason"] as? String != turnEndReason {
            throw AgentHookEventError.unknownEvent
        }
        var result: [String: Any] = [
            "hook_event_name": name == "StopCancelled" ? "Interrupt" : name
        ]
        result["session_id"] = input["session_id"] ?? input["sessionId"]
        result["cwd"] = input["cwd"]
        result["tool_name"] = input["tool_name"] ?? input["toolName"]
        // The id holds a line break (`call-…-0\nfc_…`); the shared
        // normalization removes control characters from it.
        result["tool_use_id"] = input["tool_use_id"] ?? input["toolUseId"]
        if name == "Notification" {
            result["notification_type"] = input["notification_type"] ?? input["notificationType"]
        }
        if name == "Stop" {
            result["last_assistant_message"] =
                input["last_assistant_message"] ?? input["lastAssistantMessage"]
        }
        return result
    }

    /// The one event of the opt-in answer entry.
    public static let answerEventName = "PreToolUse"

    /// The request summary of an answer-mode `PreToolUse` payload: the tool
    /// input (`tool_input`, else `toolInput`) and Grok's cut flag
    /// (`toolInputTruncated`, else `tool_input_truncated`). Only the answer
    /// mode of the helper reads it; the text never reaches a log.
    static func requestSummary(_ raw: [String: Any], toolName: String?)
        -> AgentPermissionRequestSummary
    {
        // Absent is not cut; any value other than `false` is.
        let flag = raw["toolInputTruncated"] ?? raw["tool_input_truncated"]
        let truncated = flag.map { ($0 as? Bool) != false } ?? false
        return AgentPermissionRequestSummary.classifyGrok(
            toolName: toolName, toolInput: raw["tool_input"] ?? raw["toolInput"],
            truncated: truncated)
    }

    /// The event that the helper's Grok Build answer mode writes for
    /// `payload`, or `nil`: write nothing. `nil` when the hidden usage run
    /// set the ignore key, when Rafu does not hold the Grok Build watch lock
    /// (`watched`; then no command or question reaches the spool), or for
    /// any payload that is not a `PreToolUse` of the main session. The helper
    /// prints nothing in every case: for Grok no output is "no opinion".
    public static func answerEvent(
        payload: Data?, watched: Bool, environment: [String: String]
    ) -> AgentHookEvent? {
        guard !AgentHookHelperPolicy.ignoresEvents(environment: environment), watched,
            let payload,
            let event = try? AgentHookEvent(
                provider: .grok, payload: payload, includesRequestSummary: true),
            event.hookEventName == answerEventName, event.requestSummary != nil
        else { return nil }
        return event
    }

    /// Whether `environment` belongs to a hook process that Grok started.
    public static func isGrokHookRun(environment: [String: String]) -> Bool {
        environment[hookEventEnvironmentKey] != nil
    }

    /// The prefix of `grok`'s kernel process name
    /// (`agent-host-2.0.13-macos-aarch64`). Only `argv[0]` is `grok`, and the
    /// version is in the name, so an exact name would break at each update.
    public static let processNamePrefix = "agent-host-"
}

extension AgentHookHelperPolicy {
    /// The provider whose event the helper writes for its first argument, or
    /// `nil`: write nothing and print nothing.
    ///
    /// - An unknown argument (an old `cursor` entry) gives `nil`.
    /// - `claude` in a hook process that Grok started (`GROK_HOOK_EVENT` is
    ///   set) gives `nil`. Grok runs Rafu's Claude Code entries from
    ///   `~/.claude/settings.json`, and such an event would show a `grok`
    ///   terminal as Claude Code. Grok Build reports through its own file.
    public static func eventProvider(argument: String, environment: [String: String])
        -> AgentHookProvider?
    {
        guard let provider = AgentHookProvider(rawValue: argument) else { return nil }
        if provider == .claude, AgentHookGrokInput.isGrokHookRun(environment: environment) {
            return nil
        }
        return provider
    }

    /// Whether an ancestor with the kernel process name `name` is the agent
    /// process of `provider`: `agy` for Antigravity; `grok`, or a name that
    /// starts with `agent-host-`, for Grok Build. `false` for the others,
    /// which have a session-end event.
    public static func isAgentProcessName(_ name: String, provider: AgentHookProvider) -> Bool {
        switch provider {
        case .agy: name == "agy"
        case .grok: name == "grok" || name.hasPrefix(AgentHookGrokInput.processNamePrefix)
        case .claude, .codex: false
        }
    }
}
