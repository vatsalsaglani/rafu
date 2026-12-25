import Foundation
import Testing

@testable import RafuCore

private typealias Fixtures = AntigravityFixtures

private func locations(antigravity: URL?) -> AgentHistoryLocations {
    let missing = FileManager.default.temporaryDirectory
        .appendingPathComponent("rafu-missing-\(UUID().uuidString)")
    return AgentHistoryLocations(
        claudeProjectsDirectory: missing, codexHomeDirectory: missing,
        antigravityDirectory: antigravity)
}

private func directoryListing(_ url: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
}

// MARK: Index

@Suite("Antigravity history index")
struct AntigravityHistoryIndexTests {
    @Test("Only top-level rows with steps and a transcript become summaries")
    func listsTopLevelRowsOnly() async throws {
        let home = try Fixtures.standardHome()
        defer { home.remove() }
        let result = try await AgentHistoryScanner().scan(
            .init(locations: locations(antigravity: home.directory)))
        #expect(result.antigravityFailure == nil)
        #expect(
            result.index.sessions.map(\.key.sessionID) == [Fixtures.topID, Fixtures.secondID])
        #expect(result.index.sessions.allSatisfy { $0.provider == .antigravity })

        let top = try #require(result.index.sessions.first)
        #expect(top.title == "Fix the parser")
        #expect(top.projectPath == "/work/alpha")
        #expect(top.messageCount == 3)
        #expect(top.isMessageCountEstimated)
        #expect(top.gitBranch == nil)
        #expect(top.startedAt == nil)
        #expect(top.fileURL.lastPathComponent == "transcript_full.jsonl")
        #expect(
            top.fileURL.path.hasSuffix(
                "brain/\(Fixtures.topID)/.system_generated/logs/transcript_full.jsonl"))
        let expected = try #require(AntigravityHistoryParser.date("2026-11-29T09:07:13.892428Z"))
        #expect(top.updatedAt == expected)

        let second = try #require(result.index.sessions.last)
        #expect(second.title == "Write the docs")
        // The first of two workspace folders, percent-decoded.
        #expect(second.projectPath == "/work/my app")
        #expect(result.index.projects.map(\.displayName) == ["alpha", "my app"])
    }

    @Test("The reader leaves the database bytes and folder unchanged")
    func readerWritesNothing() throws {
        let home = try Fixtures.standardHome()
        defer { home.remove() }
        let before = try directoryListing(home.directory)
        let bytes = try Data(contentsOf: home.database)
        let result = try AntigravityHistoryIndex.read(databaseURL: home.database, limit: 100)
        #expect(result.failure == nil)
        #expect(result.userVersion == 3)
        #expect(result.rows.count == 3)  // the no-transcript row is filtered later
        #expect(try directoryListing(home.directory) == before)
        #expect(!before.contains { $0.hasSuffix("-shm") || $0.hasSuffix("-wal") })
        #expect(try Data(contentsOf: home.database) == bytes)
    }

    @Test("The row limit is bound and newest rows come first")
    func rowLimit() throws {
        let home = try Fixtures.standardHome()
        defer { home.remove() }
        let result = try AntigravityHistoryIndex.read(databaseURL: home.database, limit: 1)
        #expect(result.rows.map(\.conversationID) == [Fixtures.topID])
    }

    @Test("A path with a space and a # opens")
    func unusualPathOpens() throws {
        let home = try Fixtures.standardHome(folderName: "agy #1 ?x=y%20")
        defer { home.remove() }
        let result = try AntigravityHistoryIndex.read(databaseURL: home.database, limit: 100)
        #expect(result.failure == nil)
        #expect(result.rows.count == 3)
        #expect(
            AntigravityHistoryIndex.immutableURI(forPath: "/a b/#c?d%e.db")
                == "file:/a%20b/%23c%3Fd%25e.db?immutable=1")
    }

    @Test("An absent file, a non-database and a missing table give a typed reason")
    func failuresAreTyped() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-agy-bad-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let absent = try AntigravityHistoryIndex.read(
            databaseURL: folder.appendingPathComponent("none.db"), limit: 10)
        #expect(absent.failure == .missing)

        let text = folder.appendingPathComponent("text.db")
        try Data("this is not a database, only invented text".utf8).write(to: text)
        let notDatabase = try AntigravityHistoryIndex.read(databaseURL: text, limit: 10)
        #expect(notDatabase.rows.isEmpty)
        #expect(notDatabase.failure == .unsupportedFormat || notDatabase.failure == .cannotOpen)

        let empty = folder.appendingPathComponent("empty.db")
        try Fixtures.createOtherDatabase(at: empty)
        let noTable = try AntigravityHistoryIndex.read(databaseURL: empty, limit: 10)
        #expect(noTable.rows.isEmpty)
        #expect(noTable.failure == .unsupportedFormat)
    }

    @Test("A broken Antigravity index leaves the other providers in the scan")
    func brokenIndexKeepsOtherProviders() async throws {
        let homes = try AgentHistoryFixtures.makeHomes()
        defer { homes.remove() }
        let agy = homes.root.appendingPathComponent("agy", isDirectory: true)
        try AgentHistoryFixtures.write(
            "not a database",
            to: agy.appendingPathComponent(
                "conversation_summaries.db"))
        let result = try await AgentHistoryScanner().scan(
            .init(
                locations: AgentHistoryLocations(
                    claudeProjectsDirectory: homes.locations.claudeProjects,
                    codexHomeDirectory: homes.locations.codexHome,
                    antigravityDirectory: agy)))
        #expect(result.antigravityFailure != nil)
        let providers = Set(result.index.sessions.map(\.provider))
        #expect(providers == [.claudeCode, .codex])
    }

    @Test("An absent Antigravity folder is no error")
    func absentFolder() async throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-agy-none-\(UUID().uuidString)")
        let result = try await AgentHistoryScanner().scan(
            .init(locations: locations(antigravity: missing)))
        #expect(result.index == .empty)
        #expect(result.antigravityFailure == nil)
    }

    @Test("With Antigravity turned off the index is not opened")
    func toggleOffReadsNothing() async throws {
        // A directory where the database should be: any open attempt would
        // report a failure.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-agy-off-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("conversation_summaries.db"),
            withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let off = try await AgentHistoryScanner().scan(
            .init(locations: locations(antigravity: folder), includesAntigravity: false))
        #expect(off.index == .empty)
        #expect(off.antigravityFailure == nil)

        let home = try Fixtures.standardHome()
        defer { home.remove() }
        let offWithRows = try await AgentHistoryScanner().scan(
            .init(locations: locations(antigravity: home.directory), includesAntigravity: false))
        #expect(offWithRows.index == .empty)
    }

    @Test("Hand-built locations never name an Antigravity folder")
    func defaultLocationsSkipAntigravity() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let built = AgentHistoryLocations(claudeProjectsDirectory: url, codexHomeDirectory: url)
        #expect(built.antigravityDirectory == nil)
        #expect(built.antigravitySummariesDatabase == nil)
        let resolved = AgentHistoryLocations.resolve(
            environment: [:], homeDirectory: URL(fileURLWithPath: "/Users/me", isDirectory: true))
        #expect(resolved.antigravityDirectory?.path == "/Users/me/.gemini/antigravity-cli")
        #expect(
            resolved.antigravitySummariesDatabase?.path
                == "/Users/me/.gemini/antigravity-cli/conversation_summaries.db")
        #expect(
            resolved.antigravityBrainDirectory?.path == "/Users/me/.gemini/antigravity-cli/brain")
    }
}

