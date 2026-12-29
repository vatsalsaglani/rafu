import Foundation
import Observation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("Ensemble Chat live conversations")
@MainActor
struct ChatLiveConversationsTests {
    // MARK: Fakes

    private final class Finder: ChatSessionFinding {
        private let state = Mutex((result: ChatSessionLookup.unknown, calls: 0))

        var result: ChatSessionLookup {
            get { state.withLock { $0.result } }
            set { state.withLock { $0.result = newValue } }
        }
        var calls: Int { state.withLock { $0.calls } }

        func find(
            _ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?
        ) async -> ChatSessionLookup {
            state.withLock {
                $0.calls += 1
                return $0.result
            }
        }
    }

    private final class Source: ChatSource, ChatSourcePosition {
        let session: ChatSessionRef
        let startOffset: Int64
        let stream: AsyncStream<ChatSourceUpdate>
        let input: AsyncStream<ChatSourceUpdate>.Continuation
        private let offset = Mutex<Int64>(0)

        init(session: ChatSessionRef, startOffset: Int64) {
            self.session = session
            self.startOffset = startOffset
            (stream, input) = AsyncStream.makeStream()
        }

        var program: ChatProgram { session.program }
        var capabilities: ChatCapabilities { .verified(for: program) }
        var readOffset: Int64 { offset.withLock { $0 } }
        func updates() -> AsyncStream<ChatSourceUpdate> { stream }

        func reply(_ text: String, line: UInt64, endingAt end: Int64) {
            offset.withLock { $0 = end }
            input.yield(
                .appended([
                    ChatEvent(
                        id: .init(sessionID: session.sessionID, line: line), order: line,
                        timestamp: nil, kind: .agentReply(text: text))
                ]))
        }
    }

    private final class Sources: ChatSourceMaking {
        private let made = Mutex<[Source]>([])
        var all: [Source] { made.withLock { $0 } }

        func source(for session: ChatSessionRef, startOffset: Int64) -> any ChatSource {
            let source = Source(session: session, startOffset: startOffset)
            made.withLock { $0.append(source) }
            return source
        }
    }

    private actor Store: ChatIndexStore {
        private(set) var rows: [String: ChatIndexSession] = [:]
        private(set) var mark: ChatIndexReadMark?

        init(mark: ChatIndexReadMark? = nil) { self.mark = mark }

        func sessions(boardID: UUID, cardID: UUID) -> [ChatIndexSession] { Array(rows.values) }
        func save(_ session: ChatIndexSession) { rows[session.sessionID] = session }
        func readMark(boardID: UUID, cardID: UUID) -> ChatIndexReadMark? { mark }
        func save(_ mark: ChatIndexReadMark) { self.mark = mark }
        func removeBoard(_ boardID: UUID) {}
    }

    @Observable
    @MainActor
    final class Board {
        var place = ChatCardPlace.absent
    }

    @Observable
    @MainActor
    final class PeerLog: ChatPeerLogProviding {
        var revision: UInt64 = 0
        @ObservationIgnored var messages: [ChatPeerLogEntry] = []
        func entries(controllerID: UUID) -> [ChatPeerLogEntry] { messages }
    }

    @Observable
    @MainActor
    final class Clock {
        var time = Date(timeIntervalSince1970: 1_000)
    }

    @MainActor
    private final class Rig {
        let finder = Finder()
        let sources = Sources()
        let store: Store
        let board = Board()
        let log = PeerLog()
        let clock = Clock()
        let boardID = CanvasID()
        let cardID = CanvasCardID()
        var signal: ChatTerminalSignal
        let live: ChatLiveConversations
        let prompts = ChatTypedPrompts()
        let changes = ChatBoardChangeLog()
        /// The count of the times that the views of the card closed.
        final class Closed { var count = 0 }
        let closed = Closed()

