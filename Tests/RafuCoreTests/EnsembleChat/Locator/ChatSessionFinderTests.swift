import Darwin
import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat session finder")
struct ChatSessionFinderTests {
    private static let first = "0f8fad5b-d9cb-469f-a165-70867728950e"
    private static let second = "7c9e6679-7425-40de-944b-e07fc1f90ae7"

    /// A made-up home folder, removed at the end.
    private final class Home {
        let folder: URL
        let locations: AgentHistoryLocations

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "chat-locator-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            locations = AgentHistoryLocations(
                claudeProjectsDirectory: folder.appending(path: "claude/projects"),
                codexHomeDirectory: folder.appending(path: "codex"),
                antigravityDirectory: folder.appending(path: "agy"),
                grokDirectory: folder.appending(path: "grok/agent-host"))
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        @discardableResult
        func write(_ path: String, _ text: String = "", age: TimeInterval = 0) throws -> URL {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            let date = Date(timeIntervalSince1970: 1_800_000_000 - age)
            try FileManager.default.setAttributes(
                [.modificationDate: date, .creationDate: date],
                ofItemAtPath: url.path(percentEncoded: false))
            return url
        }

        func find(
            _ program: ChatProgram, processes: [Int32] = [], id: String? = nil
        ) async -> ChatSessionLookup {
            await ChatSessionFinder(locations: locations)
                .find(program, agentProcessIDs: processes, sessionID: id)
        }
    }

    /// The session id and the file's path below the home folder.
    private static func found(_ lookup: ChatSessionLookup, in home: Home) -> [String]? {
        guard case .found(let session) = lookup else { return nil }
        let path = session.fileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let root = home.folder.resolvingSymlinksInPath().path(percentEncoded: false)
        // The path of a folder can end with a slash.
        let rest = path.dropFirst(root.count).drop { $0 == "/" }
        return [session.sessionID, "/" + rest]
    }

    // MARK: Grok Build

    @Test(
        "The newest of two entries of one process is current, for each form of the time",
        arguments: [
            (#""2026-12-23T07:00:00Z""#, #""2026-12-23T07:10:00Z""#),
            (#""2026-12-23T07:00:00Z""#, #""2026-12-23T07:00:00.123456789Z""#),
            (#""2026-12-23T07:00:00.9Z""#, #""2026-12-23T12:30:01.1+05:30""#),
            ("1798000000", "1798000001"),
        ])
    func grokNewestEntry(old: String, new: String) {
        let entry = { (pid: Int, id: String, time: String) in
            #"{"session_id":"\#(id)","pid":\#(pid),"cwd":"/x","opened_at":\#(time)}"#
        }
        let one = entry(42, Self.first, old)
        let two = entry(42, Self.second, new)
        for list in ["[\(one),\(two)]", "[\(two),\(one)]"] {
            let id = GrokSessionLocator.sessionID(in: Data(list.utf8), processID: 42)
            #expect(id == Self.second)
        }
        let list = Data("[\(entry(7, Self.second, new)),\(one)]".utf8)
        #expect(GrokSessionLocator.sessionID(in: list, processID: 42) == Self.first)
        #expect(GrokSessionLocator.sessionID(in: list, processID: 8) == nil)
    }

    @Test("Two entries with a time that Rafu cannot read give no session")
    func grokUnreadableTime() {
        let list = """
            [{"session_id":"a","pid":42,"opened_at":"soon"},{"session_id":"b","pid":42}]
            """
        #expect(GrokSessionLocator.sessionID(in: Data(list.utf8), processID: 42) == nil)
        #expect(GrokSessionLocator.sessionID(in: Data("{}".utf8), processID: 42) == nil)
        #expect(GrokSessionLocator.sessionID(in: Data("[{".utf8), processID: 42) == nil)
    }

    @Test("Grok Build: no list, then a session with no file, then the file")
    func grokFile() async throws {
        let home = try Home()
        #expect(await home.find(.grokBuild, processes: [42]) == .unknown)

        try home.write(
            "grok/active_sessions.json",
            #"[{"pid":42,"session_id":"\#(Self.first)","opened_at":"2026-12-23T07:00:00Z"}]"#)
        #expect(await home.find(.grokBuild, processes: [42]) == .fileMissing)
        #expect(await home.find(.grokBuild, processes: [41]) == .unknown)
        #expect(await home.find(.grokBuild) == .unknown)

        let path = "/grok/agent-host/projects/p/agent-transcripts/\(Self.first)/\(Self.first).jsonl"
        try home.write(path)
        // The nearest process can be a start script with no session.
        let result = await home.find(.grokBuild, processes: [41, 42])
        #expect(Self.found(result, in: home) == [Self.first, path])
        let locator = GrokSessionLocator(locations: home.locations)
        #expect(await locator.currentSession(agentProcessID: 42)?.sessionID == Self.first)
        #expect(await locator.currentSession(agentProcessID: 41) == nil)
    }

    // MARK: Antigravity

    @Test("The newest conversation that the process holds open is current")
    func antigravityNewest() async throws {
        let home = try Home()
        let old = try home.write("agy/conversations/\(Self.first).db", age: 60)
        let new = try home.write("agy/conversations/\(Self.second).db")
        try home.write("agy/conversations/not-open.db", age: -60)
        let resolve = { (url: URL) -> String in
            guard let path = realpath(url.path(percentEncoded: false), nil) else { return "" }
            defer { free(path) }
            return String(cString: path)
        }
        let paths = [resolve(new), resolve(new) + "-wal", resolve(old), "/dev/null"]
        let locator = AntigravitySessionLocator(
            locations: home.locations, openPaths: { $0 == 42 ? paths : nil })

        #expect(locator.lookup(agentProcessID: 42) == .fileMissing)
        for id in [Self.first, Self.second] {
            try home.write("agy/brain/\(id)/.system_generated/logs/transcript_full.jsonl")
        }
        let session = try #require(await locator.currentSession(agentProcessID: 42))
        #expect(
            Self.found(.found(session), in: home) == [
                Self.second,
                "/agy/brain/\(Self.second)/.system_generated/logs/transcript_full.jsonl",
            ])
        #expect(await locator.currentSession(agentProcessID: 41) == nil)
    }

    @Test("The open files come from the real process")
    func antigravityRealProcess() async throws {
        let home = try Home()
        let file = try home.write("agy/conversations/\(Self.first).db")
        try home.write("agy/brain/\(Self.first)/.system_generated/logs/transcript_full.jsonl")
        let handle = try FileHandle(forReadingFrom: file)
        let result = await home.find(.antigravity, processes: [getpid()])
        #expect(Self.found(result, in: home)?.first == Self.first)
        try handle.close()
        #expect(await home.find(.antigravity, processes: [getpid()]) == .unknown)
    }

    // MARK: Claude Code and Codex

    @Test("Claude Code: the file with the id of the hooks")
    func claudeCode() async throws {
        let home = try Home()
        try home.write("claude/projects/-a/\(Self.second).jsonl")
        #expect(await home.find(.claudeCode, id: Self.first) == .fileMissing)
        #expect(await home.find(.claudeCode, processes: [getpid()]) == .unknown)
        try home.write("claude/projects/-b/\(Self.first).jsonl")
        let result = await home.find(.claudeCode, id: Self.first)
        #expect(
            Self.found(result, in: home) == [Self.first, "/claude/projects/-b/\(Self.first).jsonl"])
    }

    @Test("Codex: the newest rollout file whose name ends with the thread id")
    func codex() async throws {
        let home = try Home()
        let day = "codex/sessions/2026/12"
        try home.write("\(day)/22/rollout-2026-12-22T10-00-00-\(Self.first).jsonl", age: 60)
        try home.write("\(day)/23/rollout-2026-12-23T10-00-00-\(Self.first).jsonl")
        try home.write("\(day)/23/rollout-2026-12-23T11-00-00-\(Self.second).jsonl", age: -60)
        try home.write("\(day)/23/note-\(Self.first).jsonl", age: -60)
        let result = await home.find(.codex, id: Self.first)
        #expect(
            Self.found(result, in: home) == [
                Self.first, "/\(day)/23/rollout-2026-12-23T10-00-00-\(Self.first).jsonl",
            ])
        #expect(await home.find(.codex, id: "00000000") == .fileMissing)
    }

    @Test("Codex: the file of a subagent is never the session of the agent")
    func codexSubagent() async throws {
        // The shape of a real file: the first line names the subagent, and the
        // second is a copy of the first line of the parent.
        let parent =
            #"{"type":"session_meta","payload":{"id":"\#(Self.first)","cwd":"/x","source":"cli"}}"#
        let child =
            #"{"type":"session_meta","payload":{"id":"\#(Self.second)","session_id":"\#(Self.first)","parent_thread_id":"\#(Self.first)","cwd":"/x","source":{"subagent":{"thread_spawn":{"parent_thread_id":"\#(Self.first)","depth":1,"agent_path":"/root/one"}}}}}"#
        let user =
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Go"}]}}"#
        let home = try Home()
        let day = "codex/sessions/2026/12/26"
        let own = "\(day)/rollout-2026-12-26T19-04-28-\(Self.first).jsonl"
        try home.write(own, [parent, user, ""].joined(separator: "\n"), age: 60)
        // Newer, and with the same folder.
        try home.write(
            "\(day)/rollout-2026-12-26T19-04-35-\(Self.second).jsonl",
            [child, parent, user, ""].joined(separator: "\n"))
        let result = await home.find(.codex, id: Self.first)
        #expect(Self.found(result, in: home) == [Self.first, "/" + own])
        let history = try await AgentHistoryScanner().scan(.init(locations: home.locations))
        #expect(history.index.sessions.map(\.key.sessionID) == [Self.first])
    }

    @Test("An id that would leave the folder, and a symbolic link, are refused")
    func unsafe() async throws {
        let home = try Home()
        let file = try home.write("claude/projects/-a/\(Self.first).jsonl")
        for id in ["", "..", "../-a/\(Self.first)", "-x", "a/b"] {
            #expect(await home.find(.claudeCode, id: id) == .unknown)
        }
        try FileManager.default.createSymbolicLink(
            at: file.deletingLastPathComponent().appending(path: "\(Self.second).jsonl"),
            withDestinationURL: file)
        #expect(await home.find(.claudeCode, id: Self.second) == .fileMissing)
    }

    // MARK: Processes and text

    @Test("This process is below its parent")
    func descendants() {
        #expect(ProcessDescendants.of(getppid(), limit: .max).contains(getpid()))
        #expect(ProcessDescendants.of(0) == [])
        #expect(ProcessDescendants.of(1) == [])
        #expect(ProcessDescendants.of(0x7FFF_FFF0) == [])
    }

    @Test("Comparable text is what a reader gives, also after a second pass")
    func comparableText() {
        #expect(ChatPeerText.comparable("  a b\n") == "a b")
        let long = " " + String(repeating: "é", count: 100_000)
        let once = ChatPeerText.comparable(long)
        #expect(once.utf8.count < long.utf8.count)
        #expect(
            once
                == ChatPeerFrame.message(
                    from: "@a", text: long, form: .prefixedUserLine
                ).text)
        #expect(ChatPeerText.comparable(once) == once)
    }
}
