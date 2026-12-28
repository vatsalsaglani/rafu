import Foundation
import Testing

@testable import RafuCore

// Synthetic Grok Build fixtures. Every value is invented; the shapes follow
// the keys of `meta.json` and the three line shapes of the transcript file
// seen with `grok` 2.0.13 (key names only). No test reads ~/.grok and no test
// starts `grok`.

enum GrokFixtures {
    static let topID = "bbbbbbbb-1111-4111-8111-111111111111"
    static let secondID = "bbbbbbbb-2222-4222-8222-222222222222"
    static let noTurnID = "bbbbbbbb-3333-4333-8333-333333333333"
    static let noFileID = "bbbbbbbb-4444-4444-8444-444444444444"
    static let emptyFileID = "bbbbbbbb-5555-4555-8555-555555555555"

    /// A folder laid out like `~/.grok/agent-host`.
    struct Home {
        let directory: URL

        var sessions: URL { directory.appendingPathComponent("sessions", isDirectory: true) }
        var projects: URL { directory.appendingPathComponent("projects", isDirectory: true) }

        func meta(_ id: String) -> URL {
            sessions.appendingPathComponent(id, isDirectory: true)
                .appendingPathComponent("meta.json", isDirectory: false)
        }

        func transcript(_ id: String, project: String = "work-alpha") -> URL {
            projects.appendingPathComponent(project, isDirectory: true)
                .appendingPathComponent("agent-transcripts", isDirectory: true)
                .appendingPathComponent(id, isDirectory: true)
                .appendingPathComponent("\(id).jsonl", isDirectory: false)
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        }
    }

    static func makeHome() throws -> Home {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-grok-\(UUID().uuidString)", isDirectory: true)
        let home = Home(directory: root.appendingPathComponent("agent-host", isDirectory: true))
        try FileManager.default.createDirectory(
            at: home.sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: home.projects, withIntermediateDirectories: true)
        return home
    }

