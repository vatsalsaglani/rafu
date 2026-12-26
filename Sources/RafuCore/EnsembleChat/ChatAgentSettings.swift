import Foundation

/// The model of an agent, as the program recorded it: the one that gave the newest
/// answer, or for Grok Build the one the session uses (`GrokSessionFacts`).
public struct ChatAgentSettings: Hashable, Sendable {
    /// The program of the session. A card can run another one later.
    public let program: ChatProgram
    /// The id of the model, for example `claude-opus-5-6`.
    public let model: String
    /// Nil when the program does not record it, as Antigravity.
    public let effort: String?
    /// Codex only. Nil when it is not known.
    public internal(set) var speed: CodexSpeed?

    public init(
        program: ChatProgram, model: String, effort: String? = nil, speed: CodexSpeed? = nil
    ) {
        self.program = program
        self.model = model
        self.effort = effort
        self.speed = speed
    }

    /// From the values of a session line. Nil when the line has no model.
    init?(program: ChatProgram, model: Any?, effort: Any? = nil, speed: CodexSpeed? = nil) {
        guard let model = AgentHistoryJSON.nonEmptyString(model) else { return nil }
        self.init(
            program: program, model: AgentHistoryText.singleLine(model, limit: 120),
            effort: AgentHistoryJSON.nonEmptyString(effort)
                .map { AgentHistoryText.singleLine($0, limit: 40) }, speed: speed)
    }
}