// MARK: Summary rules

@Suite("Antigravity summaries")
struct AntigravitySummaryTests {
    private let file = URL(fileURLWithPath: "/tmp/transcript_full.jsonl")

    private func summary(_ row: AntigravityFixtures.Row) -> AgentHistorySessionSummary? {
        AntigravityHistoryParser.summary(
            row: AntigravityHistoryRow(
                conversationID: row.id, title: row.title, preview: row.preview,
                stepCount: row.steps, lastModifiedTime: row.modified, workspaceURIs: row.uris),
            fileURL: file, size: 10, modificationDate: Date(timeIntervalSince1970: 0))
    }

    @Test("Title falls back to the preview, then to Untitled Session")
    func titleFallback() {
        #expect(summary(.init(id: "a1", title: "T", preview: "P"))?.title == "T")
        #expect(summary(.init(id: "a1", title: "  ", preview: "P\nQ"))?.title == "P Q")
        #expect(summary(.init(id: "a1"))?.title == "Untitled Session")
    }

    @Test("An unsafe id or zero steps gives no summary")
    func unsafeRows() {
        #expect(summary(.init(id: "a/b")) == nil)
        #expect(summary(.init(id: "-rf")) == nil)
        #expect(summary(.init(id: "a b")) == nil)
        #expect(summary(.init(id: "..")) == nil)
        #expect(summary(.init(id: ".")) == nil)
        #expect(summary(.init(id: "ok", steps: 0)) == nil)
    }