    /// `meta.json` text. `nil` leaves a key out.
    static func metaText(
        id: String, schema: Int? = 1, updated: Int? = 1_796_646_783_106,
        created: Int? = 1_796_646_750_737, title: String? = "Fix the\nparser",
        paths: String? = #"["/work/alpha","/work/other"]"#, sessionID: String? = nil
    ) -> String {
        var fields: [String] = []
        if let schema { fields.append(#""schemaVersion":\#(schema)"#) }
        fields.append(#""sessionId":"\#(sessionID ?? id)""#)
        fields.append(#""origin":"host-native""#)
        if let created { fields.append(#""createdAtMs":\#(created)"#) }
        if let updated { fields.append(#""updatedAtMs":\#(updated)"#) }
        if let title {
            let escaped = title.replacingOccurrences(of: "\n", with: "\\n")
            fields.append(#""title":"\#(escaped)""#)
        }
        fields.append(#""isArchived":false"#)
        if let paths { fields.append(#""workspacePaths":\#(paths)"#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    static func writeMeta(_ home: Home, _ id: String, _ text: String) throws {
        try AgentHistoryFixtures.write(text, to: home.meta(id))
    }

    /// The standard set: two sessions with a transcript, one with a turn and
    /// no file, one with an empty file, and one with no turn at all.
    static func standardHome() throws -> Home {
        let home = try makeHome()
        try writeMeta(home, topID, metaText(id: topID))
        try writeMeta(
            home, secondID,
            metaText(
                id: secondID, updated: 1_796_646_000_000, title: "", paths: #"["/work/beta"]"#))
        try writeMeta(home, noFileID, metaText(id: noFileID, title: "No file yet"))
        try writeMeta(home, emptyFileID, metaText(id: emptyFileID, title: "Empty file"))
        try writeMeta(home, noTurnID, metaText(id: noTurnID, updated: nil, title: nil))
        try AgentHistoryFixtures.write(transcript, to: home.transcript(topID))
        try AgentHistoryFixtures.write(
            userLine("Write the docs"), to: home.transcript(secondID, project: "work-beta"))
        try AgentHistoryFixtures.write("", to: home.transcript(emptyFileID))
        return home
    }

    static func userLine(_ text: String) -> String {
        #"{"role":"user","message":{"content":[{"type":"text","text":"<timestamp>Monday, Jan 1, 2026, 9:00 AM (UTC+0:00)</timestamp>\n<user_query>\#(text)</user_query>"}]}}"#
            + "\n"
    }

    /// A prompt, a reply with a tool call, a reply with only a tool call, a
    /// bad line, an unknown role, and a closing reply.
    static let transcript =
        [
            #"{"role":"user","message":{"content":[{"type":"text","text":"<timestamp>Monday, Jan 1, 2026, 9:00 AM (UTC+0:00)</timestamp>\n<user_query>Please read @Sources/App.swift and fix it</user_query>"}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"text","text":"I will look at the file."},{"type":"tool_use","id":"t1","name":"Read","input":{"path":"/work/alpha/Sources/App.swift"}}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","id":"t2","name":"Shell","input":{"command":"swift build","description":"Build"}}]}}"#,
            "this line is not JSON",
            #"{"role":"system","message":{"content":[{"type":"text","text":"ignored"}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"text","text":"The build passes now."}]}}"#,
        ].joined(separator: "\n") + "\n"
}

private func locations(grok: URL?) -> AgentHistoryLocations {
    let missing = FileManager.default.temporaryDirectory
        .appendingPathComponent("rafu-missing-\(UUID().uuidString)")
    return AgentHistoryLocations(
        claudeProjectsDirectory: missing, codexHomeDirectory: missing, grokDirectory: grok)
}

private func metaEntry(_ text: String, id: String = GrokFixtures.topID) -> GrokHistoryIndex.Meta? {
    GrokHistoryIndex.parseMeta(Data(text.utf8), folderName: id)
}

// MARK: Locations

@Suite("Grok Build locations")
struct GrokHistoryLocationsTests {
    @Test("Hand-built locations never name a Grok folder; resolve follows GROK_HOME")
    func resolve() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let built = AgentHistoryLocations(claudeProjectsDirectory: url, codexHomeDirectory: url)
        #expect(built.grokDirectory == nil)
        #expect(built.grokSessionsDirectory == nil)
        #expect(built.grokProjectsDirectory == nil)
        let home = URL(fileURLWithPath: "/Users/me", isDirectory: true)
        let resolved = AgentHistoryLocations.resolve(environment: [:], homeDirectory: home)
        #expect(resolved.grokDirectory?.path == "/Users/me/.grok/agent-host")
        #expect(resolved.grokSessionsDirectory?.path == "/Users/me/.grok/agent-host/sessions")
        #expect(resolved.grokProjectsDirectory?.path == "/Users/me/.grok/agent-host/projects")
        let custom = AgentHistoryLocations.resolve(
            environment: ["GROK_HOME": "/opt/grok"], homeDirectory: home)
        #expect(custom.grokDirectory?.path == "/opt/grok/agent-host")
        // A relative GROK_HOME is ignored, as the hook file does.
        let relative = AgentHistoryLocations.resolve(
            environment: ["GROK_HOME": "grok"], homeDirectory: home)
        #expect(relative.grokDirectory?.path == "/Users/me/.grok/agent-host")
    }
}

// MARK: Index

@Suite("Grok Build history index")
struct GrokHistoryIndexTests {
    @Test("Sessions with a turn are listed; a session with no turn is not")
    func listsSessionsWithATurn() async throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        let result = try await AgentHistoryScanner().scan(
            .init(locations: locations(grok: home.directory)))
        #expect(result.grokFailure == nil)
        let ids = Set(result.index.sessions.map(\.key.sessionID))
        #expect(
            ids == [
                GrokFixtures.topID, GrokFixtures.secondID, GrokFixtures.noFileID,
                GrokFixtures.emptyFileID,
            ])
        #expect(result.index.sessions.allSatisfy { $0.provider == .grokBuild })

        let top = try #require(result.index.session(for: key(GrokFixtures.topID)))
        #expect(top.title == "Fix the parser")
        // The first of two workspace folders.
        #expect(top.projectPath == "/work/alpha")
        #expect(top.startedAt == Date(timeIntervalSince1970: 1_796_646_750.737))
        #expect(top.updatedAt == Date(timeIntervalSince1970: 1_796_646_783.106))
        #expect(top.gitBranch == nil)
        // Lines in the transcript file: the six, counted without parsing.
        #expect(top.messageCount == 6)
        #expect(!top.isMessageCountEstimated)
        #expect(
            top.fileURL.path.hasSuffix(
                "agent-transcripts/\(GrokFixtures.topID)/"
                    + "\(GrokFixtures.topID).jsonl"))

        let second = try #require(result.index.session(for: key(GrokFixtures.secondID)))
        #expect(second.title == "Untitled Session")
        #expect(second.projectPath == "/work/beta")
        #expect(second.fileURL.path.contains("/work-beta/"))
        #expect(result.index.projects.map(\.displayName).sorted() == ["alpha", "beta"])
    }

    @Test("A session with no transcript file points at its meta.json")
    func sessionWithoutTranscript() async throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        let result = try await AgentHistoryScanner().scan(
            .init(locations: locations(grok: home.directory)))
        let missing = try #require(result.index.session(for: key(GrokFixtures.noFileID)))
        #expect(missing.title == "No file yet")
        #expect(missing.fileURL.lastPathComponent == "meta.json")
        #expect(!GrokHistoryParser.hasTranscriptFile(missing.fileURL))
        #expect(missing.messageCount == 0)
        let empty = try #require(result.index.session(for: key(GrokFixtures.emptyFileID)))
        #expect(GrokHistoryParser.hasTranscriptFile(empty.fileURL))
        #expect(empty.messageCount == 0)
    }

    @Test("meta.json rules: schema, id, updatedAtMs, path, size")
    func metaRules() {
        let id = GrokFixtures.topID
        #expect(metaEntry(GrokFixtures.metaText(id: id)) != nil)
        // No updatedAtMs: a session with no turn.
        #expect(metaEntry(GrokFixtures.metaText(id: id, updated: nil)) == nil)
        // The id differs from the folder name.
        #expect(
            metaEntry(GrokFixtures.metaText(id: id, sessionID: GrokFixtures.secondID)) == nil)
        #expect(metaEntry(GrokFixtures.metaText(id: id), id: GrokFixtures.secondID) == nil)
        // Another schema version, or none.
        #expect(metaEntry(GrokFixtures.metaText(id: id, schema: 2)) == nil)
        #expect(metaEntry(GrokFixtures.metaText(id: id, schema: nil)) == nil)
        // A relative, an empty and a missing workspace path.
        #expect(metaEntry(GrokFixtures.metaText(id: id, paths: #"["work/alpha"]"#)) == nil)
        #expect(metaEntry(GrokFixtures.metaText(id: id, paths: "[]")) == nil)
        #expect(metaEntry(GrokFixtures.metaText(id: id, paths: nil)) == nil)
        // An unsafe id is refused even when it equals the folder name.
        #expect(
            GrokHistoryIndex.parseMeta(
                Data(GrokFixtures.metaText(id: "a b").utf8), folderName: "a b") == nil)
        // No title: the entry has none and the summary says Untitled Session.
        #expect(metaEntry(GrokFixtures.metaText(id: id, title: nil))?.title == nil)
        #expect(metaEntry(GrokFixtures.metaText(id: id, created: nil))?.createdAt == nil)
        #expect(metaEntry("not json") == nil)
        #expect(metaEntry("[]") == nil)
    }

    @Test("A meta.json of 65 KB is not read; 64 KB is")
    func metaSizeLimit() async throws {
        let home = try GrokFixtures.makeHome()
        defer { home.remove() }
        let base = GrokFixtures.metaText(id: GrokFixtures.topID, title: nil)
        func padded(to size: Int) -> String {
            let spaces = size - base.utf8.count
            return base + String(repeating: " ", count: spaces)
        }
        try GrokFixtures.writeMeta(home, GrokFixtures.topID, padded(to: 64 << 10))
        try GrokFixtures.writeMeta(
            home, GrokFixtures.secondID,
            padded(to: 65 << 10)
                .replacingOccurrences(of: GrokFixtures.topID, with: GrokFixtures.secondID))
        let result = try GrokHistoryIndex.read(
            sessionsDirectory: home.sessions, projectsDirectory: home.projects, limit: 100)
        #expect(result.entries.map(\.sessionID) == [GrokFixtures.topID])
    }

    @Test("The folder probe gives the folder that the meta of the session names")
    func folderProbe() async throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        func folder(_ id: String, grok: URL? = home.directory) async -> String? {
            await AgentHistoryFolderProbe.folder(
                .grokBuild, sessionID: id, fileURL: home.transcript(GrokFixtures.topID),
                locations: locations(grok: grok))
        }
        #expect(await folder(GrokFixtures.topID) == "/work/alpha")
        #expect(await folder(GrokFixtures.secondID) == "/work/beta")
        // No turn, so its meta has no `updatedAtMs`.
        #expect(await folder(GrokFixtures.noTurnID) == nil)
        #expect(await folder("../\(GrokFixtures.topID)") == nil)
        #expect(await folder("bbbbbbbb-9999-4999-8999-999999999999") == nil)
        #expect(await folder(GrokFixtures.topID, grok: nil) == nil)
        // A link is not a session folder.
        let link = "bbbbbbbb-6666-4666-8666-666666666666"
        try FileManager.default.createSymbolicLink(
            at: home.sessions.appendingPathComponent(link),
            withDestinationURL: home.meta(GrokFixtures.topID).deletingLastPathComponent())
        #expect(await folder(link) == nil)
    }

    @Test("A symbolic link session folder, meta.json or transcript is not followed")
    func symbolicLinks() throws {
        let home = try GrokFixtures.makeHome()
        defer { home.remove() }
        let elsewhere = home.directory.deletingLastPathComponent()
            .appendingPathComponent("elsewhere", isDirectory: true)
        // A real session folder elsewhere, linked in as a session folder.
        let realFolder = elsewhere.appendingPathComponent(GrokFixtures.topID, isDirectory: true)
        try AgentHistoryFixtures.write(
            GrokFixtures.metaText(id: GrokFixtures.topID),
            to: realFolder.appendingPathComponent("meta.json"))
        try FileManager.default.createSymbolicLink(
            at: home.sessions.appendingPathComponent(GrokFixtures.topID),
            withDestinationURL: realFolder)
        // A real folder whose meta.json is a link.
        let realMeta = elsewhere.appendingPathComponent("meta-copy.json")
        try AgentHistoryFixtures.write(
            GrokFixtures.metaText(id: GrokFixtures.secondID), to: realMeta)
        try FileManager.default.createDirectory(
            at: home.meta(GrokFixtures.secondID).deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: home.meta(GrokFixtures.secondID), withDestinationURL: realMeta)
        // A real session whose transcript is a link.
        try GrokFixtures.writeMeta(
            home, GrokFixtures.noFileID, GrokFixtures.metaText(id: GrokFixtures.noFileID))
        let realTranscript = elsewhere.appendingPathComponent("t.jsonl")
        try AgentHistoryFixtures.write(GrokFixtures.transcript, to: realTranscript)
        let link = home.transcript(GrokFixtures.noFileID)
        try FileManager.default.createDirectory(
            at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: realTranscript)

        let result = try GrokHistoryIndex.read(
            sessionsDirectory: home.sessions, projectsDirectory: home.projects, limit: 100)
        #expect(result.entries.map(\.sessionID) == [GrokFixtures.noFileID])
        #expect(result.entries.first?.transcript == nil)
    }

    @Test("The reader leaves the folder unchanged")
    func readerWritesNothing() throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        func listing() -> [String] {
            let paths =
                FileManager.default.enumerator(atPath: home.directory.path)?
                .allObjects as? [String]
            return (paths ?? []).sorted()
        }
        let before = listing()
        let bytes = try Data(contentsOf: home.meta(GrokFixtures.topID))
        _ = try GrokHistoryIndex.read(
            sessionsDirectory: home.sessions, projectsDirectory: home.projects, limit: 100)
        #expect(listing() == before)
        #expect(try Data(contentsOf: home.meta(GrokFixtures.topID)) == bytes)
    }

    @Test("The session limit keeps the newest folders")
    func sessionLimit() throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        let old = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes(
            [.modificationDate: old],
            ofItemAtPath: home.sessions.appendingPathComponent(GrokFixtures.topID).path)
        let result = try GrokHistoryIndex.read(
            sessionsDirectory: home.sessions, projectsDirectory: home.projects, limit: 3)
        // The limit counts session folders, the one with no turn included.
        #expect(result.entries.count <= 3)
        #expect(!result.entries.map(\.sessionID).contains(GrokFixtures.topID))
    }

    @Test("A transcript is found in any project folder, newest folder first")
    func transcriptSearch() throws {
        let home = try GrokFixtures.makeHome()
        defer { home.remove() }
        try GrokFixtures.writeMeta(
            home, GrokFixtures.topID, GrokFixtures.metaText(id: GrokFixtures.topID))
        // The project folder name is unrelated to the workspace path.
        try AgentHistoryFixtures.write(
            GrokFixtures.transcript, to: home.transcript(GrokFixtures.topID, project: "zz-any-name")
        )
        let result = try GrokHistoryIndex.read(
            sessionsDirectory: home.sessions, projectsDirectory: home.projects, limit: 10)
        #expect(result.entries.first?.transcript?.url.path.contains("/zz-any-name/") == true)
    }

    @Test("An absent folder is no error; Grok Build off or unnamed reads nothing")
    func absentAndOff() async throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-grok-missing-\(UUID().uuidString)")
        let absent = try await AgentHistoryScanner().scan(
            .init(locations: locations(grok: missing)))
        #expect(absent.index == .empty)
        #expect(absent.grokFailure == nil)

        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        let off = try await AgentHistoryScanner().scan(
            .init(locations: locations(grok: home.directory), includesGrokBuild: false))
        #expect(off.index == .empty)
        let unnamed = try await AgentHistoryScanner().scan(.init(locations: locations(grok: nil)))
        #expect(unnamed.index == .empty)

        // A file where the folder should be cannot be listed: a typed reason.
        let file = missing.appendingPathComponent("agent-host", isDirectory: true)
        try AgentHistoryFixtures.write("", to: file.appendingPathComponent("sessions"))
        defer { try? FileManager.default.removeItem(at: missing) }
        let broken = try GrokHistoryIndex.read(
            sessionsDirectory: file.appendingPathComponent("sessions"),
            projectsDirectory: file.appendingPathComponent("projects"), limit: 10)
        #expect(broken.failure == .missing)
        #expect(broken.entries.isEmpty)
    }

    @Test("A rescan reuses the line count until the transcript changes")
    func lineCountCache() async throws {
        let home = try GrokFixtures.standardHome()
        defer { home.remove() }
        let scanner = AgentHistoryScanner()
        let options = AgentHistoryScanner.Options(locations: locations(grok: home.directory))
        let first = try await scanner.scan(options)
        let second = try await scanner.scan(options)
        #expect(second.reusedFileCount == 3)
        #expect(second.index == first.index)
        try AgentHistoryFixtures.write(
            GrokFixtures.transcript + GrokFixtures.userLine("More"),
            to: home.transcript(GrokFixtures.topID))
        let third = try await scanner.scan(options)
        #expect(third.index.session(for: key(GrokFixtures.topID))?.messageCount == 7)
    }

    private func key(_ id: String) -> AgentHistorySessionKey {
        AgentHistorySessionKey(provider: .grokBuild, sessionID: id)
    }
}

// MARK: Transcript

@Suite("Grok Build transcript")
struct GrokTranscriptTests {
    private let key = AgentHistorySessionKey(
        provider: .grokBuild, sessionID: GrokFixtures.topID)

    @Test("The three line shapes map to items; a bad line and an unknown role are skipped")
    func lineShapes() throws {
        let url = try AgentHistoryFixtures.temporaryFile(GrokFixtures.transcript)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let transcript = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: .standard)
        #expect(transcript.skippedLineCount == 1)
        #expect(transcript.truncation == nil)
        #expect(transcript.notice == nil)
        let items = transcript.items
        #expect(items.map(\.kind) == [.message, .message, .toolCall, .toolCall, .message])
        #expect(items[0].role == .user)
        // Only the text inside <user_query>; no timestamp block.
        #expect(items[0].text == "Please read @Sources/App.swift and fix it")
        #expect(items[0].timestamp == nil)
        #expect(items[1].role == .assistant)
        #expect(items[1].text == "I will look at the file.")
        #expect(items[2].toolName == "Read")
        #expect(items[2].text == "/work/alpha/Sources/App.swift")
        #expect(items[2].detail?.contains("\"path\"") == true)
        #expect(items[3].toolName == "Shell")
        #expect(items[3].text == "swift build")
        #expect(items[4].text == "The build passes now.")
        #expect(transcript.conversationContains("passes now"))
        #expect(!transcript.conversationContains("invented"))
    }

    @Test("An empty file gives the no-transcript notice")
    func emptyFile() throws {
        let url = try AgentHistoryFixtures.temporaryFile("")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let transcript = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: .standard)
        #expect(transcript.items.isEmpty)
        #expect(transcript.notice == GrokHistoryParser.noTranscriptNotice)
        #expect(
            GrokHistoryParser.noTranscriptNotice
                == "Grok Build has no transcript on disk for this session. Resume it to read it.")
    }