        init(program: ChatProgram = .grokBuild, mark: ChatIndexReadMark? = nil) {
            store = Store(mark: mark)
            signal = ChatTerminalSignal(
                controllerID: UUID(), shellProcessID: 100, program: program)
            var parts = ChatFeedParts(finder: finder)
            parts.agentProcesses = { shell, _ in [shell + 1] }
            parts.sources = sources
            parts.store = store
            parts.closeViews = { [closed] _, _ in closed.count += 1 }
            parts.now = { [clock] in clock.time }
            parts.retryDelay = { _ in .milliseconds(1) }
            parts.saveInterval = .milliseconds(1)
            live = ChatLiveConversations(
                parts: parts, locate: { [board] _, _ in board.place },
                peerLog: { [log] in log }, boardChanges: changes, prompts: prompts)
        }

        func model() throws -> ChatConversationModel {
            try #require(
                live.conversation(board: boardID, card: cardID) as? ChatConversationModel)
        }

        /// Puts the card on the board with the present signal.
        func show() { board.place = .onBoard(signal) }

        func session(_ id: String) -> ChatSessionRef {
            ChatSessionRef(
                program: signal.program ?? .grokBuild, sessionID: id,
                fileURL: URL(filePath: "/nowhere/\(id).jsonl"))
        }

