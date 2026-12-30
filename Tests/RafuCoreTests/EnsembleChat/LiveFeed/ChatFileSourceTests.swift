import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat file feed", .timeLimit(.minutes(1)))
struct ChatFileSourceTests {
    /// A folder and a Grok Build session file in it, removed at the end.
    private final class Fixture {
        let folder: URL
        let file: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory
                .appending(path: "chat-feed-\(UUID().uuidString)", directoryHint: .isDirectory)
            file = folder.appending(path: "session.jsonl")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func source(
            startOffset: Int64 = 0, limits: ChatFileTail.Limits = .init()
        ) -> ChatFileSource {
            ChatFileSource(
                session: ChatSessionRef(program: .grokBuild, sessionID: "s", fileURL: file),
                startOffset: startOffset, limits: limits)
        }

        func write(_ text: String) throws { try Data(text.utf8).write(to: file) }

        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
    }

    private static func line(_ text: String) -> String {
        #"{"role":"assistant","message":{"content":[{"type":"text","text":"\#(text)"}]}}"# + "\n"
    }

    /// The reply texts of an update with their line numbers. Nil for another update.
    private static func replies(_ update: ChatSourceUpdate?) -> [String]? {
        guard case .appended(let events) = update else { return nil }
        return events.map { event in
            guard case .agentReply(let text) = event.kind else { return "?" }
            return "\(event.id.line):\(text)"
        }
    }