    @Test("A session with no file opens without reading anything")
    func noFile() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-grok-none-\(UUID().uuidString)/meta.json")
        let transcript = try AgentTranscriptLoader.load(
            fileURL: missing, key: key, limits: .standard)
        #expect(transcript.items.isEmpty)
        #expect(transcript.notice == GrokHistoryParser.noTranscriptNotice)
    }

    @Test("The item limit and the byte limit stop the read")
    func limits() throws {
        let url = try AgentHistoryFixtures.temporaryFile(GrokFixtures.transcript)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var itemLimit = AgentTranscriptLimits.standard
        itemLimit.maximumItems = 2
        let short = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: itemLimit)
        #expect(short.items.count == 2)
        #expect(short.truncation == .itemLimit)

        var byteLimit = AgentTranscriptLimits.standard
        byteLimit.maximumBytes = 400
        let cut = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: byteLimit)
        #expect(cut.truncation == .byteLimit)
        #expect(cut.items.count < 5)
    }

    @Test("A user line with no query tag keeps typed text and drops added blocks")
    func userTextFallback() {
        #expect(GrokHistoryParser.userText("plain prompt") == "plain prompt")
        #expect(GrokHistoryParser.userText("<timestamp>x</timestamp>") == nil)
        #expect(
            GrokHistoryParser.userText("<timestamp>x</timestamp>\nplain prompt") == "plain prompt")
        #expect(GrokHistoryParser.userText("<user_query>  </user_query>") == nil)
        #expect(GrokHistoryParser.userText(42) == nil)
    }

    @Test("Text content as a plain string is tolerated")
    func stringContent() throws {
        let url = try AgentHistoryFixtures.temporaryFile(
            #"{"role":"assistant","message":{"content":"A plain reply"}}"# + "\n")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let transcript = try AgentTranscriptLoader.load(fileURL: url, key: key, limits: .standard)
        #expect(transcript.items.map(\.text) == ["A plain reply"])
    }

    @Test("Tool file paths come from path and file_path only")
    func toolPaths() throws {
        let entry = try #require(
            AgentHistoryJSON.object(
                Data(
                    #"{"role":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"path":"/a/b.txt","contents":"x"}},{"type":"tool_use","name":"Shell","input":{"command":"ls"}}]}}"#
                        .utf8)))
        #expect(GrokHistoryParser.toolFilePaths(entry) == ["/a/b.txt"])
    }

    @Test("Line count: a file, a file with no final line break, a cut file")
    func lineCount() throws {
        let url = try AgentHistoryFixtures.temporaryFile("a\nb\nc")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let whole = try GrokHistoryParser.lineCount(fileURL: url, size: 5)
        #expect(whole.count == 3)
        #expect(!whole.isEstimated)
        let cut = try GrokHistoryParser.lineCount(fileURL: url, size: 5, maximumBytes: 2)
        #expect(cut.isEstimated)
    }

    @Test("Hand-off source: prompts, replies and tools in order")
    func handoffSource() throws {
        let url = try AgentHistoryFixtures.temporaryFile(GrokFixtures.transcript)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let conversation = try AgentHandoffLoader.load(fileURL: url, provider: .grokBuild)
        #expect(conversation.provider == .grokBuild)
        #expect(conversation.skippedLineCount == 1)
        #expect(
            conversation.items.map(\.kind) == [
                .message, .message, .toolCall, .toolCall, .message,
            ])
        #expect(conversation.items.first?.text == "Please read @Sources/App.swift and fix it")
        #expect(conversation.items[2].attachmentPaths == ["/work/alpha/Sources/App.swift"])
        // A session with no transcript file has nothing to carry.
        let meta = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-grok-none-\(UUID().uuidString)/meta.json")
        #expect(
            try AgentHandoffLoader.load(fileURL: meta, provider: .grokBuild).items.isEmpty)
    }
}