    @Test("Workspace URIs: none, one, two, not file, encoded")
    func workspaceURIs() {
        #expect(AntigravityHistoryParser.projectPath(workspaceURIs: "[]") == nil)
        for (uris, path) in [
            (#"["file:///work/a"]"#, "/work/a"), (#"["file:///work/a","file:///work/b"]"#, nil),
            ("[]", nil), ("not json", nil),
        ] as [(String, String?)] {
            #expect(AntigravityHistoryParser.onlyProjectPath(workspaceURIs: uris) == path)
        }
        #expect(AntigravityHistoryParser.projectPath(workspaceURIs: "") == nil)
        #expect(AntigravityHistoryParser.projectPath(workspaceURIs: "not json") == nil)
        #expect(
            AntigravityHistoryParser.projectPath(workspaceURIs: #"["file:///work/a/"]"#)
                == "/work/a")
        #expect(
            AntigravityHistoryParser.projectPath(
                workspaceURIs: #"["file:///work/a","file:///work/b"]"#) == "/work/a")
        #expect(
            AntigravityHistoryParser.projectPath(
                workspaceURIs: #"["https://example.com/x","file:///work/b%20c"]"#)
                == "/work/b c")
        #expect(
            AntigravityHistoryParser.projectPath(workspaceURIs: #"["file://server/share"]"#)
                == nil)
        let missing = summary(.init(id: "a1", uris: "[]"))
        #expect(missing?.projectPath == nil)
    }

    @Test("Time text: space or T, 0 to 9 fraction digits, Z or an offset")
    func timeParser() throws {
        let base = try #require(AntigravityHistoryParser.date("2026-11-29T09:07:13Z"))
        #expect(AntigravityHistoryParser.date("2026-11-29 09:07:13+00:00") == base)
        #expect(AntigravityHistoryParser.date("2026-11-29 11:07:13+02:00") == base)
        #expect(AntigravityHistoryParser.date("2026-11-29 04:07:13-05:00") == base)
        let five = try #require(AntigravityHistoryParser.date("2026-11-29 09:07:13.89242+00:00"))
        #expect(abs(five.timeIntervalSince(base) - 0.89242) < 0.000_01)
        let six = try #require(AntigravityHistoryParser.date("2026-11-29 09:07:13.892428+00:00"))
        #expect(abs(six.timeIntervalSince(base) - 0.892428) < 0.000_01)
        #expect(base.timeIntervalSince1970 == 1_795_943_233)
        for bad in [
            "", "yesterday", "2026-11-29", "2026-11-29 09:07:13", "2026-13-01 00:00:00Z",
            "2026-02-30 00:00:00Z", "2026-11-29 09:07:13.+00:00", "2026-11-29 09:07:13Zjunk",
            "2026-11-29 09:07:13.1234567890Z",
        ] {
            #expect(AntigravityHistoryParser.date(bad) == nil, "\(bad)")
        }
        // A bad time sorts by the file date.
        let row = summary(.init(id: "a1", modified: "garbage"))
        #expect(row?.updatedAt == nil)
        #expect(row?.activityDate == Date(timeIntervalSince1970: 0))
    }

    @Test("A transcript path that is a symbolic link gives no summary")
    func symlinkTranscriptIsRefused() async throws {
        let home = try AntigravityFixtures.makeHome(
            rows: [.init(id: AntigravityFixtures.topID, title: "Linked")], transcripts: [:])
        defer { home.remove() }
        let real = home.directory.appendingPathComponent("elsewhere.jsonl")
        try AgentHistoryFixtures.write(AntigravityFixtures.transcript, to: real)
        let link = home.transcript(AntigravityFixtures.topID)
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let result = try await AgentHistoryScanner().scan(
            .init(locations: locations(antigravity: home.directory)))
        #expect(result.index.sessions.isEmpty)
    }
}

// MARK: Transcript

@Suite("Antigravity transcript")
struct AntigravityTranscriptTests {
    private let key = AgentHistorySessionKey(provider: .antigravity, sessionID: "a1")

    @Test("Each step type maps to its items; system and unknown steps are skipped")
    func stepTypes() throws {
        let url = try AgentHistoryFixtures.temporaryFile(AntigravityFixtures.transcript)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let transcript = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: .standard)
        #expect(transcript.skippedLineCount == 1)
        #expect(transcript.truncation == nil)
        let items = transcript.items
        #expect(
            items.map(\.kind) == [
                .message, .thinking, .toolCall, .toolCall, .toolResult, .toolResult, .message,
            ])
        #expect(items[0].role == .user)
        // Only the text inside <USER_REQUEST>; no metadata block.
        #expect(items[0].text == "Please read @Sources/App.swift and fix it")
        #expect(items[0].timestamp == AntigravityHistoryParser.date("2026-11-29T09:00:00Z"))
        #expect(items[1].text == "Look at the file first.")
        // Object args and string args both work; PascalCase keys preview.
        #expect(items[2].toolName == "read_file")
        #expect(items[2].text == "/work/alpha/Sources/App.swift")
        #expect(items[2].detail?.contains("\"Path\"") == true)
        #expect(items[3].toolName == "run_command")
        #expect(items[3].text == "swift build")
        // Results take the call names in order.
        #expect(items[4].toolName == "read_file")
        #expect(items[4].text == "struct App {}")
        #expect(!items[4].isError)
        #expect(items[5].toolName == "run_command")
        #expect(items[5].isError)
        #expect(items[5].detail == "build failed")
        #expect(items[6].role == .assistant)
        #expect(items[6].text == "The build passes now.")
        #expect(transcript.conversationContains("passes now"))
        #expect(!transcript.conversationContains("invented"))
    }

