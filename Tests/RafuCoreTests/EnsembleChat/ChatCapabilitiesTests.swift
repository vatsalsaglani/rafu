import Testing

@testable import RafuCore

/// Each test is one column of the spike tables in
/// `docs/plans/phases/ensemble-chat.md`. Change one only with a new capture.
@Suite("Ensemble Chat capabilities")
struct ChatCapabilitiesTests {
    @Test("Claude Code matches the spike tables")
    func claudeCode() {
        #expect(
            ChatCapabilities.verified(for: .claudeCode)
                == ChatCapabilities(
                    hasTimestamps: .yes, hasToolResults: .yes, thinking: .emptyBlocks,
                    taskList: .unverified, contextWindow: .tokensOnly, recordsQueuedLine: .yes,
                    sessionLinkAfterClear: .recordInFile, compactionRecord: .yes,
                    peerMessageForm: .channelUserLine, imageInFile: .yes))
    }

    @Test("Codex matches the spike tables")
    func codex() {
        #expect(
            ChatCapabilities.verified(for: .codex)
                == ChatCapabilities(
                    hasTimestamps: .yes, hasToolResults: .yes, thinking: .none,
                    taskList: .unverified, contextWindow: .tokensAndWindow,
                    recordsQueuedLine: .no, sessionLinkAfterClear: .unverified,
                    compactionRecord: .yes, peerMessageForm: .prefixedUserLine,
                    imageInFile: .yes))
    }

    @Test("Antigravity matches the spike tables")
    func antigravity() {
        #expect(
            ChatCapabilities.verified(for: .antigravity)
                == ChatCapabilities(
                    hasTimestamps: .yes, hasToolResults: .yes, thinking: .text,
                    taskList: .yes, contextWindow: .tokensOnly, recordsQueuedLine: .no,
                    sessionLinkAfterClear: .processID, compactionRecord: .unverified,
                    peerMessageForm: .receiveToolResult, imageInFile: .yes))
    }

    @Test("Grok Build matches the spike tables")
    func grokBuild() {
        #expect(
            ChatCapabilities.verified(for: .grokBuild)
                == ChatCapabilities(
                    hasTimestamps: .no, hasToolResults: .no, thinking: .mixedIntoReply,
                    taskList: .yes, contextWindow: .notRecorded, recordsQueuedLine: .no,
                    sessionLinkAfterClear: .processID, compactionRecord: .unverified,
                    peerMessageForm: .receiveToolResult, imageInFile: .no))
    }

    @Test("Each program maps to one history provider and one hook provider, and back")
    func providerMappings() {
        #expect(ChatProgram.allCases.count == AgentHistoryProvider.allCases.count)
        #expect(ChatProgram.allCases.count == AgentHookProvider.allCases.count)
        for program in ChatProgram.allCases {
            #expect(ChatProgram(program.historyProvider) == program)
            #expect(ChatProgram(program.hookProvider) == program)
            #expect(program.hookProvider.displayName == program.displayName)
        }
    }
}
