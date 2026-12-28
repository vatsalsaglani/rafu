import Foundation

/// One listed Grok Build session: what `sessions/<id>/meta.json` says, and
/// where its transcript file is, if Grok Build wrote one.
struct GrokHistoryEntry: Equatable, Sendable {
    let sessionID: String
    /// The cleaned one-line title, or `nil` when `meta.json` has none.
    let title: String?
    /// The first workspace path, absolute and normalized.
    let projectPath: String
    let createdAt: Date?
    let updatedAt: Date
    /// `sessions/<id>/meta.json`.
    let metaURL: URL
    let metaSize: Int64
    let metaModificationDate: Date
    /// `projects/<folder>/agent-transcripts/<id>/<id>.jsonl`, a regular file.
    /// `nil` when Grok Build has not written one for this session.
    let transcript: GrokTranscriptFile?
}

struct GrokTranscriptFile: Equatable, Sendable {
    let url: URL
    let size: Int64
    let modificationDate: Date
}

/// Lists Grok Build sessions from `<grok home>/agent-host`, read-only.
///
/// Layout (checked with `grok` 2.0.13; the bundled guide names a different
/// folder, `~/.grok/sessions/<encoded-cwd>/<id>/`, that does not exist on a
/// daemon install):
/// - `sessions/<id>/meta.json`: keys `schemaVersion`, `sessionId`, `origin`,
///   `createdAtMs`, `updatedAtMs`, `title`, `isArchived`, `workspacePaths`.
///   A session that never had a turn has no `updatedAtMs` and no `title`.
/// - `projects/<folder>/agent-transcripts/<id>/<id>.jsonl`: the transcript.
///   The folder name is not computed from the path (only two examples are
///   known); Rafu finds it by the session id.
/// - `sessions/<id>/session.sqlite`: Cursor's blob store. Rafu never opens it.
///
/// Every failure of one session skips that session. Only cancellation throws.
enum GrokHistoryIndex {
    enum Failure: String, Equatable, Sendable {
        /// No `sessions/` folder: Grok Build is not installed or never ran.
        case missing
        /// The folder exists but cannot be listed.
        case unreadable
    }

    struct Result: Equatable, Sendable {
        let entries: [GrokHistoryEntry]
        let failure: Failure?
    }

    /// The largest `meta.json` Rafu reads. A real one is about 300 bytes.
    static let maximumMetaBytes = 64 << 10
    /// The most `projects/` folders searched for transcripts.
    static let maximumProjectFolders = 512
    /// The most `agent-transcripts/` entries listed in one project folder.
    static let maximumTranscriptFolders = 20_000
    static let supportedSchemaVersion = 1

