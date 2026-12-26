import Foundation

public enum ChatSessionLookup: Equatable, Sendable {
    case found(ChatSessionRef)
    /// The session is known, but the program did not write its file yet.
    case fileMissing
    case unknown
}

/// Finds the file of a session by the session's own id. It never picks a file
/// by its folder, title or age.
struct ChatSessionFiles: Sendable {
    let locations: AgentHistoryLocations

    func lookup(_ program: ChatProgram, sessionID: String) -> ChatSessionLookup {
        // The id becomes a part of a path.
        guard AntigravityHistoryParser.isUsableID(sessionID) else { return .unknown }
        let files: [URL]
        switch program {
        case .claudeCode:
            files = Self.folders(in: locations.claudeProjectsDirectory).map {
                $0.appending(path: "\(sessionID).jsonl", directoryHint: .notDirectory)
            }
        case .codex:
            files = Self.codexFiles(sessionID, in: locations.codexSessionsDirectory)
        case .antigravity:
            guard let brain = locations.antigravityBrainDirectory else { return .unknown }
            files = [
                AntigravityHistoryParser.transcriptURL(
                    brainDirectory: brain, conversationID: sessionID)
            ]
        case .grokBuild:
            guard let projects = locations.grokProjectsDirectory else { return .unknown }
            files = Self.folders(in: projects).map {
                $0.appending(
                    path: "agent-transcripts/\(sessionID)/\(sessionID).jsonl",
                    directoryHint: .notDirectory)
            }
        }
        // A resumed Codex thread can have two files with one id. The newest wins.
        let newest =
            files
            .compactMap { url in ChatFileStamp.read(url).map { (url: url, stamp: $0) } }
            .max { $0.stamp.modifiedAt < $1.stamp.modifiedAt }
        guard let newest else { return .fileMissing }
        return .found(
            ChatSessionRef(program: program, sessionID: sessionID, fileURL: newest.url))
    }

    /// `sessions/YYYY/MM/DD/rollout-<time>-<id>.jsonl`.
    static func codexFiles(_ sessionID: String, in sessions: URL) -> [URL] {
        let ending = "-\(sessionID).jsonl".lowercased()
        return folders(in: sessions)
            .flatMap(folders(in:))
            .flatMap(folders(in:))
            .flatMap { day in
                names(in: day)
                    .filter { $0.hasPrefix("rollout-") && $0.lowercased().hasSuffix(ending) }
                    .map { day.appending(path: $0, directoryHint: .notDirectory) }
            }
    }

    private static func names(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
            ?? []
    }

    /// The real folders, not the symbolic links, in `folder`.
    private static func folders(in folder: URL) -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        return (entries ?? []).filter {
            let values = try? $0.resourceValues(forKeys: keys)
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }
}
