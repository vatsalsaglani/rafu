import Foundation
import Synchronization
import Testing

@testable import RafuApp
@testable import RafuCore

@Suite("Ensemble Chat: subagents in a conversation")
@MainActor
struct ChatSubagentStepsTests {
    // MARK: Fakes

    private final class Source: ChatSource {
        let session: ChatSessionRef
        let stream: AsyncStream<ChatSourceUpdate>
        let input: AsyncStream<ChatSourceUpdate>.Continuation

        init(_ session: ChatSessionRef) {
            self.session = session
            (stream, input) = AsyncStream.makeStream()
        }

        var program: ChatProgram { session.program }
        var capabilities: ChatCapabilities { .verified(for: program) }
        func updates() -> AsyncStream<ChatSourceUpdate> { stream }

        func send(_ kinds: [ChatEvent.Kind], from line: UInt64 = 0, at date: Date? = nil) {
            input.yield(
                .appended(
                    kinds.enumerated().map { index, kind in
                        let line = line + UInt64(index)
                        return ChatEvent(
                            id: .init(sessionID: session.sessionID, line: line), order: line,
                            timestamp: date, kind: kind)
                    }))
        }
    }

    private final class Sources: ChatSourceMaking {
        private let made = Mutex<[Source]>([])
        var all: [Source] { made.withLock { $0 } }

        func source(for session: ChatSessionRef, startOffset: Int64) -> any ChatSource {
            let source = Source(session)
            made.withLock { $0.append(source) }
            return source
        }
    }

    /// The files of the subagents.
    private final class Files: Sendable {
        struct State {
            var asked: [ChatSubagentRequest] = []
            var made: [Source] = []
            var ended = 0
            var isMissing = false
        }
        private let state = Mutex(State())
        var asked: [ChatSubagentRequest] { state.withLock { $0.asked } }
        var made: [Source] { state.withLock { $0.made } }
        var ended: Int { state.withLock { $0.ended } }
        var isMissing: Bool {
            get { state.withLock { $0.isMissing } }
            set { state.withLock { $0.isMissing = newValue } }
        }

        func open(_ request: ChatSubagentRequest) -> (any ChatSource)? {
            let source = Source(
                ChatSessionRef(
                    program: request.parent.program,
                    sessionID: request.subagent.agentID ?? "child", fileURL: URL(filePath: "/x")))
            source.input.onTermination = { [weak self] _ in self?.state.withLock { $0.ended += 1 } }
            return state.withLock {
                $0.asked.append(request)
                guard !$0.isMissing else { return nil }
                $0.made.append(source)
                return source
            }
        }
    }

    private final class Finder: ChatSessionFinding {
        private let result: Mutex<ChatSessionLookup>
        init(_ result: ChatSessionLookup) { self.result = Mutex(result) }
        func set(_ value: ChatSessionLookup) { result.withLock { $0 = value } }
        func find(_ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?) async
            -> ChatSessionLookup
        { result.withLock { $0 } }
    }

    @MainActor
    private final class Reports { var values: [UUID: AgentChatWork] = [:] }

    @MainActor
    private final class Rig {
        let files = Files()
        let sources = Sources()
        let finder: Finder
        let coordinator: ChatFeedCoordinator
        var signal: ChatTerminalSignal
        let viewer = UUID()
        var model: ChatConversationModel { coordinator.model }

        let reports = Reports()

        init(_ program: ChatProgram = .claudeCode, processStart: Date? = nil) async throws {
            finder = Finder(.found(Self.session("a", program)))
            var parts = ChatFeedParts(finder: finder)
            parts.agentProcesses = { shell, _ in [shell] }
            parts.sources = sources
            parts.retryDelay = { _ in .milliseconds(1) }
            parts.subagentSource = { [files] in files.open($0) }
            parts.grokFacts = { _ in AsyncStream { $0.finish() } }
            parts.processStart = { _ in processStart }
            parts.reportWork = { [reports] in reports.values[$1] = $0 }
            signal = ChatTerminalSignal(
                controllerID: UUID(), shellProcessID: 100, program: program)
            coordinator = ChatFeedCoordinator(board: CanvasID(), card: CanvasCardID(), parts: parts)
            coordinator.update(signal)
            let sources = sources
            try await until("the session") { sources.all.count == 1 }
        }

        static func session(_ id: String, _ program: ChatProgram) -> ChatSessionRef {
            ChatSessionRef(program: program, sessionID: id, fileURL: URL(filePath: "/x/\(id)"))
        }

        var subagents: [ChatSubagent] {
            model.events.compactMap { event in
                if case .subagent(let subagent) = event.kind { subagent } else { nil }
            }
        }

        func activity(_ callID: String) -> ChatSubagentActivity? {
            model.subagentActivity(.init(sessionID: "a", callID: callID))
        }
    }

    private static func subagent(
        _ callID: String, _ state: ChatSubagent.State = .working, result: String? = nil,
        digest: String? = nil
    ) -> ChatEvent.Kind {
        .subagent(
            ChatSubagent(
                callID: callID, agentID: digest == nil ? "id-\(callID)" : nil, name: callID,
                state: state, result: result.map { ChatStepResult(text: $0) },
                promptDigest: digest))
    }

