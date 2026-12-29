import Foundation

/// How much work of an agent goes on beside its turn. Numbers only.
public struct AgentBackgroundWork: Equatable, Sendable {
    public var subagents: Int
    public var commands: Int
    public var monitors: Int

    public init(subagents: Int = 0, commands: Int = 0, monitors: Int = 0) {
        self.subagents = subagents
        self.commands = commands
        self.monitors = monitors
    }

    public var total: Int { subagents + commands + monitors }
    public var isEmpty: Bool { total == 0 }

    /// "1 subagent, 2 commands". Nil when there is none.
    public var words: String? {
        let parts = [
            (subagents, "subagent"), (commands, "command"), (monitors, "monitor"),
        ].filter { $0.0 > 0 }.map { count, word in "\(count) \(word)\(count == 1 ? "" : "s")" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The hooks and the session file both count subagents. The file knows the
    /// end of a subagent that has no `SubagentStop`; the hooks know a subagent
    /// before the file is read. So: the hooks' subagents that did not end in the
    /// file, or the number of the file when it is larger.
    public static func joined(
        file: AgentBackgroundWork?, ended: Set<String>, hooks: [TrackedSubagent]
    ) -> AgentBackgroundWork {
        var work = file ?? AgentBackgroundWork()
        work.subagents = max(work.subagents, hooks.count { !ended.contains($0.id) })
        return work
    }
}
