import Foundation

/// What a program's session file is known to hold.
public struct ChatCapabilities: Equatable, Sendable {
    public enum Support: Hashable, Sendable {
        case yes
        case no
        /// Not tested. Never treat it as `yes`, and do not tell the user `no`.
        case unverified
    }

    public enum Thinking: Hashable, Sendable {
        /// No thinking record was seen.
        case none
        /// Blocks exist, but their text is empty.
        case emptyBlocks
        case text
        /// Inside the reply text, with no mark.
        case mixedIntoReply
    }

    public enum ContextWindow: Hashable, Sendable {
        case tokensAndWindow
        /// Token counts; no window size was seen, so there is no percentage.
        case tokensOnly
        case notRecorded
    }

    /// How to find the new session after `/clear`.
    public enum SessionLink: Hashable, Sendable {
        /// The new file names the old session.
        case recordInFile
        /// The running process shows which session it holds.
        case processID
        case unverified
    }

    public let hasTimestamps: Support
    public let hasToolResults: Support
    public let thinking: Thinking
    public let taskList: Support
    public let contextWindow: ContextWindow
    /// The file shows that a typed line waits for the agent.
    public let recordsQueuedLine: Support
    public let sessionLinkAfterClear: SessionLink
    public let compactionRecord: Support
    public let peerMessageForm: ChatPeerMessage.Form
    /// The file holds the image itself, not only the call that read it.
    public let imageInFile: Support

    public init(
        hasTimestamps: Support,
        hasToolResults: Support,
        thinking: Thinking,
        taskList: Support,
        contextWindow: ContextWindow,
        recordsQueuedLine: Support,
        sessionLinkAfterClear: SessionLink,
        compactionRecord: Support,
        peerMessageForm: ChatPeerMessage.Form,
        imageInFile: Support
    ) {
        self.hasTimestamps = hasTimestamps
        self.hasToolResults = hasToolResults
        self.thinking = thinking
        self.taskList = taskList
        self.contextWindow = contextWindow
        self.recordsQueuedLine = recordsQueuedLine
        self.sessionLinkAfterClear = sessionLinkAfterClear
        self.compactionRecord = compactionRecord
        self.peerMessageForm = peerMessageForm
        self.imageInFile = imageInFile
    }

    /// The results of real sessions on 2026-12-23 (the three spikes in
    /// `docs/plans/phases/ensemble-chat.md`), and nothing else. Change a value
    /// only after a new capture. The formats are private to each program and
    /// can change with an update.
    public static func verified(for program: ChatProgram) -> ChatCapabilities {
        switch program {
        case .claudeCode:
            // Claude Code 2.1.356; `/clear`, resume and compaction also with 2.1.357.
            ChatCapabilities(
                hasTimestamps: .yes,
                hasToolResults: .yes,
                thinking: .emptyBlocks,
                // The test session had no task tool, so this shows nothing.
                taskList: .unverified,
                contextWindow: .tokensOnly,
                recordsQueuedLine: .yes,
                // The `derived-from` record was seen only after a compaction,
                // and the process-id link is not tested.
                sessionLinkAfterClear: .unverified,
                compactionRecord: .yes,
                peerMessageForm: .channelUserLine,
                imageInFile: .yes)
        case .codex:
            // codex-cli 0.178.0; `/clear`, resume and compaction also with 0.180.0.
            ChatCapabilities(
                hasTimestamps: .yes,
                hasToolResults: .yes,
                thinking: .none,
                // No plan tool was found in one session. That is not proof of `no`.
                taskList: .unverified,
                contextWindow: .tokensAndWindow,
                recordsQueuedLine: .no,
                // The new file does not name the old session, and the
                // process-id link is not tested.
                sessionLinkAfterClear: .unverified,
                compactionRecord: .yes,
                peerMessageForm: .prefixedUserLine,
                imageInFile: .yes)
        case .antigravity:
            // agy 1.6.3.
            ChatCapabilities(
                hasTimestamps: .yes,
                hasToolResults: .yes,
                thinking: .text,
                taskList: .yes,
                contextWindow: .tokensOnly,
                recordsQueuedLine: .no,
                sessionLinkAfterClear: .processID,
                compactionRecord: .unverified,
                peerMessageForm: .receiveToolResult,
                imageInFile: .yes)
        case .grokBuild:
            // grok 2.0.21. The tokens are not in the transcript: `GrokSessionFacts`
            // reads them (2.0.25).
            ChatCapabilities(
                hasTimestamps: .no,
                hasToolResults: .no,
                thinking: .mixedIntoReply,
                taskList: .yes,
                contextWindow: .tokensOnly,
                recordsQueuedLine: .no,
                sessionLinkAfterClear: .processID,
                compactionRecord: .unverified,
                // The file has the `receive_messages` call, not the message text.
                peerMessageForm: .bridgeLog,
                imageInFile: .no)
        }
    }
}
