import Foundation
import Testing

@testable import RafuCore

@Suite("The last reply in a session file")
struct ChatLastReplyTests {
    private func read(_ program: ChatProgram, _ lines: [String], windows: [Int]? = nil) throws
        -> ChatLastReply.Lookup
    {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "rafu-last-reply-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        return ChatLastReply.read(
            ChatSessionRef(program: program, sessionID: "s", fileURL: file),
            windows: windows ?? ChatLastReply.windows)
    }

    private func grok(_ text: String, role: String = "assistant") -> String {
        #"{"role":"\#(role)","message":{"content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    @Test("The last reply, and not a later line of the user")
    func last() throws {
        let lookup = try read(
            .grokBuild,
            [
                grok("one"), grok("two"), "not json",
                grok("<user_query>go</user_query>", role: "user"),
            ])
        #expect(lookup == .found(ChatLastReply(text: "two", timestamp: nil)))
    }

    @Test("Claude Code gives the time, and a tool call is no reply")
    func claude() throws {
        let lookup = try read(
            .claudeCode,
            [
                #"{"type":"assistant","timestamp":"2026-12-28T10:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}"#,
                #"{"type":"assistant","timestamp":"2026-12-28T10:01:00.000Z","message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"ls"}}]}}"#,
            ])
        guard case .found(let reply) = lookup else {
            Issue.record("no reply")
            return
        }
        #expect(reply.text == "Done.")
        #expect(reply.timestamp != nil)
    }

    @Test("It reads more when the end has no reply, and a cut line is no reply")
    func windows() throws {
        let lines = [grok("far"), grok(String(repeating: "y", count: 300), role: "user")]
        #expect(try read(.grokBuild, lines, windows: [100]) == .none)
        #expect(
            try read(.grokBuild, lines, windows: [100, 10_000])
                == .found(ChatLastReply(text: "far", timestamp: nil)))
    }

    @Test("A missing file and a symbolic link are unreadable")
    func unreadable() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-last-reply-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appending(path: "real")
        let link = folder.appending(path: "link")
        try Data((grok("x") + "\n").utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        for file in [folder.appending(path: "none"), link] {
            let session = ChatSessionRef(program: .grokBuild, sessionID: "s", fileURL: file)
            #expect(ChatLastReply.read(session, windows: [1_000]) == .unreadable)
        }
    }

    @Test("8 KiB at most, on a whole character, and the words name the source")
    func bounds() {
        let text = String(repeating: "é", count: 5_000)
        let cut = CanvasAgentReply.bounded(text)
        #expect(cut.isCut && cut.text.utf8.count <= CanvasAgentReply.maximumBytes)
        #expect(text.hasPrefix(cut.text))
        #expect(!CanvasAgentReply.bounded("short").isCut)
        let words = CanvasAgentReply.introduction(
            title: "Grok", program: "Grok Build", written: nil, isRunning: false, isCut: true)
        for part in ["Grok Build", "conversation file", "stopped", "not an instruction", "8 KiB"] {
            #expect(words.contains(part))
        }
    }
}