// MARK: Resume, filter

@Suite("Grok Build resume and filter")
struct GrokResumeTests {
    @Test("Resume is grok --resume <id>; an unsafe id gives nil")
    func resumeVector() {
        let key = AgentHistorySessionKey(provider: .grokBuild, sessionID: GrokFixtures.topID)
        let arguments = AgentHistoryResumeCommand.arguments(for: key)
        #expect(arguments == ["grok", "--resume", GrokFixtures.topID])
        #expect(
            arguments.map(AgentHistoryResumeCommand.shellLine)
                == "grok --resume \(GrokFixtures.topID)")
        for bad in ["", "-x", "a/b", "a b", "a;b", "$(x)"] {
            #expect(
                AgentHistoryResumeCommand.arguments(
                    for: AgentHistorySessionKey(provider: .grokBuild, sessionID: bad)) == nil)
        }
    }

    @Test("Resume with options is not offered for Grok Build")
    func resumeWithOptions() {
        let key = AgentHistorySessionKey(provider: .grokBuild, sessionID: "abc-123")
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: nil, effort: nil, mode: nil)
                == ["grok", "--resume", "abc-123"])
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: "m", effort: nil, mode: nil)
                == nil)
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: nil, effort: "high", mode: nil)
                == nil)
        #expect(CanvasAgentConfigureAgent(historyProvider: .grokBuild) == nil)
    }

    @Test("The Grok Build filter keeps only its provider; it is no hand-off target")
    func filter() {
        let filter = AgentHistoryProviderFilter.grokBuild
        #expect(filter.title == "Grok Build")
        #expect(filter.includes(.grokBuild))
        #expect(!filter.includes(.antigravity))
        #expect(AgentHistoryProviderFilter.all.includes(.grokBuild))
        #expect(!AgentHistoryProviderFilter.codex.includes(.grokBuild))
        #expect(!AgentHistoryProvider.handoffTargets.contains(.grokBuild))
        #expect(
            AgentHandoffLaunch.arguments(
                target: .grokBuild, source: .codex, title: "T", handoffPath: "a/HANDOFF.md",
                imagePaths: []) == nil)
    }
}