    @Test("The item limit and the byte limit stop the read")
    func limits() throws {
        let url = try AgentHistoryFixtures.temporaryFile(AntigravityFixtures.transcript)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var itemLimit = AgentTranscriptLimits.standard
        itemLimit.maximumItems = 2
        let short = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: itemLimit)
        #expect(short.items.count == 2)
        #expect(short.truncation == .itemLimit)

        var byteLimit = AgentTranscriptLimits.standard
        byteLimit.maximumBytes = 600
        let cut = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: byteLimit)
        #expect(cut.truncation == .byteLimit)
        #expect(cut.items.count < 7)
    }

    @Test("A user step with no request tag keeps typed text and drops added blocks")
    func userTextFallback() {
        #expect(AntigravityHistoryParser.userText("plain prompt") == "plain prompt")
        #expect(
            AntigravityHistoryParser.userText("<ADDITIONAL_METADATA>x</ADDITIONAL_METADATA>") == nil
        )
        #expect(AntigravityHistoryParser.userText("<USER_REQUEST>  </USER_REQUEST>") == nil)
        #expect(AntigravityHistoryParser.userText(42) == nil)
    }
}

// MARK: Resume, filter

@Suite("Antigravity resume and filter")
struct AntigravityResumeTests {
    @Test("Resume is agy --conversation=<id>, as one unquoted argument")
    func resumeVector() {
        let key = AgentHistorySessionKey(provider: .antigravity, sessionID: "abc-123")
        let arguments = AgentHistoryResumeCommand.arguments(for: key)
        #expect(arguments == ["agy", "--conversation=abc-123"])
        #expect(
            arguments.map(AgentHistoryResumeCommand.shellLine) == "agy --conversation=abc-123")
        for bad in ["", "-x", "a/b", "a b", "a;b", "$(x)"] {
            #expect(
                AgentHistoryResumeCommand.arguments(
                    for: AgentHistorySessionKey(provider: .antigravity, sessionID: bad)) == nil)
        }
    }

    @Test("Resume with model and effort flags for Antigravity; a mode fails closed")
    func resumeWithFlags() {
        let agy = AgentHistorySessionKey(provider: .antigravity, sessionID: "abc-123")
        #expect(
            AgentHistoryResumeCommand.arguments(for: agy, model: nil, effort: nil, mode: nil)
                == ["agy", "--conversation=abc-123"])
        #expect(
            AgentHistoryResumeCommand.arguments(for: agy, model: "m", effort: nil, mode: nil)
                == ["agy", "--conversation=abc-123", "--model", "m"])
        #expect(
            AgentHistoryResumeCommand.arguments(for: agy, model: nil, effort: "high", mode: nil)
                == ["agy", "--conversation=abc-123", "--effort", "high"])
        #expect(
            AgentHistoryResumeCommand.arguments(for: agy, model: nil, effort: nil, mode: "plan")
                == nil)
        let claude = AgentHistorySessionKey(provider: .claudeCode, sessionID: "abc-123")
        #expect(
            AgentHistoryResumeCommand.arguments(for: claude, model: nil, effort: nil, mode: nil)
                == ["claude", "--resume", "abc-123"])
        let codex = AgentHistorySessionKey(provider: .codex, sessionID: "abc_123")
        #expect(
            AgentHistoryResumeCommand.arguments(for: codex, model: nil, effort: nil, mode: nil)
                == ["codex", "resume", "abc_123"])
    }

    @Test("The Antigravity filter keeps only its provider")
    func filter() {
        let filter = AgentHistoryProviderFilter.antigravity
        #expect(filter.title == "Antigravity")
        #expect(filter.includes(.antigravity))
        #expect(!filter.includes(.claudeCode))
        #expect(!filter.includes(.codex))
        #expect(AgentHistoryProviderFilter.all.includes(.antigravity))
        #expect(!AgentHistoryProviderFilter.codex.includes(.antigravity))
        #expect(AgentHistoryProvider.antigravity.displayName == "Antigravity")
        #expect(AgentHistoryProvider.antigravity.rawValue == "antigravity")
        #expect(
            AgentHistoryProvider.allCases == [.claudeCode, .codex, .antigravity, .grokBuild])
        #expect(AgentHistoryProvider.handoffTargets == [.claudeCode, .codex, .antigravity])
    }
}