    private static func step(_ callID: String, _ summary: String = "", result: String? = nil)
        -> ChatEvent.Kind
    {
        .step(
            ChatStep(
                callID: callID, toolName: "Bash", summary: summary,
                result: result.map { ChatStepResult(text: $0) }))
    }

    // MARK: Reports

    @Test("The reports of one subagent are one event, and a report keeps the earlier result")
    func reports() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        rig.sources.all[0].send([
            Self.subagent("one"), Self.subagent("two"), .agentReply(text: "They work"),
            Self.subagent("one", result: "Report"), Self.subagent("one", .done),
        ])
        try await until("the reports") { rig.model.events.count == 3 }
        #expect(rig.subagents.map(\.state) == [.done, .working])
        #expect(rig.subagents[0].result?.text == "Report")
        #expect(rig.model.events.map(\.order) == rig.model.events.map(\.order).sorted())
        #expect(rig.model.runningWork.subagents == 1)
    }

    @Test("The state of the agent gets what still runs, and which subagents ended")
    func reportsWork() async throws {
        let rig = try await Rig()
        let id = rig.signal.controllerID
        rig.sources.all[0].send([
            Self.subagent("one"), Self.subagent("two"), Self.subagent("one", .stopped),
        ])
        try await until("the reports") { rig.model.runningWork.subagents == 1 }
        #expect(
            rig.reports.values[id]
                == AgentChatWork(work: .init(subagents: 1), endedSubagents: ["id-one"]))
        rig.coordinator.stop()
        #expect(rig.reports.values[id] == nil)
    }

    @Test("A subagent of an earlier run of the program does not run any more")
    func earlierProgram() async throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let rig = try await Rig(processStart: start)
        defer { rig.coordinator.stop() }
        rig.sources.all[0].send(
            [Self.subagent("one"), .agentReply(text: "It works")], at: start - 1)
        try await until("the reports") { rig.model.events.count == 2 }
        #expect(rig.model.runningWork.isEmpty)
        #expect(rig.subagents.map(\.isCutOff) == [true])
        // Nobody saw its end, so the hooks can still count it.
        #expect(rig.model.endedSubagents.isEmpty)
    }

    @Test("When the agent stops, a working subagent is stopped, and a late report still counts")
    func agentStops() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        let source = rig.sources.all[0]
        source.send([Self.subagent("one"), Self.subagent("two", .done)])
        try await until("the reports") { rig.model.runningWork.subagents == 1 }
        rig.signal.shellProcessID = nil
        rig.coordinator.update(rig.signal)
        #expect(rig.model.runningWork.subagents == 0)
        #expect(rig.subagents.map(\.state) == [.stopped, .done])
        #expect(rig.subagents.map(\.isCutOff) == [true, false])
        source.send([Self.subagent("one", .done, result: "Late")], from: 5)
        try await until("the late report") { rig.subagents[0].state == .done }
        #expect(!rig.subagents[0].isCutOff && rig.subagents[0].result?.text == "Late")
    }

    @Test("A new session ends the subagents of the old one")
    func newSession() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        rig.sources.all[0].send([Self.subagent("one")])
        try await until("the report") { rig.model.runningWork.subagents == 1 }
        rig.finder.set(.found(Rig.session("b", .claudeCode)))
        rig.signal.isProducingOutput = true
        rig.coordinator.update(rig.signal)
        try await until("the second session") { rig.sources.all.count == 2 }
        #expect(rig.subagents.map(\.isCutOff) == [true])
        // The same call id in another session is another subagent.
        rig.sources.all[1].send([Self.subagent("one")])
        try await until("the new report") { rig.subagents.count == 2 }
        #expect(rig.subagents.map(\.state) == [.stopped, .working])
    }

    // MARK: Files

    @Test("No file is read until a view shows the conversation, and then only the needed ones")
    func onlyWhatShows() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        let working = (0..<5).map { Self.subagent("w\($0)") }
        rig.sources.all[0].send([Self.subagent("old", .done)] + working)
        try await until("the reports") { rig.model.runningWork.subagents == 5 }
        #expect(rig.files.asked.isEmpty)

        rig.model.followSubagents(open: [], viewer: rig.viewer)
        try await until("the working ones") { rig.files.asked.count == 3 }
        #expect(Set(rig.files.asked.map(\.subagent.name)) == ["w2", "w3", "w4"])
        #expect(rig.files.asked.allSatisfy { $0.follows })

        let key = ChatSubagentKey(sessionID: "a", callID: "old")
        rig.model.followSubagents(open: [key], viewer: rig.viewer)
        try await until("the open one") { rig.files.asked.count == 4 }
        #expect(rig.files.asked[3].subagent.name == "old" && !rig.files.asked[3].follows)

        // A second window keeps them when the first one goes.
        let second = UUID()
        rig.model.followSubagents(open: [], viewer: second)
        rig.model.followSubagents(open: nil, viewer: rig.viewer)
        try await until("the closed row") { rig.files.ended == 1 }
        rig.model.followSubagents(open: nil, viewer: second)
        try await until("all files closed") { rig.files.ended == 4 }
        #expect(rig.model.subagentSteps?.feedCount == 0)
        #expect(rig.model.subagentSteps?.activities.isEmpty == true)
    }

    @Test("A working subagent shows its steps, and its file is read once more at the end")
    func steps() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        rig.model.followSubagents(open: [], viewer: rig.viewer)
        rig.sources.all[0].send([Self.subagent("one")])
        try await until("the file") { rig.files.made.count == 1 }
        rig.files.made[0].send([
            .userMessage(text: "Do it", attachments: []), Self.step("s1", "ls"),
            Self.step("s1", "ls", result: "a"), Self.subagent("inner", .done, result: "Fine"),
        ])
        try await until("the steps") { rig.activity("one")?.steps.count == 2 }
        #expect(rig.activity("one")?.steps[0].result?.text == "a")
        #expect(rig.activity("one")?.lastStep?.subagentLabel == "inner")
        #expect(rig.activity("one")?.lastStep?.summary == "done")

        let key = ChatSubagentKey(sessionID: "a", callID: "one")
        rig.model.followSubagents(open: [key], viewer: rig.viewer)
        rig.sources.all[0].send([Self.subagent("one", .done)], from: 9)
        try await until("the second read") { rig.files.made.count == 2 }
        // The steps stay until the second read has all of them.
        rig.files.made[1].send([Self.step("s1", "ls")])
        #expect(rig.activity("one")?.steps.count == 2)
        rig.files.made[1].send([Self.step("s2"), Self.step("s3")], from: 1)
        rig.files.made[1].input.finish()
        try await until("all steps") { rig.activity("one")?.steps.count == 3 }
    }

    @Test("A file that is not there is looked for a limited number of times")
    func missingFile() async throws {
        let rig = try await Rig()
        defer { rig.coordinator.stop() }
        rig.files.isMissing = true
        rig.model.followSubagents(open: [], viewer: rig.viewer)
        rig.sources.all[0].send([Self.subagent("one")])
        let most = ChatSubagentSteps.attemptLimit + 1
        try await until("the attempts") { rig.files.asked.count == most }
        // Another line does not start it again.
        rig.sources.all[0].send([.agentReply(text: "Hi")], from: 5)
        try await until("the reply") { rig.model.events.count == 2 }
        #expect(rig.files.asked.count == most)
    }

    @Test("Grok Build in the background: the file of the subagent has the end and the result")
    func grokBackground() async throws {
        let rig = try await Rig(.grokBuild)
        defer { rig.coordinator.stop() }
        let keys = ["one", "two"].map { ChatSubagentKey(sessionID: "a", callID: $0) }
        rig.model.followSubagents(open: Set(keys), viewer: rig.viewer)
        rig.sources.all[0].send([
            Self.subagent("one", digest: "same"), Self.subagent("two", digest: "same"),
        ])
        try await until("the files") { rig.files.made.count == 2 }
        let asked = rig.files.asked
        #expect(
            Dictionary(uniqueKeysWithValues: asked.map { ($0.subagent.name, $0.rank) })
                == ["one": 0, "two": 1])
        let index = try #require(asked.firstIndex { $0.subagent.name == "two" })
        rig.files.made[index].send([.agentReply(text: "Found it"), .subagent(.ownEnd())])
        try await until("the end") { rig.model.runningWork.subagents == 1 }
        #expect(rig.subagents.map(\.state) == [.working, .done])
        #expect(rig.activity("two")?.reply?.text == "Found it")
    }

    @Test("The steps of one subagent have a limit in number and in size")
    func bounds() {
        var builder = ChatSubagentStepBuilder(program: .claudeCode)
        let count = ChatSubagentStepBuilder.stepLimit + 5
        let long = String(repeating: "é", count: ChatSubagentStepBuilder.textBytes)
        // Each step comes twice: the call, then its result.
        let events = (0..<count * 2).map { line in
            ChatEvent(
                id: .init(sessionID: "s", line: UInt64(line)), order: UInt64(line),
                timestamp: nil,
                kind: Self.step("\(line / 2)", result: line.isMultiple(of: 2) ? nil : long))
        }
        builder.add(.appended(events))
        #expect(builder.activity.steps.count == ChatSubagentStepBuilder.stepLimit)
        #expect(builder.activity.earlierCount == 5)
        #expect(builder.activity.lastStep?.result?.isTruncated == true)
        #expect(
            builder.activity.steps.allSatisfy {
                ($0.result?.text.utf8.count ?? 0) <= ChatSubagentStepBuilder.textBytes + 3
            })
        // A late result of a step that is gone does not come back.
        builder.add(.appended([events[1]]))
        #expect(builder.activity.steps.last?.callID == "\(count - 1)")
        #expect(builder.activity.reply == nil)
        builder.add(.reset)
        #expect(builder.activity == ChatSubagentActivity())
    }
}
