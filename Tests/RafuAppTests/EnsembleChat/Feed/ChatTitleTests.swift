import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the title of the conversation")
@MainActor
struct ChatTitleTests {
    private final class World: ChatSessionFinding, ChatSourceMaking {
        private struct State {
            var session = "a"
            var titles: [String: String] = [:]
            var inputs: [AsyncStream<ChatSourceUpdate>.Continuation] = []
        }
        private let state = Mutex(State())
        let program: ChatProgram

        init(_ program: ChatProgram) { self.program = program }

        func open(_ session: String) { state.withLock { $0.session = session } }
        func name(_ session: String, _ title: String) {
            state.withLock { $0.titles[session] = title }
        }
        func title(_ session: String) -> ChatSessionTitle? {
            state.withLock { $0.titles[session] }.map { ChatSessionTitle(given: $0) }
        }
        var input: AsyncStream<ChatSourceUpdate>.Continuation? {
            state.withLock { $0.inputs.last }
        }

        func find(_ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?) async
            -> ChatSessionLookup
        {
            let id = state.withLock { $0.session }
            return .found(
                ChatSessionRef(program: program, sessionID: id, fileURL: URL(filePath: "/x/\(id)")))
        }

        func source(for session: ChatSessionRef, startOffset: Int64) -> any ChatSource {
            let (stream, input) = AsyncStream<ChatSourceUpdate>.makeStream()
            state.withLock { $0.inputs.append(input) }
            return Source(program: session.program, stream: stream)
        }
    }

    private struct Source: ChatSource {
        let program: ChatProgram
        let stream: AsyncStream<ChatSourceUpdate>
        var capabilities: ChatCapabilities { .verified(for: program) }
        func updates() -> AsyncStream<ChatSourceUpdate> { stream }
    }

    @MainActor
    private final class Reports { var titles: [String?] = [] }

    private func coordinator(_ world: World, _ reports: Reports) -> ChatFeedCoordinator {
        var parts = ChatFeedParts(finder: world)
        parts.agentProcesses = { shell, _ in [shell] }
        parts.sources = world
        parts.title = { world.title($0.sessionID) }
        parts.titleDelay = .zero
        parts.reportTitle = { title, _ in reports.titles.append(title) }
        return ChatFeedCoordinator(board: CanvasID(), card: CanvasCardID(), parts: parts)
    }

    @Test("A program that keeps its title elsewhere: the end of a turn and a new session read it")
    func turnEndAndSession() async throws {
        let world = World(.codex)
        let reports = Reports()
        let coordinator = coordinator(world, reports)
        var signal = ChatTerminalSignal(
            controllerID: UUID(), shellProcessID: 1, program: .codex, knownSessionID: "a")
        coordinator.update(signal)
        try await until("the session") { coordinator.session != nil }
        #expect(coordinator.model.title == nil)

        world.name("a", "Release work")
        signal.isProducingOutput = true
        coordinator.update(signal)
        signal.isProducingOutput = false
        coordinator.update(signal)
        try await until("the title") { coordinator.model.title == "Release work" }
        #expect(coordinator.model.events.isEmpty)

        world.name("b", "Fix the rail")
        world.open("b")
        signal.knownSessionID = "b"
        coordinator.update(signal)
        try await until("the title of the new session") {
            coordinator.model.title == "Fix the rail"
        }
        coordinator.stop()
        #expect(reports.titles == ["Release work", nil, "Fix the rail", nil])
    }

    @Test("A new session with no title does not keep the title of the old one")
    func clear() async throws {
        let world = World(.grokBuild)
        world.name("a", "Release work")
        let coordinator = coordinator(world, Reports())
        defer { coordinator.stop() }
        var signal = ChatTerminalSignal(
            controllerID: UUID(), shellProcessID: 1, program: .grokBuild)
        coordinator.update(signal)
        try await until("the title") { coordinator.model.title == "Release work" }
        world.open("b")
        signal.isProducingOutput = true
        coordinator.update(signal)
        try await until("no title") { coordinator.model.title == nil }
        #expect(coordinator.session?.sessionID == "b")
    }

    @Test("Claude Code: the feed gives a new title, and an older read does not take its place")
    func feed() async throws {
        let model = ChatConversationModel()
        model.apply(
            .sessionChanged(
                ChatSessionRef(
                    program: .claudeCode, sessionID: "a", fileURL: URL(filePath: "/x/a")), .started)
        )
        func apply(_ title: ChatSessionTitle, _ line: UInt64) {
            model.apply(
                .appended([
                    ChatEvent(
                        id: .init(sessionID: "a", line: line), order: line, timestamp: nil,
                        kind: .title(title))
                ]))
        }
        model.setTitle(ChatSessionTitle(fallback: "Read"), isNewest: false)
        #expect(model.title == "Read")
        apply(ChatSessionTitle(fallback: "Live"), 0)
        model.setTitle(ChatSessionTitle(fallback: "Read"), isNewest: false)
        #expect(model.title == "Live")
        apply(ChatSessionTitle(given: "Mine"), 1)
        apply(ChatSessionTitle(fallback: "Later"), 2)
        #expect(model.title == "Mine")
        #expect(model.events.isEmpty)
        #expect(model.unreadCount == 0)
    }
}
