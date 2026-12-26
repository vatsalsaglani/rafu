import Foundation

/// Finds the session that an agent terminal shows now.
public protocol ChatSessionFinding: Sendable {
    /// - Parameters:
    ///   - agentProcessIDs: The processes that can be the agent, the nearest to
    ///     the shell first. Used for Antigravity and Grok Build.
    ///   - sessionID: The id from the hooks (Claude Code) or from the message
    ///     bridge (Codex). Their link by process id is not tested.
    func find(
        _ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?
    ) async -> ChatSessionLookup
}

public struct ChatSessionFinder: ChatSessionFinding {
    private let files: ChatSessionFiles
    private let grok: GrokSessionLocator
    private let antigravity: AntigravitySessionLocator

    public init(locations: AgentHistoryLocations) {
        files = ChatSessionFiles(locations: locations)
        grok = GrokSessionLocator(locations: locations)
        antigravity = AntigravitySessionLocator(locations: locations)
    }

    @concurrent
    public func find(
        _ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?
    ) async -> ChatSessionLookup {
        switch program {
        case .claudeCode, .codex:
            sessionID.map { files.lookup(program, sessionID: $0) } ?? .unknown
        case .antigravity:
            first(agentProcessIDs, antigravity.lookup(agentProcessID:))
        case .grokBuild:
            first(agentProcessIDs, grok.lookup(agentProcessID:))
        }
    }

    /// The file of a session that no process has to hold now.
    @concurrent
    public func file(_ program: ChatProgram, sessionID: String) async -> ChatSessionLookup {
        files.lookup(program, sessionID: sessionID)
    }

    /// A start script can have the agent's name too, so try each process.
    private func first(
        _ processIDs: [Int32], _ lookup: (Int32) -> ChatSessionLookup
    ) -> ChatSessionLookup {
        for processID in processIDs {
            let result = lookup(processID)
            if result != .unknown { return result }
        }
        return .unknown
    }
}
