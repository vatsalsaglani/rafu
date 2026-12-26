import Foundation

/// One subagent of the same program, as its agent reports it.
///
/// A source appends one `subagent` event for each report, all with the same
/// `callID`. The newest report is the one that counts.
public struct ChatSubagent: Equatable, Sendable {
    public enum State: Hashable, Sendable {
        case working
        case done
        case failed
        case stopped
    }

    /// The id of the call that started the subagent.
    public let callID: String
    /// Nil until the program gives the subagent an id of its own.
    public let agentID: String?
    /// The short description of the task.
    public let name: String
    public let type: String?
    public let model: String?
    public let state: State
    /// The call asked for a run in the background.
    public let isBackground: Bool
    // The three figures are nil until the program records them.
    public let durationMs: Int?
    public let toolUseCount: Int?
    public let tokens: Int?
    public let result: ChatStepResult?

    public init(
        callID: String,
        agentID: String? = nil,
        name: String,
        type: String? = nil,
        model: String? = nil,
        state: State,
        isBackground: Bool = false,
        durationMs: Int? = nil,
        toolUseCount: Int? = nil,
        tokens: Int? = nil,
        result: ChatStepResult? = nil
    ) {
        self.callID = callID
        self.agentID = agentID
        self.name = name
        self.type = type
        self.model = model
        self.state = state
        self.isBackground = isBackground
        self.durationMs = durationMs
        self.toolUseCount = toolUseCount
        self.tokens = tokens
        self.result = result
    }

    var textByteCount: Int {
        name.utf8.count + (type?.utf8.count ?? 0) + (model?.utf8.count ?? 0)
            + (result?.text.utf8.count ?? 0)
    }
}

extension ChatSubagent: ChatRedactedDescription {
    public var redactedSummary: String { "ChatSubagent(\(textByteCount) bytes)" }
}
