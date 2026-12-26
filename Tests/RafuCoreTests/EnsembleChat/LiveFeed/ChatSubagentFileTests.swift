import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat: the files of subagents")
struct ChatSubagentFileTests {
    private static let parent = "11111111-1111-4111-8111-111111111111"
    private static let child = "22222222-2222-4222-8222-222222222222"
    private static let other = "33333333-3333-4333-8333-333333333333"

    private final class Home {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "chat-subagent-\(UUID().uuidString)", directoryHint: .isDirectory)

        deinit { try? FileManager.default.removeItem(at: folder) }

        @discardableResult
        func write(_ path: String, _ text: String = "", second: Double = 0) throws -> URL {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: 1_800_000_000 + second)],
                ofItemAtPath: url.path(percentEncoded: false))
            return url
        }
    }

    private func path(
        _ program: ChatProgram, parent: URL, id: String? = nil, prompt: String? = nil,
        rank: Int = 0, in home: Home
    ) -> String? {
        let request = ChatSubagentRequest(
            parent: ChatSessionRef(program: program, sessionID: Self.parent, fileURL: parent),
            subagent: ChatSubagent(
                callID: "c", agentID: id, name: "n", state: .working,
                promptDigest: prompt.map(ChatSubagent.digest(ofPrompt:))), rank: rank,
            follows: false)
        guard let url = ChatSubagentFile.url(for: request) else { return nil }
        let root = home.folder.resolvingSymlinksInPath().path(percentEncoded: false)
        return String(
            url.resolvingSymlinksInPath().path(percentEncoded: false).dropFirst(root.count)
                .drop { $0 == "/" })
    }

    @Test("Claude Code: beside the session file, and only for a plain id")
    func claudeCode() throws {
        let home = Home()
        let parent = try home.write("p/\(Self.parent).jsonl")
        #expect(
            path(.claudeCode, parent: parent, id: "a1B2", in: home)
                == "p/\(Self.parent)/subagents/agent-a1B2.jsonl")
        for id in [
            nil, "", "../a", "a/b", "a.b", "a b", "é", String(repeating: "a", count: 65),
        ] {
            #expect(path(.claudeCode, parent: parent, id: id, in: home) == nil)
        }
    }

    @Test("Codex: the rollout with the thread id, also on a later day")
    func codex() throws {
        let home = Home()
        let parent = try home.write("sessions/2026/01/02/rollout-a-\(Self.parent).jsonl")
        #expect(path(.codex, parent: parent, id: Self.child, in: home) == nil)
        let file = "sessions/2026/01/03/rollout-b-\(Self.child).jsonl"
        try home.write(file)
        #expect(path(.codex, parent: parent, id: Self.child, in: home) == file)
        #expect(path(.codex, parent: parent, id: "../x", in: home) == nil)
        let elsewhere = try home.write("a/b/c/d/x.jsonl")
        #expect(path(.codex, parent: elsewhere, id: Self.child, in: home) == nil)
    }

    @Test("Antigravity: the folder of the child's conversation")
    func antigravity() throws {
        let home = Home()
        let logs = ".system_generated/logs/transcript_full.jsonl"
        let parent = try home.write("brain/\(Self.parent)/\(logs)")
        #expect(
            path(.antigravity, parent: parent, id: Self.child, in: home)
                == "brain/\(Self.child)/\(logs)")
        #expect(path(.antigravity, parent: parent, id: "..", in: home) == nil)
    }

    @Test("Grok Build: the first line is the instruction, and equal ones go by age")
    func grokBuild() throws {
        func line(_ prompt: String) -> String {
            #"{"role":"user","message":{"content":[{"type":"text","text":"<timestamp>x</timestamp>\n<user_query>\n\#(prompt)\n</user_query>"}]}}"#
                + "\n"
        }
        let home = Home()
        let parent = try home.write("t/\(Self.parent).jsonl")
        #expect(path(.grokBuild, parent: parent, prompt: "Do it", in: home) == nil)
        try home.write("t/subagents/\(Self.other).jsonl", line("Do it"), second: 5)
        try home.write("t/subagents/\(Self.child).jsonl", line("Do it"), second: 1)
        try home.write("t/subagents/\(Self.child)/\(Self.child).jsonl", line("Do it"))
        try home.write("t/subagents/\(Self.parent).jsonl", line("Another"))
        try home.write("t/subagents/notes.jsonl", line("Do it"))
        func found(_ prompt: String?, _ rank: Int) -> String? {
            path(.grokBuild, parent: parent, prompt: prompt, rank: rank, in: home)
        }
        #expect(found("Do it", 0) == "t/subagents/\(Self.child).jsonl")
        #expect(found("Do it", 1) == "t/subagents/\(Self.other).jsonl")
        #expect(found("Do it", 2) == nil && found("Do", 0) == nil && found(nil, 0) == nil)
    }

    @Test("The source reads the lines of the subagent, skips a very long one, and ends")
    func source() async throws {
        let home = Home()
        let parent = try home.write("p/\(Self.parent).jsonl")
        func call(_ id: String, _ command: String) -> String {
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"\#(command)"}}]}}"#
                + "\n"
        }
        let long = String(repeating: "x", count: ChatSubagentFile.lineBytes)
        try home.write(
            "p/\(Self.parent)/subagents/agent-a1.jsonl",
            call("t1", "ls") + call("t2", long) + call("t3", "date"))
        let source = try #require(
            await ChatSubagentFile.source(
                for: ChatSubagentRequest(
                    parent: ChatSessionRef(
                        program: .claudeCode, sessionID: Self.parent, fileURL: parent),
                    subagent: ChatSubagent(
                        callID: "c", agentID: "a1", name: "n", state: .done), follows: false)))
        var summaries: [String] = []
        for await update in source.updates() {
            guard case .appended(let events) = update else { continue }
            for case .step(let step) in events.map(\.kind) { summaries.append(step.summary) }
        }
        #expect(summaries == ["ls", "date"])
    }
}
