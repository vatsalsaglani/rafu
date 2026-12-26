import Foundation
import Testing

@testable import RafuCore

// Every value here is invented. The key names are those of real session files.

@Suite("Ensemble Chat: Grok Build session facts")
struct GrokSessionFactsTests {
    private final class Home: Sendable {
        static let id = "0a1b2c3d-0000-4000-8000-000000000001"
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-facts-\(UUID().uuidString)", directoryHint: .isDirectory)
        var sessions: URL { root.appending(path: "sessions", directoryHint: .isDirectory) }
        var folder: URL { sessions.appending(path: Self.id, directoryHint: .isDirectory) }
        var locations: AgentHistoryLocations {
            AgentHistoryLocations(
                claudeProjectsDirectory: root, codexHomeDirectory: root, grokDirectory: root)
        }

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func write(_ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: folder.appending(path: name))
        }

        func writeUsage(id: String = Home.id, output: Int = 300, padding: Int = 0) throws {
            let turn = { (output: Int) in
                """
                {"inputTokens":5000,"cachedReadTokens":4000,"cacheCreationTokens":9,\
                "outputTokens":\(output),"reasoningTokens":50,"totalTokens":\(5000 + output)}
                """
            }
            try write(
                "usage.json",
                """
                {"sessionId":"\(id)","session":{"primaryModelId":"first-model"},\
                "pad":"\(String(repeating: "x", count: padding))",\
                "turns":[\(turn(1)),\(turn(output))]}
                """)
        }

        func read(_ id: String = Home.id) -> GrokSessionFacts? {
            GrokSessionFacts.read(sessionID: id, in: sessions)
        }
    }

    private static func usage(output: Int = 300) -> ChatUsage {
        ChatUsage(
            tokens: 5000 + output, input: 1000, cacheRead: 4000, output: output, scope: .lastTurn)
    }

    @Test("The model, the effort and the last turn, with the cache not in the new input")
    func facts() throws {
        let home = try Home()
        try home.writeUsage()
        try home.write("grok-session-model", "model-a")
        try home.write("grok-session-effort", "model-a\nhigh")
        #expect(
            home.read()
                == GrokSessionFacts(
                    settings: ChatAgentSettings(
                        program: .grokBuild, model: "model-a", effort: "high"),
                    usage: Self.usage()))
    }

    @Test("No line two is no effort, and the word default is no model")
    func partial() throws {
        let home = try Home()
        try home.writeUsage()
        #expect(home.read()?.settings == nil)
        try home.write("grok-session-model", "model-a")
        #expect(home.read()?.settings == ChatAgentSettings(program: .grokBuild, model: "model-a"))
        for text in ["model-a", "model-a\n", "model-b\nhigh"] {
            try home.write("grok-session-effort", text)
            #expect(home.read()?.settings?.effort == nil)
        }
        try home.write("grok-session-model", "default")
        #expect(home.read()?.settings == nil)
        #expect(home.read()?.usage != nil)
    }

    @Test("An unsafe id gives nothing")
    func unsafeID() throws {
        let home = try Home()
        try home.writeUsage()
        for id in ["", "-a", "../sessions/\(Home.id)", "..", "a b"] {
            #expect(home.read(id) == nil)
        }
    }

    @Test("A session with no folder gives nothing")
    func noFolder() throws {
        let home = try Home()
        try home.writeUsage()
        #expect(home.read("0a1b2c3d-0000-4000-8000-000000000002") == nil)
    }

    @Test("Usage of another session, no usage, or a file that is too large gives nothing")
    func otherSession() throws {
        let home = try Home()
        try home.write("grok-session-model", "model-a")
        #expect(home.read() == nil)
        try home.writeUsage(id: "other")
        #expect(home.read() == nil)
        try home.writeUsage(padding: GrokSessionFacts.maximumUsageBytes)
        #expect(home.read() == nil)
        try home.writeUsage()
        #expect(home.read() != nil)
    }

    @Test("The stream gives the facts again when a file is replaced or written in place")
    func updates() async throws {
        let home = try Home()
        let stream = GrokSessionFacts.updates(sessionID: Home.id, locations: home.locations)
        var updates = stream.makeAsyncIterator()
        #expect(await updates.next() == .some(nil))
        try home.writeUsage()
        #expect(await updates.next() == .some(GrokSessionFacts(settings: nil, usage: Self.usage())))
        try home.write("grok-session-model", "model-a")
        let handle = try FileHandle(
            forWritingTo: home.folder.appending(path: "grok-session-model"))
        let first = await updates.next()
        #expect(first??.settings?.model == "model-a")
        try handle.write(contentsOf: Data("model-b".utf8))
        try handle.close()
        let second = await updates.next()
        #expect(second??.settings?.model == "model-b")
    }

    @Test("Resume of a Grok session never has a model or an effort")
    func resumeArguments() {
        let key = AgentHistorySessionKey(provider: .grokBuild, sessionID: Home.id)
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: nil, effort: nil, mode: nil)
                == ["grok", "--resume", Home.id])
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: "a", effort: nil, mode: nil)
                == nil)
        #expect(
            AgentHistoryResumeCommand.arguments(for: key, model: nil, effort: "high", mode: nil)
                == nil)
    }
}