    @Test("Existing lines come first, then each new line")
    func follows() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a") + Self.line("b"))
        let source = fixture.source()
        var updates = source.updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a", "1:b"])
        try fixture.append(Self.line("c"))
        #expect(Self.replies(await updates.next()) == ["2:c"])
        try fixture.append(Self.line("d"))
        #expect(Self.replies(await updates.next()) == ["3:d"])
        #expect(source.readOffset == Int64(try Data(contentsOf: fixture.file).count))
    }

    @Test("A source that does not follow ends at the end of the file, and says how far it read")
    func readsOneTime() async throws {
        let fixture = try Fixture()
        let session = ChatSessionRef(program: .grokBuild, sessionID: "s", fileURL: fixture.file)
        let factory = ChatFileSourceFactory(follows: false)
        // No file: nothing, and no wait for it.
        for await update in factory.source(for: session, startOffset: 0).updates() {
            Issue.record("Unexpected update: \(update)")
        }
        let lines = Self.line("a") + Self.line("b")
        try fixture.write(lines + Self.line("c").prefix(10))
        let source = fixture.source(limits: .init(follows: false))
        var replies: [String] = []
        for await update in source.updates() { replies += Self.replies(update) ?? ["?"] }
        #expect(replies == ["0:a", "1:b"])
        #expect(source.readOffset == Int64(lines.utf8.count))
    }

    @Test("A partial last line waits for its end")
    func partialLine() async throws {
        let fixture = try Fixture()
        let second = Self.line("b")
        try fixture.write(Self.line("a") + second.prefix(20))
        let source = fixture.source()
        var updates = source.updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a"])
        #expect(source.readOffset == Int64(Self.line("a").utf8.count))
        try fixture.append(String(second.dropFirst(20)))
        #expect(Self.replies(await updates.next()) == ["1:b"])
    }

    @Test("Small reads give the same lines, and a line over the limit keeps its number")
    func smallReads() async throws {
        let fixture = try Fixture()
        let long = Self.line(String(repeating: "x", count: 500))
        try fixture.write(Self.line("a") + "\n" + long + Self.line("b"))
        var updates = fixture.source(limits: .init(readBytes: 7, lineBytes: 200)).updates()
            .makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a"])
        #expect(Self.replies(await updates.next()) == ["3:b"])
    }

    @Test("A large file gives only its end, with the true line numbers", arguments: [16, 1 << 20])
    func endWindow(readBytes: Int) async throws {
        let fixture = try Fixture()
        let end = Self.line("d") + Self.line("e")
        // The window begins inside line 2, so that line is left out too.
        let window = Int64(end.utf8.count + 5)
        let text = Self.line("a") + "\n" + Self.line("c") + end
        try fixture.write(text)
        let source = fixture.source(limits: .init(readBytes: readBytes, firstReadBytes: window))
        var updates = source.updates().makeAsyncIterator()
        var replies: [String] = []
        while replies.count < 2 { replies += try #require(Self.replies(await updates.next())) }
        #expect(replies == ["3:d", "4:e"])
        #expect(source.skippedLines == 3)
        #expect(source.readOffset == Int64(text.utf8.count))
        // A new line comes, and a file that is replaced has its own window.
        try fixture.append(Self.line("f"))
        #expect(Self.replies(await updates.next()) == ["5:f"])
        try Data((Self.line("x") + end).utf8).write(to: fixture.file, options: .atomic)
        #expect(await updates.next() == .reset)
        #expect(source.skippedLines == 0)
        replies = []
        while replies.count < 2 { replies += try #require(Self.replies(await updates.next())) }
        #expect(replies == ["1:d", "2:e"])
        #expect(source.skippedLines == 1)
    }

    @Test("A file that is not larger than the window gives all its lines")
    func smallerThanWindow() async throws {
        let fixture = try Fixture()
        let text = Self.line("a") + Self.line("b")
        try fixture.write(text)
        let source = fixture.source(limits: .init(firstReadBytes: Int64(text.utf8.count)))
        var updates = source.updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a", "1:b"])
        #expect(source.skippedLines == 0)
    }

    @Test("Unknown lines are skipped and keep their number")
    func unknownLines() async throws {
        let fixture = try Fixture()
        try fixture.write("not JSON\n" + #"{"role":"future"}"# + "\n" + Self.line("a"))
        var updates = fixture.source().updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["2:a"])
    }

    @Test("With a start offset, only later lines come, with numbers from the file start")
    func startOffset() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a") + Self.line("b") + Self.line("c"))
        let offset = Int64((Self.line("a") + Self.line("b")).utf8.count)
        for limits in [ChatFileTail.Limits(), .init(contextBytes: 0)] {
            var updates = fixture.source(startOffset: offset, limits: limits).updates()
                .makeAsyncIterator()
            #expect(Self.replies(await updates.next()) == ["2:c"])
        }
    }

    @Test("A result after the start offset knows its call before it")
    func startOffsetInsideCall() async throws {
        let fixture = try Fixture()
        let call =
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t","name":"Bash","input":{"command":"ls"}}]}}"#
            + "\n"
        try fixture.write(
            call
                + #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t","content":"ok"}]}}"#
                + "\n")
        let session = ChatSessionRef(program: .claudeCode, sessionID: "s", fileURL: fixture.file)
        var updates = ChatFileSourceFactory()
            .source(for: session, startOffset: Int64(call.utf8.count)).updates()
            .makeAsyncIterator()
        guard case .appended(let events) = await updates.next(), events.count == 1,
            case .step(let step) = events[0].kind
        else {
            Issue.record("Expected one step")
            return
        }
        #expect(step.toolName == "Bash" && step.summary == "ls" && step.result?.text == "ok")
        #expect(events[0].id.line == 1)
    }

    @Test("The model from before the start offset still comes, and the text does not")
    func startOffsetAfterModel() async throws {
        let fixture = try Fixture()
        let line =
            #"{"type":"assistant","message":{"model":"claude-opus-5-6","content":"Hi"}}"# + "\n"
        try fixture.write(line + line)
        let session = ChatSessionRef(program: .claudeCode, sessionID: "s", fileURL: fixture.file)
        var updates = ChatFileSourceFactory()
            .source(for: session, startOffset: Int64(line.utf8.count)).updates()
            .makeAsyncIterator()
        guard case .appended(let events) = await updates.next() else {
            Issue.record("Expected events")
            return
        }
        #expect(
            events.map(\.kind) == [
                .settings(ChatAgentSettings(program: .claudeCode, model: "claude-opus-5-6")),
                .agentReply(text: "Hi"),
            ])
    }

    @Test("A start offset that is not in the file, or not after a line, gives a reset")
    func badStartOffset() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a"))
        for offset in [Int64(5), 100_000] {
            var updates = fixture.source(startOffset: offset).updates().makeAsyncIterator()
            #expect(await updates.next() == .reset)
            #expect(Self.replies(await updates.next()) == ["0:a"])
        }
    }

    @Test("A file cut to a smaller size gives a reset, then its lines")
    func truncated() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a") + Self.line("b"))
        var updates = fixture.source().updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a", "1:b"])
        let handle = try FileHandle(forWritingTo: fixture.file)
        try handle.truncate(atOffset: 0)
        try handle.close()
        #expect(await updates.next() == .reset)
        try fixture.append(Self.line("c"))
        #expect(Self.replies(await updates.next()) == ["0:c"])
    }

    @Test("A replaced file gives a reset, then the lines of the new file")
    func replaced() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a"))
        var updates = fixture.source().updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a"])
        try Data((Self.line("b") + Self.line("c")).utf8).write(to: fixture.file, options: .atomic)
        #expect(await updates.next() == .reset)
        #expect(Self.replies(await updates.next()) == ["0:b", "1:c"])
    }

    @Test("The source tells when it has read all of the file, also with no events")
    func atEnd() async throws {
        let fixture = try Fixture()
        let first = Self.line("a")
        try fixture.write(first + "{}\n")
        // The second read has only the line with no event.
        let source = fixture.source(limits: .init(readBytes: first.utf8.count))
        var updates = source.updates().makeAsyncIterator()
        #expect(Self.replies(await updates.next()) == ["0:a"])
        #expect(!source.isAtEnd)
        #expect(await updates.next() == .appended([]))
        #expect(source.isAtEnd)

        try Data((Self.line("b") + Self.line("c")).utf8).write(to: fixture.file, options: .atomic)
        #expect(await updates.next() == .reset)
        #expect(!source.isAtEnd)
        #expect(Self.replies(await updates.next()) == ["0:b"])
        #expect(!source.isAtEnd)
        #expect(Self.replies(await updates.next()) == ["1:c"])
        #expect(source.isAtEnd)
    }

    @Test("A file that is not there yet is no problem: the feed starts when it comes")
    func lateFile() async throws {
        let fixture = try Fixture()
        let folder = fixture.folder.appending(path: "one/two", directoryHint: .isDirectory)
        let file = folder.appending(path: "session.jsonl")
        let source = ChatFileSource(
            session: ChatSessionRef(program: .grokBuild, sessionID: "s", fileURL: file),
            startOffset: 0)
        let first = Task {
            var updates = source.updates().makeAsyncIterator()
            return await updates.next()
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(Self.line("a").utf8).write(to: file)
        #expect(Self.replies(await first.value) == ["0:a"])
    }

    @Test("A symbolic link or a folder is refused, and the stream ends")
    func refused() async throws {
        let fixture = try Fixture()
        let target = fixture.folder.appending(path: "target.jsonl")
        try Data(Self.line("a").utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: fixture.file, withDestinationURL: target)
        for file in [fixture.file, fixture.folder] {
            let session = ChatSessionRef(program: .codex, sessionID: "s", fileURL: file)
            var all: [ChatSourceUpdate] = []
            for await update in ChatFileSourceFactory().source(for: session, startOffset: 0)
                .updates()
            { all.append(update) }
            #expect(all == [.problem(.fileUnreadable)])
        }
    }

    @Test("A file with no JSON lines is not a format Rafu knows")
    func unknownFormat() async throws {
        let fixture = try Fixture()
        try fixture.write(String(repeating: "plain text\n", count: 30))
        var updates = fixture.source().updates().makeAsyncIterator()
        #expect(await updates.next() == .problem(.formatNotRecognized))
    }

    @Test("The stream ends when its task is cancelled")
    func cancelled() async throws {
        let fixture = try Fixture()
        try fixture.write(Self.line("a"))
        let source = fixture.source()
        let (seen, didSee) = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in source.updates() { didSee.yield() }
            return Task.isCancelled
        }
        for await _ in seen { break }
        task.cancel()
        #expect(await task.value)
    }
}