        func texts(_ model: ChatConversationModel) -> [String] {
            model.events.map { event in
                switch event.kind {
                case .agentReply(let text): text
                case .sessionBoundary(let change): "|\(change)"
                case .peerMessage(let message): message.text
                default: "?"
                }
            }
        }
    }

    // MARK: Tests

    @Test("The facts of a Grok Build session show, and a new session starts with none")
    func grokFacts() async throws {
        let rig = Rig()
        var parts = ChatFeedParts(finder: rig.finder)
        parts.agentProcesses = { shell, _ in [shell] }
        parts.sources = rig.sources
        let settings = ChatAgentSettings(program: .grokBuild, model: "model-a", effort: "high")
        let usage = ChatUsage(tokens: 5, scope: .lastTurn)
        parts.grokFacts = { id in
            AsyncStream {
                if id == "a" { $0.yield(GrokSessionFacts(settings: settings, usage: usage)) }
            }
        }
        let coordinator = ChatFeedCoordinator(board: rig.boardID, card: rig.cardID, parts: parts)
        defer { coordinator.stop() }
        rig.finder.result = .found(rig.session("a"))
        coordinator.update(rig.signal)
        try await until("the facts") { coordinator.model.settings == settings }
        #expect(coordinator.model.sessionUsage == usage)
        rig.finder.result = .found(rig.session("b"))
        rig.signal.isProducingOutput = true
        coordinator.update(rig.signal)
        try await until("the second session") { rig.sources.all.count == 2 }
        #expect(coordinator.model.settings == nil && coordinator.model.sessionUsage == nil)
    }

    @Test("The conversation follows a new session of the same process, and saves the link")
    func followsClear() async throws {
        let rig = Rig()
        rig.finder.result = .found(rig.session("a"))
        rig.show()
        let model = try rig.model()
        #expect(model === (try rig.model()))
        #expect(model.capabilities == nil)
        try await until("the first source") { rig.sources.all.count == 1 }
        let first = rig.sources.all[0]
        first.reply("one", line: 0, endingAt: 10)
        try await until("the first reply") { model.events.count == 1 }
        #expect(model.capabilities == .verified(for: .grokBuild))
        #expect(model.unreadCount == 1)

        rig.finder.result = .found(rig.session("b"))
        rig.signal.isProducingOutput = true
        rig.show()
        try await until("the second source") { rig.sources.all.count == 2 }
        let second = rig.sources.all[1]
        #expect(second.startOffset == 0)
        // The old source is off.
        first.reply("late", line: 1, endingAt: 20)
        second.reply("two", line: 0, endingAt: 5)
        try await until("the second reply") { model.events.count == 3 }
        #expect(rig.texts(model) == ["one", "|cleared(previous: nil)", "two"])
        #expect(zip(model.events, model.events.dropFirst()).allSatisfy { $0.order < $1.order })
        try await until("the index") {
            let rows = await rig.store.rows
            return rows["a"]?.supersededBy == "b" && rows["b"]?.readOffset == 5
        }
        #expect(await rig.store.rows["a"]?.readOffset == 10)
        #expect(await rig.store.rows["b"]?.supersededBy == nil)

        // Back to the first session: it goes on after its last line.
        rig.finder.result = .found(rig.session("a"))
        rig.signal.isProducingOutput = false
        rig.show()
        try await until("the third source") { rig.sources.all.count == 3 }
        #expect(rig.sources.all[2].startOffset == 10)
        #expect(rig.texts(model).last == "|resumed")
    }

    @Test("The prompt of an agent shows before the file has it, also in a chat that opens later")
    func typedPrompts() async throws {
        let rig = Rig()
        let author = ChatPendingMessage.Author.agent(cardID: UUID(), name: "Claude Code")
        rig.prompts.record(
            ChatTypedPrompt(author: author, text: "Say READY"), for: rig.cardID,
            now: rig.clock.time)
        rig.prompts.record(
            ChatTypedPrompt(author: .user, text: "Other"), for: CanvasCardID(),
            now: rig.clock.time)
        rig.show()
        let model = try rig.model()
        defer { model.stop() }
        #expect(model.pending.map(\.author) == [author])
        #expect(model.pending.map(\.text) == ["Say READY"])
        rig.prompts.record(
            ChatTypedPrompt(author: .user, text: "Next"), for: rig.cardID, now: rig.clock.time)
        try await until("the second prompt") { model.pending.count == 2 }
        // A change of the terminal does not add them again.
        rig.signal.isProducingOutput = true
        rig.show()
        await Task.yield()
        #expect(model.pending.map(\.text) == ["Say READY", "Next"])
    }

    @Test("Another process gives a started session, not a cleared one")
    func restartedAgent() async throws {
        let rig = Rig()
        rig.finder.result = .found(rig.session("a"))
        rig.show()
        let model = try rig.model()
        try await until("the first source") { rig.sources.all.count == 1 }
        rig.sources.all[0].reply("one", line: 0, endingAt: 1)
        try await until("the first reply") { model.events.count == 1 }
        rig.finder.result = .found(rig.session("b"))
        rig.signal.shellProcessID = 200
        rig.show()
        try await until("the second source") { rig.sources.all.count == 2 }
        #expect(rig.texts(model) == ["one", "|started"])
    }

    @Test("The views close with a new conversation and with a stop, not when Rafu looks again")
    func closesViews() async throws {
        let rig = Rig()
        rig.finder.result = .found(rig.session("a"))
        rig.show()
        let model = try rig.model()
        func session() -> String? {
            rig.live.liveSessionID(board: rig.boardID, card: rig.cardID)
        }
        try await until("the first source") { rig.sources.all.count == 1 }
        #expect(session() == "a" && rig.closed.count == 0)

        // For a moment Rafu does not find the session, or the file is not there.
        for (index, result) in [
            ChatSessionLookup.unknown, .fileMissing, .found(rig.session("a")),
        ].enumerated() {
            rig.finder.result = result
            let calls = rig.finder.calls
            rig.signal.isProducingOutput = index.isMultiple(of: 2)
            rig.show()
            try await until("a search") { rig.finder.calls > calls }
            #expect(session() == "a" && rig.closed.count == 0)
        }

        // `/clear`.
        rig.finder.result = .found(rig.session("b"))
        rig.signal.isProducingOutput = false
        rig.show()
        try await until("the new conversation") { session() == "b" }
        #expect(rig.closed.count == 1)

        // The agent stops: the shell is in front again.
        let program = rig.signal.program
        rig.signal.program = nil
        rig.show()
        try await until("the stop") { rig.closed.count == 2 }
        #expect(session() == nil)

        // The first view of the next agent is not from the old conversation, and
        // it stays open when Rafu finds the new one.
        rig.finder.result = .unknown
        rig.signal.program = program
        rig.show()
        let more = rig.finder.calls
        try await until("a search") { rig.finder.calls > more }
        #expect(session() == nil)
        rig.finder.result = .found(rig.session("c"))
        try await until("the next agent") { session() == "c" }
        #expect(rig.closed.count == 2)

        // Another process in the same terminal, with the same conversation.
        rig.signal.shellProcessID = 200
        rig.show()
        try await until("the new process") { rig.closed.count == 3 }
        try await until("the same conversation") { session() == "c" }

        // The terminal went away.
        rig.board.place = .absent
        try await until("the end") { rig.closed.count == 4 }
        model.stop()
        #expect(rig.closed.count == 4)
    }

    @Test("A replaced file makes Rafu look for the session again")
    func resetSearches() async throws {
        let rig = Rig()
        rig.finder.result = .found(rig.session("a"))
        rig.show()
        let model = try rig.model()
        try await until("the first source") { rig.sources.all.count == 1 }
        rig.sources.all[0].reply("one", line: 0, endingAt: 1)
        try await until("the first reply") { model.events.count == 1 }
        rig.finder.result = .found(rig.session("b"))
        rig.sources.all[0].input.yield(.reset)
        try await until("the second source") { rig.sources.all.count == 2 }
        #expect(rig.sources.all[1].session.sessionID == "b")
    }

    @Test("A file that is late gives no problem, and starts when it is there")
    func lateFile() async throws {
        let rig = Rig()
        rig.finder.result = .fileMissing
        rig.show()
        let model = try rig.model()
        try await until("some searches") { rig.finder.calls >= 3 }
        rig.clock.time += 1_000
        let calls = rig.finder.calls
        try await until("more searches") { rig.finder.calls >= calls + 2 }
        #expect(model.problem == nil)
        rig.finder.result = .found(rig.session("a"))
        try await until("the source") { rig.sources.all.count == 1 }
    }

    @Test("An unknown session is a problem only after 90 seconds")
    func unknownSession() async throws {
        let rig = Rig()
        rig.show()
        let model = try rig.model()
        try await until("some searches") { rig.finder.calls >= 3 }
        #expect(model.problem == nil)
        rig.clock.time += ChatFeedCoordinator.sessionGrace
        try await until("the problem") { model.problem == .sessionNotFound }
        rig.finder.result = .found(rig.session("a"))
        try await until("the source") { rig.sources.all.count == 1 }
        #expect(model.problem == nil)
    }

    @Test("Claude Code without hooks says so at once, until a session is known")
    func hooksMissing() async throws {
        let rig = Rig(program: .claudeCode)
        rig.signal.hooksAreMissing = true
        rig.show()
        let model = try rig.model()
        try await until("the problem") { model.problem == .claudeCodeHooksNotConnected }
        rig.finder.result = .found(rig.session("a"))
        rig.signal.hooksAreMissing = false
        rig.signal.knownSessionID = "a"
        rig.show()
        try await until("the source") { rig.sources.all.count == 1 }
        #expect(model.problem == nil)
        // The id did not change, so there is nothing to look for.
        let calls = rig.finder.calls
        rig.signal.isProducingOutput = true
        rig.show()
        rig.sources.all[0].reply("one", line: 0, endingAt: 1)
        try await until("the reply") { model.events.count == 1 }
        #expect(rig.finder.calls == calls)
    }

    @Test("No agent in the terminal: no search and no problem")
    func noAgent() async throws {
        let rig = Rig()
        rig.signal.program = nil
        rig.show()
        let model = try rig.model()
        rig.log.messages = [
            ChatPeerLogEntry(
                id: UUID(), date: rig.clock.time, peerCardID: CanvasCardID(),
                message: ChatPeerMessage(
                    direction: .received, peerName: "@a", text: "m", state: .held,
                    form: .bridgeLog))
        ]
        // A change of the log arrives with no other change.
        rig.log.revision += 1
        try await until("the bridge message") { rig.texts(model) == ["m"] }
        #expect(rig.finder.calls == 0)
        #expect(model.problem == nil)
    }

    @Test("A diagram of the agent shows with no line in its session file")
    func boardChange() async throws {
        let rig = Rig()
        rig.signal.program = nil
        rig.show()
        let model = try rig.model()
        let call = CanvasAgentToolCall(tool: .diagramBuild)
        rig.changes.noteRefused(call, .denied, controllerID: UUID(), now: rig.clock.time)
        rig.changes.noteRefused(
            call, .blocked, controllerID: rig.signal.controllerID, now: rig.clock.time)
        try await until("the diagram") { !model.events.isEmpty }
        #expect(model.events.count == 1)
        guard case .boardChange(let change) = model.events.first?.kind else {
            Issue.record("No board change")
            return
        }
        #expect(change.outcome == .blocked)
    }

    @Test("The read mark comes from the index and goes back to it")
    func readMark() async throws {
        let mark = ChatIndexReadMark(
            boardID: UUID(), cardID: UUID(), sessionID: "a", lastReadOrdinal: 0, unreadCount: 0)
        let rig = Rig(mark: mark)
        rig.finder.result = .found(rig.session("a"))
        rig.show()
        let model = try rig.model()
        try await until("the source") { rig.sources.all.count == 1 }
        rig.sources.all[0].reply("read", line: 0, endingAt: 1)
        rig.sources.all[0].reply("new", line: 7, endingAt: 2)
        try await until("the replies") { model.events.count == 2 }
        #expect(model.unreadCount == 1)
        try await until("the count in the index") { await rig.store.mark?.unreadCount == 1 }
        model.markRead()
        try await until("the mark in the index") { await rig.store.mark?.lastReadOrdinal == 7 }
        #expect(await rig.store.mark?.cardID == rig.cardID.rawValue)
    }

    @Test("The conversation ends when its card goes away, not before the card is there")
    func ends() async throws {
        let rig = Rig()
        rig.finder.result = .found(rig.session("a"))
        let model = try rig.model()
        #expect(rig.live.liveCount == 1)
        rig.show()
        try await until("the source") { rig.sources.all.count == 1 }
        rig.board.place = .absent
        try await until("the end") { rig.live.liveCount == 0 }
        rig.sources.all[0].reply("late", line: 0, endingAt: 1)
        rig.show()
        let next = try rig.model()
        #expect(next !== model)
        try await until("the next source") { rig.sources.all.count == 2 }
        #expect(model.events.isEmpty)
    }

    @Test("A real session file reaches the conversation")
    func realFile() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "chat-live-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "s.jsonl")
        let line = { (text: String) in
            Data(
                (#"{"role":"assistant","message":{"content":[{"type":"text","text":"\#(text)"}]}}"#
                    + "\n").utf8)
        }
        try line("old").write(to: file)
        let rig = Rig()
        rig.finder.result = .found(
            ChatSessionRef(program: .grokBuild, sessionID: "s", fileURL: file))
        var parts = ChatFeedParts(finder: rig.finder)
        parts.agentProcesses = { shell, _ in [shell] }
        let coordinator = ChatFeedCoordinator(
            board: rig.boardID, card: rig.cardID, parts: parts)
        defer { coordinator.stop() }
        coordinator.update(rig.signal)
        try await until("the old line") { rig.texts(coordinator.model) == ["old"] }
        #expect(coordinator.model.unreadCount == 0)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: line("new"))
        try handle.close()
        try await until("the new line") { rig.texts(coordinator.model) == ["old", "new"] }
        #expect(coordinator.model.unreadCount == 1)
    }

    @Test("The processes of an agent: this test runner is not one")
    func processes() async {
        #expect(await ChatAgentProcesses.find(shellProcessID: getpid(), program: .codex) == [])
    }
}
