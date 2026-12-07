import Foundation

/// Finds transcript files and keeps their summaries in memory, keyed by path
/// and validated by (modification date, size). A rescan re-reads only new or
/// changed files. All work runs on this actor, never on the main actor, and
/// stops at the caller's cancellation.
public actor AgentHistoryScanner {
    public struct Options: Equatable, Sendable {
        public var locations: AgentHistoryLocations
        public var includesClaudeCode: Bool
        public var includesCodex: Bool
        /// Reads the Antigravity index when `locations` names its folder.
        public var includesAntigravity: Bool
        /// Reads Grok Build's `meta.json` files when `locations` names its
        /// folder.
        public var includesGrokBuild: Bool
        /// The newest files (Antigravity: index rows, Grok Build: session
        /// folders) kept per provider.
        public var maximumFilesPerProvider: Int

        public init(
            locations: AgentHistoryLocations, includesClaudeCode: Bool = true,
            includesCodex: Bool = true, includesAntigravity: Bool = true,
            includesGrokBuild: Bool = true, maximumFilesPerProvider: Int = 5_000
        ) {
            self.locations = locations
            self.includesClaudeCode = includesClaudeCode
            self.includesCodex = includesCodex
            self.includesAntigravity = includesAntigravity
            self.includesGrokBuild = includesGrokBuild
            self.maximumFilesPerProvider = maximumFilesPerProvider
        }
    }

    public struct ScanResult: Equatable, Sendable {
        public let index: AgentHistoryIndex
        /// Files whose cached summary was reused.
        public let reusedFileCount: Int
        /// Files read in this scan (Antigravity: index rows mapped).
        public let parsedFileCount: Int
        /// Why the Antigravity index gave no rows in this scan, if it failed.
        /// `nil` when it was read, absent, or not read at all. Diagnostics
        /// only; never shown with a path or a title.
        let antigravityFailure: AntigravityHistoryIndex.Failure?
        /// The same for the Grok Build session folder. An absent folder is
        /// not a failure.
        let grokFailure: GrokHistoryIndex.Failure?

        init(
            index: AgentHistoryIndex, reusedFileCount: Int, parsedFileCount: Int,
            antigravityFailure: AntigravityHistoryIndex.Failure? = nil,
            grokFailure: GrokHistoryIndex.Failure? = nil
        ) {
            self.index = index
            self.reusedFileCount = reusedFileCount
            self.parsedFileCount = parsedFileCount
            self.antigravityFailure = antigravityFailure
            self.grokFailure = grokFailure
        }
    }

    struct FileStamp: Equatable, Sendable {
        let modificationDate: Date
        let size: Int64
    }

    private struct CacheEntry {
        let stamp: FileStamp
        let summary: AgentHistorySessionSummary?
    }

    private struct DiscoveredFile {
        let url: URL
        let stamp: FileStamp
    }

    private var cache: [String: CacheEntry] = [:]
    private var codexTitles: (stamp: FileStamp, titles: [String: String])?
    /// Grok Build line counts, by transcript path, valid for one stamp.
    private var grokLineCounts: [String: (stamp: FileStamp, count: Int, isEstimated: Bool)] = [:]

    public init() {}

    public func scan(_ options: Options) throws -> ScanResult {
        var summaries: [AgentHistorySessionSummary] = []
        var seen: Set<String> = []
        var reused = 0
        var parsed = 0
        let providers: [(AgentHistoryProvider, Bool)] = [
            (.claudeCode, options.includesClaudeCode), (.codex, options.includesCodex),
        ]
        for (provider, isIncluded) in providers where isIncluded {
            let files = try discover(provider, options: options)
            for file in files {
                try Task.checkCancellation()
                seen.insert(file.url.path)
                let summary: AgentHistorySessionSummary?
                if let cached = cache[file.url.path], cached.stamp == file.stamp {
                    summary = cached.summary
                    reused += 1
                } else {
                    // One pool per file: the sampled lines and their parsed
                    // trees are freed here, not when the whole scan ends.
                    summary = withAutoreleasePool {
                        Self.summarize(file, provider: provider)
                    }
                    cache[file.url.path] = CacheEntry(stamp: file.stamp, summary: summary)
                    parsed += 1
                }
                if let summary { summaries.append(summary) }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        var antigravityFailure: AntigravityHistoryIndex.Failure?
        if options.includesAntigravity {
            let found = try Self.antigravitySummaries(options)
            summaries += found.summaries
            parsed += found.summaries.count
            antigravityFailure = found.failure
        }
        var grokFailure: GrokHistoryIndex.Failure?
        if options.includesGrokBuild {
            let found = try grokSummaries(options)
            summaries += found.summaries
            reused += found.reused
            parsed += found.parsed
            grokFailure = found.failure
        }
        if options.includesCodex {
            let titles = try loadCodexTitles(options.locations.codexSessionIndexFile)
            if !titles.isEmpty {
                summaries = summaries.map { summary in
                    guard summary.provider == .codex,
                        let title = titles[summary.key.sessionID]
                    else { return summary }
                    return summary.withTitle(title)
                }
            }
        }
        return ScanResult(
            index: AgentHistoryIndex(sessions: Self.uniqued(summaries)),
            reusedFileCount: reused, parsedFileCount: parsed,
            antigravityFailure: antigravityFailure, grokFailure: grokFailure)
    }

    /// Drops every cached summary (for example when a folder setting changes).
    public func reset() {
        cache = [:]
        codexTitles = nil
        grokLineCounts = [:]
    }

    // MARK: Discovery

    private func discover(_ provider: AgentHistoryProvider, options: Options) throws
        -> [DiscoveredFile]
    {
        let files: [DiscoveredFile]
        switch provider {
        case .claudeCode:
            files = try Self.claudeFiles(in: options.locations.claudeProjectsDirectory)
        case .codex:
            files = try Self.codexFiles(in: options.locations.codexSessionsDirectory)
        case .antigravity:
            // Read from the index in `antigravitySummaries`, not by files.
            files = []
        case .grokBuild:
            // Read from `meta.json` files in `grokSummaries`, not by files.
            files = []
        }
        guard files.count > options.maximumFilesPerProvider else { return files }
        return Array(
            files.sorted { $0.stamp.modificationDate > $1.stamp.modificationDate }
                .prefix(options.maximumFilesPerProvider))
    }

    private static let fileKeys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey,
        .contentModificationDateKey,
    ]

    /// `projects/<folder>/<id>.jsonl`, one level deep. Subagent transcripts
    /// in deeper folders belong to their parent session and are skipped.
    private static func claudeFiles(in projects: URL) throws -> [DiscoveredFile] {
        let manager = FileManager.default
        guard
            let folders = try? manager.contentsOfDirectory(
                at: projects, includingPropertiesForKeys: fileKeys, options: [.skipsHiddenFiles])
        else { return [] }
        var result: [DiscoveredFile] = []
        for folder in folders {
            try Task.checkCancellation()
            guard let values = try? folder.resourceValues(forKeys: Set(fileKeys)),
                values.isDirectory == true, values.isSymbolicLink != true,
                let entries = try? manager.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: fileKeys,
                    options: [.skipsHiddenFiles])
            else { continue }
            for entry in entries where entry.pathExtension == "jsonl" {
                if let file = discovered(entry) { result.append(file) }
            }
        }
        return result
    }

    /// `sessions/YYYY/MM/DD/rollout-*.jsonl`.
    private static func codexFiles(in sessions: URL) throws -> [DiscoveredFile] {
        guard
            let enumerator = FileManager.default.enumerator(
                at: sessions, includingPropertiesForKeys: fileKeys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var result: [DiscoveredFile] = []
        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            // Rollouts sit at level 4 (`YYYY/MM/DD/rollout-*.jsonl`). Do not
            // descend below it, but call `skipDescendants()` only for a real
            // directory just yielded: for a file or symlink the call applies
            // to the next directory instead and hides its whole subtree.
            if enumerator.level >= 4,
                (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            {
                enumerator.skipDescendants()
                continue
            }
            if enumerator.level > 4 { continue }
            let name = url.lastPathComponent
            guard name.hasPrefix("rollout-"), url.pathExtension == "jsonl" else { continue }
            if let file = discovered(url) { result.append(file) }
        }
        return result
    }

    /// One index read for each scan. A row needs a transcript file that is a
    /// regular file (not a symbolic link); rows without one (for example
    /// runs that made no steps) are not listed.
    private static func antigravitySummaries(_ options: Options) throws -> (
        summaries: [AgentHistorySessionSummary], failure: AntigravityHistoryIndex.Failure?
    ) {
        guard let database = options.locations.antigravitySummariesDatabase,
            let brain = options.locations.antigravityBrainDirectory
        else { return ([], nil) }
        let result = try AntigravityHistoryIndex.read(
            databaseURL: database, limit: options.maximumFilesPerProvider)
        var summaries: [AgentHistorySessionSummary] = []
        for row in result.rows {
            try Task.checkCancellation()
            guard AntigravityHistoryParser.isUsableID(row.conversationID),
                let file = discovered(
                    AntigravityHistoryParser.transcriptURL(
                        brainDirectory: brain, conversationID: row.conversationID)),
                let summary = AntigravityHistoryParser.summary(
                    row: row, fileURL: file.url, size: file.stamp.size,
                    modificationDate: file.stamp.modificationDate)
            else { continue }
            summaries.append(summary)
        }
        // An absent folder is not a failure: Antigravity is not installed.
        let failure = result.failure == .missing ? nil : result.failure
        return (summaries, failure)
    }

    /// One folder listing for each scan, and one `meta.json` read for each
    /// session. The line count of a transcript is read again only when the
    /// file changed. A session with no transcript file is listed too.
    private func grokSummaries(_ options: Options) throws -> (
        summaries: [AgentHistorySessionSummary], reused: Int, parsed: Int,
        failure: GrokHistoryIndex.Failure?
    ) {
        guard let sessions = options.locations.grokSessionsDirectory,
            let projects = options.locations.grokProjectsDirectory
        else { return ([], 0, 0, nil) }
        let result = try GrokHistoryIndex.read(
            sessionsDirectory: sessions, projectsDirectory: projects,
            limit: options.maximumFilesPerProvider)
        var summaries: [AgentHistorySessionSummary] = []
        var seen: Set<String> = []
        var reused = 0
        var parsed = 0
        for entry in result.entries {
            try Task.checkCancellation()
            var count: Int?
            var isEstimated = false
            if let file = entry.transcript {
                let path = file.url.path
                let stamp = FileStamp(modificationDate: file.modificationDate, size: file.size)
                seen.insert(path)
                if let cached = grokLineCounts[path], cached.stamp == stamp {
                    count = cached.count
                    isEstimated = cached.isEstimated
                    reused += 1
                } else {
                    let counted = try? GrokHistoryParser.lineCount(
                        fileURL: file.url, size: file.size)
                    count = counted?.count
                    isEstimated = counted?.isEstimated ?? false
                    if let counted {
                        grokLineCounts[path] = (stamp, counted.count, counted.isEstimated)
                    }
                    parsed += 1
                }
            } else {
                parsed += 1
            }
            summaries.append(
                GrokHistoryParser.summary(
                    entry: entry, messageCount: count, isMessageCountEstimated: isEstimated))
        }
        grokLineCounts = grokLineCounts.filter { seen.contains($0.key) }
        // An absent folder is not a failure: Grok Build is not installed.
        let failure = result.failure == .missing ? nil : result.failure
        return (summaries, reused, parsed, failure)
    }

    private static func discovered(_ url: URL) -> DiscoveredFile? {
        guard let values = try? url.resourceValues(forKeys: Set(fileKeys)),
            values.isRegularFile == true, values.isSymbolicLink != true
        else { return nil }
        let stamp = FileStamp(
            modificationDate: values.contentModificationDate ?? .distantPast,
            size: Int64(values.fileSize ?? 0))
        return DiscoveredFile(url: url.standardizedFileURL, stamp: stamp)
    }

    // MARK: Parsing

    private static func summarize(_ file: DiscoveredFile, provider: AgentHistoryProvider)
        -> AgentHistorySessionSummary?
    {
        guard file.stamp.size > 0 else { return nil }
        switch provider {
        case .claudeCode:
            return try? ClaudeCodeHistoryParser.summary(
                fileURL: file.url, size: file.stamp.size,
                modificationDate: file.stamp.modificationDate)
        case .codex:
            return try? CodexHistoryParser.summary(
                fileURL: file.url, size: file.stamp.size,
                modificationDate: file.stamp.modificationDate)
        case .antigravity, .grokBuild:
            return nil
        }
    }

    private func loadCodexTitles(_ index: URL) throws -> [String: String] {
        guard let file = Self.discovered(index) else {
            codexTitles = nil
            return [:]
        }
        if let codexTitles, codexTitles.stamp == file.stamp { return codexTitles.titles }
        try Task.checkCancellation()
        let titles = (try? CodexSessionIndex.load(index: index)) ?? [:]
        codexTitles = (file.stamp, titles)
        return titles
    }

    /// One row per session key. A resumed Codex thread can write a second
    /// rollout with the same id; the newest file wins.
    private static func uniqued(_ summaries: [AgentHistorySessionSummary])
        -> [AgentHistorySessionSummary]
    {
        var newest: [AgentHistorySessionKey: AgentHistorySessionSummary] = [:]
        for summary in summaries {
            if let existing = newest[summary.key],
                existing.modificationDate >= summary.modificationDate
            {
                continue
            }
            newest[summary.key] = summary
        }
        return Array(newest.values)
    }
}

/// The on-demand message-text search. It opens each transcript with the
/// smaller `AgentTranscriptLimits.search` bounds and checks prompts and
/// replies only (not tool output or reasoning).
public enum AgentHistoryMessageSearch {
    @concurrent
    public static func sessions(
        matching query: String, in sessions: [AgentHistorySessionSummary],
        limits: AgentTranscriptLimits = .search
    ) async throws -> Set<AgentHistorySessionKey> {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var matches: Set<AgentHistorySessionKey> = []
        for session in sessions {
            try Task.checkCancellation()
            // One pool per session: a transcript read parses up to the
            // search byte limit, and that must not pile up across sessions.
            let isMatch = withAutoreleasePool {
                guard
                    let transcript = try? AgentTranscriptLoader.load(
                        fileURL: session.fileURL, key: session.key, limits: limits)
                else { return false }
                return transcript.conversationContains(needle)
            }
            if isMatch { matches.insert(session.key) }
        }
        return matches
    }
}
