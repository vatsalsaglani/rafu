import Foundation

/// The file of one subagent, wanted by the chat.
public struct ChatSubagentRequest: Equatable, Sendable {
    /// The session that started the subagent.
    public var parent: ChatSessionRef
    public var subagent: ChatSubagent
    /// How many earlier subagents of the session have the same instruction. For
    /// Grok Build only.
    public var rank: Int
    /// False reads what the file has now, and ends.
    public var follows: Bool

    public init(parent: ChatSessionRef, subagent: ChatSubagent, rank: Int = 0, follows: Bool) {
        self.parent = parent
        self.subagent = subagent
        self.rank = rank
        self.follows = follows
    }
}

/// Finds the file of a subagent beside the file of its parent. It uses only an id
/// that was checked, and never a path that the session file names.
public enum ChatSubagentFile {
    /// A longer line has a tool result or a request that no step shows. It is
    /// skipped before it takes memory.
    static let lineBytes = 256 << 10
    /// The most files that Rafu opens to find one of Grok Build.
    static let candidateLimit = 200

    /// Nil when the file is not there, or not known yet.
    @concurrent
    public static func source(for request: ChatSubagentRequest) async -> (any ChatSource)? {
        guard let file = url(for: request) else { return nil }
        let id = request.subagent.agentID ?? file.deletingPathExtension().lastPathComponent
        return ChatFileSource(
            session: ChatSessionRef(program: request.parent.program, sessionID: id, fileURL: file),
            startOffset: 0, limits: .init(lineBytes: lineBytes, follows: request.follows),
            isSubagent: true)
    }

    static func url(for request: ChatSubagentRequest) -> URL? {
        let parent = request.parent.fileURL
        let folder = parent.deletingLastPathComponent()
        let id = request.subagent.agentID ?? ""
        switch request.parent.program {
        case .claudeCode:
            // A subagent of a subagent is in the same folder.
            guard isPlainID(id) else { return nil }
            return parent.deletingPathExtension()
                .appending(path: "subagents/agent-\(id).jsonl", directoryHint: .notDirectory)
        case .codex:
            // `sessions/YYYY/MM/DD/`. A subagent can start on a later day.
            let sessions = folder.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            guard UUID(uuidString: id) != nil, sessions.lastPathComponent == "sessions" else {
                return nil
            }
            return ChatSessionFiles.codexFiles(id, in: sessions)
                .max { $0.lastPathComponent < $1.lastPathComponent }
        case .antigravity:
            // `brain/<id>/.system_generated/logs/`.
            let brain = folder.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
            guard UUID(uuidString: id) != nil, folder.lastPathComponent == "logs" else {
                return nil
            }
            return AntigravityHistoryParser.transcriptURL(brainDirectory: brain, conversationID: id)
        case .grokBuild:
            guard let digest = request.subagent.promptDigest else { return nil }
            let matches = grokFiles(in: folder.appending(path: "subagents")).lazy
                .filter { grokPrompt($0).map(ChatSubagent.digest(ofPrompt:)) == digest }
            return matches.dropFirst(request.rank).first
        }
    }

    private static func isPlainID(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count)
            && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0 | 0x20) }
    }

    /// The files with an id for a name, the oldest first. A folder with the same
    /// name is beside each.
    private static func grokFiles(in folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .creationDateKey,
        ]
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        let files = (entries ?? []).compactMap { url -> (url: URL, date: Date)? in
            guard url.pathExtension == "jsonl",
                UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true, values.isSymbolicLink != true
            else { return nil }
            return (url, values.creationDate ?? .distantPast)
        }
        return files.sorted {
            ($0.date, $0.url.lastPathComponent) < ($1.date, $1.url.lastPathComponent)
        }
        .suffix(candidateLimit).map(\.url)
    }

    /// The first line is the instruction.
    private static func grokPrompt(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: lineBytes),
            let end = head.firstIndex(of: AgentHistoryFileReader.newline),
            let entry = AgentHistoryJSON.object(Data(head[..<end])),
            AgentHistoryJSON.string(entry["role"]) == "user",
            let message = AgentHistoryJSON.dictionary(entry["message"]),
            let item = AgentHistoryJSON.dictionary(
                AgentHistoryJSON.array(message["content"])?.first)
        else { return nil }
        return GrokHistoryParser.userText(item["text"])
    }
}