    private static let folderKeys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
    ]
    private static let fileKeys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
    ]

    static func read(sessionsDirectory: URL, projectsDirectory: URL, limit: Int) throws -> Result {
        var isDirectory: ObjCBool = false
        guard
            FileManager.default.fileExists(
                atPath: sessionsDirectory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return Result(entries: [], failure: .missing) }
        guard let folders = try realFolders(in: sessionsDirectory) else {
            return Result(entries: [], failure: .unreadable)
        }
        var metas: [(id: String, meta: Meta, file: MetaFile)] = []
        for folder in folders.prefix(max(limit, 0)) {
            try Task.checkCancellation()
            let id = folder.url.lastPathComponent
            guard AntigravityHistoryParser.isUsableID(id),
                let file = metaFile(in: folder.url),
                let meta = withAutoreleasePool({ parseMeta(file.data, folderName: id) })
            else { continue }
            metas.append((id, meta, file))
        }
        let transcripts = try findTranscripts(
            ids: Set(metas.map(\.id)), projectsDirectory: projectsDirectory)
        let entries = metas.map { item in
            GrokHistoryEntry(
                sessionID: item.id, title: item.meta.title, projectPath: item.meta.projectPath,
                createdAt: item.meta.createdAt, updatedAt: item.meta.updatedAt,
                metaURL: item.file.url, metaSize: item.file.size,
                metaModificationDate: item.file.modificationDate, transcript: transcripts[item.id])
        }
        return Result(entries: entries, failure: nil)
    }

    // MARK: meta.json

    struct Meta: Equatable, Sendable {
        let title: String?
        let projectPath: String
        let createdAt: Date?
        let updatedAt: Date
    }

    /// The meta of one session, or `nil` when it is not usable.
    static func meta(sessionID: String, sessionsDirectory: URL) -> Meta? {
        // The id becomes a part of a path.
        guard AntigravityHistoryParser.isUsableID(sessionID) else { return nil }
        let folder = sessionsDirectory.appendingPathComponent(sessionID, isDirectory: true)
        guard let values = try? folder.resourceValues(forKeys: Set(folderKeys)),
            values.isDirectory == true, values.isSymbolicLink != true,
            let file = metaFile(in: folder)
        else { return nil }
        return parseMeta(file.data, folderName: sessionID)
    }

    private struct MetaFile {
        let url: URL
        let data: Data
        let size: Int64
        let modificationDate: Date
    }

    /// `meta.json` as a regular file of at most `maximumMetaBytes`.
    private static func metaFile(in folder: URL) -> MetaFile? {
        let url = folder.appendingPathComponent("meta.json", isDirectory: false)
        guard let values = try? url.resourceValues(forKeys: Set(fileKeys)),
            values.isRegularFile == true, values.isSymbolicLink != true,
            let size = values.fileSize, size > 0, size <= maximumMetaBytes,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        // One byte more than the limit: a file that grew since the check.
        guard let data = try? handle.read(upToCount: maximumMetaBytes + 1),
            data.count <= maximumMetaBytes
        else { return nil }
        return MetaFile(
            url: url.standardizedFileURL, data: data, size: Int64(data.count),
            modificationDate: values.contentModificationDate ?? .distantPast)
    }

    /// Keeps a session only when `schemaVersion` is 1, `sessionId` equals the
    /// folder name, `updatedAtMs` is there (a session with no turn has none),
    /// and the first workspace path is absolute.
    static func parseMeta(_ data: Data, folderName: String) -> Meta? {
        guard let object = AgentHistoryJSON.object(data),
            AgentHistoryJSON.int(object["schemaVersion"]) == supportedSchemaVersion,
            let sessionID = AgentHistoryJSON.string(object["sessionId"]),
            sessionID == folderName,
            AgentHistoryResumeCommand.isSafeSessionID(sessionID),
            let updated = AgentHistoryJSON.int(object["updatedAtMs"]),
            let paths = AgentHistoryJSON.array(object["workspacePaths"]),
            let first = paths.first as? String, first.hasPrefix("/")
        else { return nil }
        let path = AgentHistoryPath.normalized(first)
        guard path.hasPrefix("/") else { return nil }
        let title = AgentHistoryJSON.string(object["title"]).map {
            AgentHistoryText.singleLine($0, limit: AgentHistoryEntryText.titleLimit)
        }
        return Meta(
            title: title.flatMap { $0.isEmpty ? nil : AgentHistoryJSON.native($0) },
            projectPath: AgentHistoryJSON.native(path),
            createdAt: AgentHistoryJSON.int(object["createdAtMs"]).map(date),
            updatedAt: date(updated))
    }

    private static func date(_ milliseconds: Int) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }

    // MARK: Transcripts

    /// The transcript file for each wanted id, searching at most
    /// `maximumProjectFolders` project folders, newest first. Symbolic links
    /// are never followed.
    private static func findTranscripts(ids: Set<String>, projectsDirectory: URL) throws
        -> [String: GrokTranscriptFile]
    {
        var found: [String: GrokTranscriptFile] = [:]
        guard !ids.isEmpty, let projects = try realFolders(in: projectsDirectory) else {
            return found
        }
        let manager = FileManager.default
        for project in projects.prefix(maximumProjectFolders) {
            try Task.checkCancellation()
            let container = project.url.appendingPathComponent(
                "agent-transcripts", isDirectory: true)
            guard let containerValues = try? container.resourceValues(forKeys: Set(folderKeys)),
                containerValues.isDirectory == true, containerValues.isSymbolicLink != true,
                let names = try? manager.contentsOfDirectory(
                    atPath: container.path)
            else { continue }
            for name in names.prefix(maximumTranscriptFolders)
            where ids.contains(name) && found[name] == nil {
                let folder = container.appendingPathComponent(name, isDirectory: true)
                guard let folderValues = try? folder.resourceValues(forKeys: Set(folderKeys)),
                    folderValues.isDirectory == true, folderValues.isSymbolicLink != true
                else { continue }
                let file = folder.appendingPathComponent("\(name).jsonl", isDirectory: false)
                guard let values = try? file.resourceValues(forKeys: Set(fileKeys)),
                    values.isRegularFile == true, values.isSymbolicLink != true
                else { continue }
                found[name] = GrokTranscriptFile(
                    url: file.standardizedFileURL, size: Int64(values.fileSize ?? 0),
                    modificationDate: values.contentModificationDate ?? .distantPast)
            }
            if found.count == ids.count { break }
        }
        return found
    }

    // MARK: Listing

    private struct Folder {
        let url: URL
        let modificationDate: Date
    }

    /// The visible, real (not symbolic link) folders of `directory`, newest
    /// first. `nil` when the folder cannot be listed.
    private static func realFolders(in directory: URL) throws -> [Folder]? {
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: folderKeys,
                options: [.skipsHiddenFiles])
        else { return nil }
        var folders: [Folder] = []
        for entry in entries {
            try Task.checkCancellation()
            guard let values = try? entry.resourceValues(forKeys: Set(folderKeys)),
                values.isDirectory == true, values.isSymbolicLink != true
            else { continue }
            folders.append(
                Folder(
                    url: entry.standardizedFileURL,
                    modificationDate: values.contentModificationDate ?? .distantPast))
        }
        return folders.sorted {
            if $0.modificationDate != $1.modificationDate {
                return $0.modificationDate > $1.modificationDate
            }
            return $0.url.path < $1.url.path
        }
    }
}
