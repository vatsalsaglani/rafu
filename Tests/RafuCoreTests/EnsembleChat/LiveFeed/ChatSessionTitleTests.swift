import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names are those of real session files.

@Suite("Ensemble Chat: the title of a session", .timeLimit(.minutes(1)))
struct ChatSessionTitleTests {
    private static let id = "0a1b2c3d-0000-4000-8000-000000000001"

    private final class Home {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-chat-title-\(UUID().uuidString)", directoryHint: .isDirectory)
        var file: URL { root.appending(path: "session.jsonl") }

        init() throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ lines: [String], to path: String = "session.jsonl") throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: url)
        }

        func append(_ line: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((line + "\n").utf8))
        }

        func title(_ program: ChatProgram, antigravity: URL? = nil) -> String? {
            ChatSessionTitle.read(
                ChatSessionRef(program: program, sessionID: id, fileURL: file),
                locations: AgentHistoryLocations(
                    claudeProjectsDirectory: root, codexHomeDirectory: root,
                    antigravityDirectory: antigravity, grokDirectory: root))?.text
        }
    }

    // MARK: Claude Code

    private static func generated(_ title: String) -> String {
        #"{"type":"ai-title","aiTitle":"\#(title)","sessionId":"\#(id)"}"#
    }
    private static func custom(_ title: String) -> String {
        #"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(id)"}"#
    }
    private static let filler = #"{"type":"system","subtype":"other"}"#

    @Test("Claude Code: the last title wins, and a title of the user wins over it")
    func claude() throws {
        let home = try Home()
        try home.write([Self.filler])
        #expect(home.title(.claudeCode) == nil)
        try home.write([Self.generated("Old"), Self.filler, Self.generated("New")])
        #expect(home.title(.claudeCode) == "New")
        try home.write([Self.custom("Mine"), Self.generated("New"), Self.custom(" ")])
        #expect(home.title(.claudeCode) == "Mine")
    }

    @Test("Claude Code: a title far from the end of a large file is not looked for")
    func largeFile() throws {
        let home = try Home()
        let many = Array(
            repeating: Self.filler, count: ChatSessionTitle.claudeTailBytes / Self.filler.count + 1)
        try home.write([Self.generated("Far")] + many)
        #expect(home.title(.claudeCode) == nil)
        try home.append(Self.generated("Near"))
        #expect(home.title(.claudeCode) == "Near")
    }

    @Test("Claude Code: the live feed gives each new title one time")
    func liveClaude() async throws {
        let home = try Home()
        try home.write([Self.generated("One"), Self.generated("One")])
        let source = ChatFileSource(
            session: ChatSessionRef(program: .claudeCode, sessionID: Self.id, fileURL: home.file),
            startOffset: 0)
        var updates = source.updates().makeAsyncIterator()
        func titles(_ update: ChatSourceUpdate?) -> [String?] {
            guard case .appended(let events) = update else { return [] }
            return events.map { if case .title(let title) = $0.kind { title.text } else { "?" } }
        }
        #expect(titles(await updates.next()) == ["One"])
        try home.append(Self.generated("Two"))
        #expect(titles(await updates.next()) == ["Two"])
        try home.append(Self.custom("Mine"))
        #expect(titles(await updates.next()) == ["Mine"])
    }

    @Test("A title is one clean and short line, and its description has no text")
    func cleaning() {
        let title = ChatSessionTitle(given: "  Fix\n\u{202E}the\u{0007} rail\u{2069} ")
        #expect(title.text == "Fix the rail")
        #expect(ChatSessionTitle(given: String(repeating: "a", count: 500)).text?.count == 120)
        #expect(ChatSessionTitle(given: "\n", fallback: "Next").text == "Next")
        #expect("\(title)" == "ChatSessionTitle")
        #expect(!String(reflecting: ChatEvent.Kind.title(title)).contains("rail"))
    }

    // MARK: Codex

    private static func user(_ text: String) -> String {
        #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"\#(text)"}]}}"#
    }
    private static func name(_ name: String, id: String = id) -> String {
        #"{"id":"\#(id)","thread_name":"\#(name)","updated_at":"2026-12-29T00:00:00Z"}"#
    }

    @Test("Codex: the last name in the index, else the first text of the user")
    func codex() throws {
        let home = try Home()
        // The first lines of a real file have about 200 KB.
        let start =
            #"{"type":"session_meta","payload":{"id":"\#(Self.id)","x":"\#(String(repeating: "x", count: 200_000))"}}"#
        try home.write([start, Self.user("<environment_context>x</environment_context>")])
        #expect(home.title(.codex) == nil)
        try home.write([
            start, Self.user("<environment_context>x</environment_context>"),
            Self.user("Check the rail"), Self.user("Second"),
        ])
        #expect(home.title(.codex) == "Check the rail")
        // The name that Rafu gives each thread it prepares.
        try home.write([Self.name("Rafu terminal")], to: "session_index.jsonl")
        #expect(home.title(.codex) == "Check the rail")
        try home.write(
            [Self.name("One"), Self.name("Two"), Self.name("Other", id: "x")],
            to: "session_index.jsonl")
        #expect(home.title(.codex) == "Two")
    }

    // MARK: Grok Build and Antigravity

    @Test("Grok Build: the title of its meta file")
    func grok() throws {
        let home = try Home()
        #expect(home.title(.grokBuild) == nil)
        for (title, expected) in [("", nil), ("Fix\\nthe rail", "Fix the rail")] {
            try home.write(
                [
                    #"{"schemaVersion":1,"sessionId":"\#(Self.id)","createdAtMs":1,"updatedAtMs":2,"title":"\#(title)","workspacePaths":["/work/a"]}"#
                ], to: "sessions/\(Self.id)/meta.json")
            #expect(home.title(.grokBuild) == expected)
        }
    }

    @Test("Antigravity: the title of this conversation, else its preview")
    func antigravity() throws {
        let home = try Home()
        for (title, preview, expected) in [
            ("Fix the rail", "x", "Fix the rail"), ("", "Write the docs", "Write the docs"),
            ("", "", nil),
        ] {
            let agy = try AntigravityFixtures.makeHome(
                rows: [
                    .init(id: "other", title: "Newer", modified: "2027-01-01 00:00:00+00:00"),
                    .init(id: Self.id, title: title, preview: preview),
                ], transcripts: [:])
            defer { agy.remove() }
            #expect(home.title(.antigravity, antigravity: agy.directory) == expected)
        }
        #expect(home.title(.antigravity) == nil)
    }
}
