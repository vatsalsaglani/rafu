import Foundation

/// The conversation that an `agy` process holds: it keeps
/// `conversations/<id>.db` open.
///
/// Seen with agy 1.6.3: after `/clear` it holds the old and the new file, and
/// the newest is current. "Newest" is the time the file was made, because the
/// program can still write to the old one.
public struct AntigravitySessionLocator: ChatSessionLocator {
    private let files: ChatSessionFiles
    private let openPaths: @Sendable (Int32) -> [String]?

    public init(locations: AgentHistoryLocations) {
        self.init(locations: locations, openPaths: { ProcessOpenFiles.paths(processID: $0) })
    }

    init(
        locations: AgentHistoryLocations, openPaths: @escaping @Sendable (Int32) -> [String]?
    ) {
        files = ChatSessionFiles(locations: locations)
        self.openPaths = openPaths
    }

    @concurrent
    public func currentSession(agentProcessID: Int32) async -> ChatSessionRef? {
        guard case .found(let session) = lookup(agentProcessID: agentProcessID) else { return nil }
        return session
    }

    func lookup(agentProcessID: Int32) -> ChatSessionLookup {
        guard let folder = files.locations.antigravityDirectory,
            // The kernel gives resolved paths.
            let resolved = realpath(folder.path(percentEncoded: false), nil)
        else { return .unknown }
        defer { free(resolved) }
        let prefix = String(cString: resolved) + "/conversations/"
        let held = Set(openPaths(agentProcessID) ?? []).compactMap { path in
            Self.conversationID(path, prefix: prefix).flatMap { id in
                ChatFileStamp.read(URL(filePath: path)).map { (id: id, createdAt: $0.createdAt) }
            }
        }
        guard let newest = held.max(by: { $0.createdAt < $1.createdAt }) else { return .unknown }
        return files.lookup(.antigravity, sessionID: newest.id)
    }

    private static func conversationID(_ path: String, prefix: String) -> String? {
        guard path.hasPrefix(prefix), path.hasSuffix(".db") else { return nil }
        let id = path.dropFirst(prefix.count).dropLast(".db".count)
        return id.contains("/") ? nil : String(id)
    }
}
