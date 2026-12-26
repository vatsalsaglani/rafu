import CryptoKit
import Foundation

/// One subagent of the same program, as its agent reports it.
///
/// A source appends one `subagent` event for each report, all with the same
/// `callID`. The newest report is the one that counts, see `merged(over:)`.
public struct ChatSubagent: Equatable, Sendable {
    public enum State: Hashable, Sendable {
        case working
        case done
        case failed
        case stopped
    }

    /// The `callID` in the file of a subagent for a report about itself.
    static let ownCallID = "own"

    /// The subagent itself says that it is done, in its own file.
    public static func ownEnd() -> ChatSubagent {
        ChatSubagent(callID: ownCallID, name: "", state: .done)
    }

    public var isOwnReport: Bool { callID == Self.ownCallID }

    /// The id of the call that started the subagent.
    public var callID: String
    /// Nil until the program gives the subagent an id of its own. Grok Build
    /// never does.
    public var agentID: String?
    /// The short description of the task.
    public var name: String
    public var type: String?
    public var model: String?
    public var state: State
    /// The call asked for a run in the background.
    public var isBackground: Bool
    // The three figures are nil until the program records them.
    public var durationMs: Int?
    public var toolUseCount: Int?
    public var tokens: Int?
    /// Nil in a report that says nothing about the result.
    public var result: ChatStepResult?
    /// Finds the file of a Grok Build subagent, whose id is not recorded: its
    /// first line is the instruction. The instruction itself is not kept.
    public var promptDigest: String?
    /// The session ended before a result was recorded.
    public var isCutOff: Bool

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
        result: ChatStepResult? = nil,
        promptDigest: String? = nil,
        isCutOff: Bool = false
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
        self.promptDigest = promptDigest
        self.isCutOff = isCutOff
    }

    /// This report in the place of an earlier one. A report with no result
    /// keeps the result that was there.
    public func merged(over earlier: ChatSubagent) -> ChatSubagent {
        guard result == nil else { return self }
        var merged = self
        merged.result = earlier.result
        return merged
    }

    /// A subagent that worked when its session ended. Nobody reports its end.
    public func cutOff() -> ChatSubagent {
        guard state == .working else { return self }
        var ended = self
        ended.state = .stopped
        ended.isCutOff = true
        return ended
    }

    static func digest(ofPrompt prompt: String) -> String {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var textByteCount: Int {
        name.utf8.count + (type?.utf8.count ?? 0) + (model?.utf8.count ?? 0)
            + (result?.text.utf8.count ?? 0)
    }
}

extension ChatSubagent: ChatRedactedDescription {
    public var redactedSummary: String { "ChatSubagent(\(textByteCount) bytes)" }
}
