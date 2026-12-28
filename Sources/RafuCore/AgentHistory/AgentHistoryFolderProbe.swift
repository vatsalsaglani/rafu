import Foundation

/// The folder where a program started a session, as the program recorded it. It
/// gives this one path and no text of the session. It never guesses.
public enum AgentHistoryFolderProbe {
    /// The newest Antigravity conversations that it looks through.
    static let antigravityRowLimit = 2_000

    /// Nil when the program did not record one folder, and when the file is
    /// another session.
    @concurrent
    public static func folder(
        _ program: ChatProgram, sessionID: String, fileURL: URL, locations: AgentHistoryLocations
    ) async -> String? {
        guard let stamp = ChatFileStamp.read(fileURL) else { return nil }
        let summary: AgentHistorySessionSummary?
        switch program {
        case .claudeCode:
            summary = try? ClaudeCodeHistoryParser.summary(
                fileURL: fileURL, size: stamp.size, modificationDate: stamp.modifiedAt)
        case .codex:
            summary = try? CodexHistoryParser.summary(
                fileURL: fileURL, size: stamp.size, modificationDate: stamp.modifiedAt)
        case .antigravity:
            guard let database = locations.antigravitySummariesDatabase else { return nil }
            let rows = try? AntigravityHistoryIndex.read(
                databaseURL: database, limit: antigravityRowLimit
            ).rows
            return rows?.first { $0.conversationID == sessionID }.flatMap {
                AntigravityHistoryParser.onlyProjectPath(workspaceURIs: $0.workspaceURIs)
            }
        case .grokBuild:
            return locations.grokSessionsDirectory.flatMap {
                GrokHistoryIndex.meta(sessionID: sessionID, sessionsDirectory: $0)?.projectPath
            }
        }
        guard let summary, summary.key.sessionID.lowercased() == sessionID.lowercased(),
            let path = summary.projectPath, path.hasPrefix("/")
        else { return nil }
        return path
    }
}
