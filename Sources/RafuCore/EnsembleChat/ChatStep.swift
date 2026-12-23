import Foundation

/// One tool call of an agent.
///
/// A program can write the call and its result on two lines. The source then
/// appends two `step` events with the same `callID`: the first with no result,
/// the second complete, with the result. The reader shows the second one in
/// the place of the first.
public struct ChatStep: Equatable, Sendable {
    /// Nil when the program gives the call no id.
    public let callID: String?
    public let toolName: String
    /// One line for the closed step.
    public let summary: String
    public let detail: String?
    /// Nil when there is no result yet, or when the program records none. See
    /// `ChatCapabilities.hasToolResults` to tell the two apart.
    public let result: ChatStepResult?
    public let isError: Bool
    /// The name of the subagent of the same program that did the step.
    public let subagentLabel: String?

    public init(
        callID: String?,
        toolName: String,
        summary: String,
        detail: String? = nil,
        result: ChatStepResult? = nil,
        isError: Bool = false,
        subagentLabel: String? = nil
    ) {
        self.callID = callID
        self.toolName = toolName
        self.summary = summary
        self.detail = detail
        self.result = result
        self.isError = isError
        self.subagentLabel = subagentLabel
    }

    var textByteCount: Int {
        toolName.utf8.count + summary.utf8.count + (detail?.utf8.count ?? 0)
            + (result?.text.utf8.count ?? 0) + (subagentLabel?.utf8.count ?? 0)
    }
}

extension ChatStep: ChatRedactedDescription {
    public var redactedSummary: String { "ChatStep(\(textByteCount) bytes)" }
}

/// What a tool call returned, as far as the program recorded it.
public struct ChatStepResult: Equatable, Sendable {
    public let text: String
    /// True when the source cut the text to stay in its limit.
    public let isTruncated: Bool

    public init(text: String, isTruncated: Bool = false) {
        self.text = text
        self.isTruncated = isTruncated
    }
}

extension ChatStepResult: ChatRedactedDescription {
    public var redactedSummary: String { "ChatStepResult(\(text.utf8.count) bytes)" }
}
