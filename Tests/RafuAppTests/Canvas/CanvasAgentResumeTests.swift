import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Keeps the rows in memory. No test opens the app data or a home folder.
actor MemoryResumeStore: ChatResumeStore {
    private(set) var rows: [ChatResumePointer]

    init(_ rows: [ChatResumePointer] = []) { self.rows = rows }

    func resumePointers(boardID: UUID) -> [ChatResumePointer] {
        rows.filter { $0.boardID == boardID }
    }

    func save(_ pointer: ChatResumePointer) {
        removeResumePointer(
            boardID: pointer.boardID, cardID: pointer.cardID, program: pointer.program)
        rows.append(pointer)
    }

    func removeResumePointer(boardID: UUID, cardID: UUID, program: ChatProgram) {
        rows.removeAll {
            $0.boardID == boardID && $0.cardID == cardID && $0.program == program
        }
    }

    func removeBoard(_ boardID: UUID) { rows.removeAll { $0.boardID == boardID } }
}

@Suite("The plan of an explicit start")
struct CanvasAgentResumePlanTests {
    private static let id = "0199f0a1-0000-7000-8000-00000000000a"

    private func facts(_ program: ChatProgram, id: String = id) -> CanvasAgentResumePlan.Facts {
        CanvasAgentResumePlan.Facts(
            pointer: ChatResumePointer(
                boardID: UUID(), cardID: UUID(), program: program, sessionID: id, folder: "/work",
                account: ChatResumePointer.defaultAccount, savedAt: Date()),
            startFolder: "/work/")
    }

    @Test("One plain line for each program, with no model, effort or mode option")
    func lines() {
        let lines = ChatProgram.allCases.map { program -> String? in
            guard case .resume(_, let line) = CanvasAgentResumePlan.make(facts(program)) else {
                return nil
            }
            #expect(CanvasAgentResumePlan.isResumeLine(line, of: program))
            return line
        }
        #expect(
            lines == [
                "claude --resume \(Self.id)", "codex resume \(Self.id)",
                "agy --conversation=\(Self.id)", "grok --resume \(Self.id)",
            ])
        #expect(lines.last??.split(separator: " ").count == 3)
        #expect(!CanvasAgentResumePlan.isResumeLine("claude 'Fix it'", of: .claudeCode))
    }

    @Test("The chosen model and effort go on the line. Grok Build keeps its three words")
    func linesWithChoice() {
        func line(_ program: ChatProgram, _ request: CanvasAgentConfigureRequest) -> String? {
            var facts = facts(program)
            facts.request = request
            guard case .resume(_, let line) = CanvasAgentResumePlan.make(facts) else { return nil }
            #expect(CanvasAgentResumePlan.isResumeLine(line, of: program))
            return line
        }
        let request = CanvasAgentConfigureRequest(model: "m-1", effort: "high")
        #expect(
            ChatProgram.allCases.map { line($0, request) } == [
                "claude --resume \(Self.id) --model m-1 --effort high",
                "codex resume \(Self.id) -c 'model=\"m-1\"' -c 'model_reasoning_effort=\"high\"'",
                "agy --conversation=\(Self.id) --model m-1 --effort high",
                "grok --resume \(Self.id)",
            ])
        // A value outside the list gives the plain line.
        #expect(line(.claudeCode, .init(model: "a; rm")) == "claude --resume \(Self.id)")
        // A choice never has a mode here: it would end the link of Codex.
        #expect(
            line(.codex, .init(model: "m-1", mode: "full"))
                == "codex resume \(Self.id) -c 'model=\"m-1\"'")
        #expect(
            CanvasCodexResume.boundThread(["resume", Self.id, "-c", "model=\"m-1\""]) == Self.id)
    }

    @Test("Each reason blocks the resume, and only a missing record starts a new conversation")
    func reasons() {
        var facts = facts(.claudeCode)
        func reason(_ change: (inout CanvasAgentResumePlan.Facts) -> Void) -> CanvasAgentResumePlan
        {
            var changed = facts
            change(&changed)
            return CanvasAgentResumePlan.make(changed)
        }
        #expect(reason { $0.pointer = nil } == .newConversation)
        #expect(reason { $0.folderIsUsable = false } == .blocked(.folderMissing))
        #expect(reason { $0.startFolder = "/work/sub" } == .blocked(.otherFolder))
        #expect(reason { $0.startFolder = nil } == .blocked(.otherFolder))
        #expect(reason { $0.account = UUID().uuidString } == .blocked(.otherAccount))
        #expect(reason { $0.isOpenElsewhere = true } == .blocked(.openElsewhere))
        #expect(reason { $0.hasFile = false } == .blocked(.fileMissing))
        facts = self.facts(.codex, id: "a; rm -rf b")
        #expect(CanvasAgentResumePlan.make(facts) == .blocked(.unsafeID))
        #expect(
            CanvasAgentResumePlan.Reason.allCases.allSatisfy {
                $0.text.contains(ChatAgentActions.newConversationTitle)
            })
    }

    @Test("The button of a card names the program, and full access only for Codex")
    func titles() {
        func title(_ cli: ConductorCLIID, _ resumes: Bool, _ full: Bool = false) -> String {
            CanvasAgentStartText.title(cli: cli, resumes: resumes, hasFullAccess: full)
        }
        #expect(title(.claudeCode, true) == "Resume Claude Code")
        #expect(title(.claudeCode, false) == "Start Claude Code")
        #expect(title(.codex, true, true) == "Resume Codex (Full access)")
        #expect(title(.codex, false, true) == "Start Codex")
    }
}

@Suite("Resume the last conversation of an agent node")
@MainActor
struct CanvasAgentResumeTests {
    private final class World {
        var removedViews: [CanvasID] = []
        var live: [UUID: String] = [:]
        var terminals: [ChatTerminalSignal] = []
        var hasFile = true
        var isInFront = true
        var steps = 0
    }

    private let fixture: CanvasAgentProfileBoard
    private let records = ChatStartRecords()
    private let choices = ChatAgentSettingsStore()
    private let world = World()
    private let store = MemoryResumeStore()
    private let resumes: CanvasAgentResumes

    init() async throws {
        fixture = try await CanvasAgentProfileBoard()
        fixture.session.canvasResources[fixture.board.id]?.present(owner: UUID(), as: .chatPanel)
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { [world] signal, _ in world.live[signal.controllerID] }
        parts.hasFile = { [world] _, _, _ in world.hasFile }
        parts.terminals = { [world] in world.terminals }
        let root = try #require(fixture.session.rootURL)
        parts.folder = { _ in root.path }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: root, codexHomeDirectory: root)
        parts.removeViews = { [world] in world.removedViews.append($0) }
        resumes = CanvasAgentResumes(store: store, parts: parts)
    }

    private var check: ChatAgentActions.ResumeCheck {
        ChatAgentActions.ResumeCheck(
            step: { [world] in
                world.steps += 1
                await Task.yield()
            }, isInFront: { [world] _, _ in world.isInFront })
    }

    private func addAgent(_ cli: ConductorCLIID = .antigravity, hasTerminal: Bool = true) throws
        -> CanvasCardID
    {
        let board = fixture.board
        let card =
            hasTerminal
            ? try #require(fixture.session.addCanvasStoppedTerminal(board.id))
            : try board.add(title: "Neon", content: .terminal(groupID: TerminalGroupID()))
        board.refreshResources { document in
            for index in document.cards.indices where document.cards[index].id == card {
                document.cards[index].startedBy = .user(cli)
            }
        }
        return card
    }

    private func agent(_ card: CanvasCardID) throws -> ChatAgentEntry {
        try #require(
            ChatBoardAgentDirectory().agents(on: fixture.board, session: fixture.session)
                .first { $0.id == card })
    }

    private func pointer(
        _ card: CanvasCardID, _ program: ChatProgram = .antigravity, id: String = "conv-1",
        folder: String? = nil
    ) -> ChatResumePointer {
        ChatResumePointer(
            boardID: fixture.board.id.rawValue, cardID: card.rawValue, program: program,
            sessionID: id, folder: folder ?? fixture.session.rootURL?.path ?? "",
            account: ChatResumePointer.defaultAccount, savedAt: Date())
    }

    private func start(_ card: CanvasCardID, _ mode: ChatAgentActions.Mode = .resume) throws -> Bool
    {
        ChatAgentActions.start(
            try agent(card), on: fixture.board, session: fixture.session, mode: mode,
            records: records, choices: choices, check: check)
    }

    private func lines(_ card: CanvasCardID) -> [String] {
        fixture.board.pendingTerminalLines[card]?.map(\.text) ?? []
    }

    @MainActor private final class TypedLines { var all: [String] = [] }

    /// No shell runs: `typed` keeps each line that Rafu would type.
    private func run(
        _ body: @MainActor (_ typed: TypedLines) async throws -> Void
    ) async throws {
        let typed = TypedLines()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.all.append(line)
                return true
            })
        try await CanvasAgentResumes.$override.withValue(resumes) {
            try await CanvasTerminalStarter.$confirmSteps.withValue(1) {
                try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
                    try await body(typed)
                }
            }
        }
    }

    @Test("Start continues the last conversation with one line", arguments: [true, false])
    func resumesOnStart(hasTerminal: Bool) async throws {
        let card = try addAgent(hasTerminal: hasTerminal)
        await store.save(pointer(card))
        try await run { typed async throws in
            #expect(try start(card))
            // A second press does nothing.
            #expect(try !start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all == ["agy --conversation=conv-1"])
            #expect(records[card]?.giveUpReason == nil)
            #expect(
                ChatAgentActions.startHelp(try agent(card), on: fixture.board).hasSuffix(
                    ChatAgentActions.resumes))
        }
        #expect(await store.rows.count == 1)
    }

    @Test("A stopped card tells the age of its last conversation, and not when Rafu saw it first")
    func lastActivity() async throws {
        let card = try addAgent()
        let board = fixture.board.id
        let write = Date(timeIntervalSince1970: 2_000)
        var parts = CanvasAgentResumes.Parts()
        parts.file = { _, _, _ in URL(filePath: "/dev/null") }
        parts.lastWrite = { _ in write }
        let resumes = CanvasAgentResumes(store: store, parts: parts)
        func activity(_ card: CanvasCardID) -> CanvasAgentResumes.LastActivity {
            resumes.lastActivity(board: board, card: card, program: .antigravity)
        }
        await store.save(
            ChatResumePointer(
                boardID: board.rawValue, cardID: card.rawValue, program: .antigravity,
                sessionID: "conv-1", folder: "/", account: ChatResumePointer.defaultAccount,
                savedAt: Date(timeIntervalSince1970: 1_000)))
        #expect(activity(card) == .unknown)
        let new = try addAgent()
        for card in [card, new] {
            await resumes.prepareLastActivity(board: board, card: card, program: .antigravity)
        }
        #expect(activity(card) == .date(write))
        #expect(activity(new) == .noConversation)
    }

    @Test("A resume that does not work types nothing more and holds the messages")
    func failedResume() async throws {
        let card = try addAgent()
        await store.save(pointer(card))
        world.isInFront = false
        try await run { typed async throws in
            #expect(try start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all == ["agy --conversation=conv-1"])
            #expect(lines(card).isEmpty)
            #expect(records[card]?.giveUpReason == CanvasAgentResumePlan.failed)
            #expect(records[card]?.isResumeFailure == true)
        }
        // The record stays: only the user can give it up.
        #expect(await store.rows.count == 1)
        #expect(world.steps >= ChatAgentActions.agentSteps)
    }

    @Test("A conversation that cannot continue starts nothing")
    func blocked() async throws {
        let card = try addAgent()
        await store.save(pointer(card))
        world.hasFile = false
        try await run { typed async throws in
            #expect(try start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all.isEmpty && lines(card).isEmpty)
            #expect(try agent(card).runState == .stopped)
            #expect(
                records[card]?.giveUpReason == CanvasAgentResumePlan.Reason.fileMissing.text)
        }
    }

    @Test("Start New Conversation types the plain line and forgets the last one")
    func newConversation() async throws {
        let card = try addAgent()
        await store.save(pointer(card))
        await store.save(pointer(card, .codex, id: "other"))
        try await run { typed async throws in
            await resumes.waitForRows(of: fixture.board.id)
            #expect(ChatAgentActions.resumesLast(try agent(card), on: fixture.board))
            #expect(try start(card, .newConversation))
            #expect(await waitUntil { typed.all == ["agy"] })
            #expect(
                await waitUntil {
                    resumes.pointer(board: fixture.board.id, card: card, program: .antigravity)
                        == nil
                })
        }
        #expect(await waitUntil { await store.rows.map(\.sessionID) == ["other"] })
    }

    @Test("A start that types nothing keeps the chosen model, and the next one types it")
    func chosenModel() async throws {
        let card = try addAgent(.claudeCode)
        await store.save(pointer(card, .claudeCode))
        let choice = CanvasAgentConfigureRequest(model: "opus")
        choices.setNextStart(choice, for: card, on: fixture.board.id, cli: .claudeCode)
        try await run { typed async throws in
            world.hasFile = false
            #expect(try start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all.isEmpty)
            #expect(choices.nextStart(for: card, cli: .claudeCode) == choice)
            world.hasFile = true
            #expect(try start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all == ["claude --resume conv-1 --model opus"])
            #expect(choices.nextStart(for: card, cli: .claudeCode) == nil)
        }
    }

    @Test(
        "Start keeps a Fast Codex conversation fast, and the choice of the user wins",
        arguments: [nil, CodexSpeed.normal])
    func keepsSpeed(choice speed: CodexSpeed?) async throws {
        let id = "0199f0a1-0000-7000-8000-00000000000a"
        let root = try #require(fixture.session.rootURL)
        let day = root.appending(path: "sessions/2026/12/25")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let line =
            #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"m-1","service_tier":"priority"}}}"#
        try Data((line + "\n").utf8).write(to: day.appending(path: "rollout-1-\(id).jsonl"))
        let card = try addAgent(.codex)
        await store.save(pointer(card, .codex, id: id))
        if let speed {
            choices.setNextStart(
                .init(speed: speed), for: card, on: fixture.board.id, cli: .codex)
        }
        try await CodexSpeedStore.$override.withValue(CodexSpeedStore(catalog: .empty)) {
            try await run { typed async throws in
                #expect(try start(card))
                #expect(await waitUntil { !records.isStarting(card) })
                let token = speed == nil ? "fast" : "default"
                #expect(typed.all == ["codex resume \(id) -c 'service_tier=\"\(token)\"'"])
            }
        }
    }

    @Test("Start New Conversation types the chosen model")
    func newConversationWithModel() async throws {
        let card = try addAgent(.claudeCode)
        await store.save(pointer(card, .claudeCode))
        choices.setNextStart(
            .init(model: "opus"), for: card, on: fixture.board.id, cli: .claudeCode)
        try await run { typed async throws in
            await resumes.waitForRows(of: fixture.board.id)
            #expect(try start(card, .newConversation))
            #expect(await waitUntil { typed.all == ["claude --model opus"] })
            #expect(await waitUntil { choices.nextStart(for: card, cli: .claudeCode) == nil })
        }
    }

    @Test("An old start line that waits does not run beside the resume")
    func staleLines() async throws {
        let card = try addAgent()
        await store.save(pointer(card))
        _ = fixture.board.queueTerminalLine("agy", for: card)
        _ = fixture.board.queueTerminalLine("agy --conversation=older", for: card)
        try await run { typed async throws in
            #expect(try start(card))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(typed.all == ["agy --conversation=conv-1"])
        }
    }

    @Test("Two live terminals never get one conversation")
    func openElsewhere() async throws {
        let (card, other) = (try addAgent(), try addAgent())
        await store.save(pointer(card))
        await store.save(pointer(other))
        let root = try #require(fixture.session.rootURL?.path)
        func plan(_ card: CanvasCardID) async -> CanvasAgentResumePlan {
            await resumes.plan(
                at: CanvasAgentProfilePlace(
                    board: fixture.board, card: card, session: fixture.session),
                program: .antigravity, folderIsUsable: { _ in true }, startFolder: { _ in root })
        }
        // Both starts at one time: the second one sees the claim of the first.
        guard case .resume(let first, _) = await plan(card) else {
            Issue.record("The first start has no resume")
            return
        }
        #expect(await plan(other) == .blocked(.openElsewhere))
        resumes.release(first)
        // Then a terminal shows the conversation.
        var signal = ChatTerminalSignal(controllerID: UUID())
        signal.program = .antigravity
        world.terminals = [signal]
        world.live[signal.controllerID] = "conv-1"
        #expect(await plan(other) == .blocked(.openElsewhere))
        world.terminals = []
        guard case .resume = await plan(other) else {
            Issue.record("The conversation is free again")
            return
        }
    }

    @Test("The recorder keeps the newest conversation of each program, and not an empty one")
    func recorder() async throws {
        let card = fixture.lead.id
        let place = fixture.place
        var signal = ChatTerminalSignal(controllerID: UUID())
        signal.shellProcessID = 42
        signal.program = .claudeCode
        func record() async { await resumes.record(signal, at: place, account: "default") }
        await record()
        #expect(await store.rows.isEmpty)
        for id in ["first", "after-clear"] {
            world.live[signal.controllerID] = id
            await record()
        }
        #expect(await store.rows.map(\.sessionID) == ["after-clear"])
        signal.program = .codex
        world.live[signal.controllerID] = "a thread; with a bad id"
        await record()
        #expect(await store.rows.count == 1)
        world.live[signal.controllerID] = "thread"
        await record()
        #expect(resumes.lastProgram(board: place.board, card: card) == .codex)
        #expect(await store.rows.count == 2)
        // A copy of the board has the same cards and another id.
        #expect(resumes.pointer(board: CanvasID(), card: card, program: .codex) == nil)
        #expect(world.removedViews.isEmpty)
        await resumes.removeBoard(place.board)
        #expect(await store.rows.isEmpty)
        #expect(world.removedViews == [place.board])
        #expect(resumes.lastProgram(board: place.board, card: card) == nil)
    }

    @Test("The recorder and the check of a saved row take the background conversation")
    func backgroundConversation() async throws {
        let start = "11111111-1111-4111-8111-111111111111"
        let shown = "a1b2c3d4-2222-4222-8222-222222222222"
        let root = try #require(fixture.session.rootURL)
        let message = #"{"type":"user","message":{"content":"Made up"}}"#
        let project = root.appending(path: "projects/-made-up")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let opening =
            #"{"type":"system","subtype":"local_command","isSidechain":false,"sessionId":"\#(start)","commandRun":{"command":"resume","args":""},"content":"<local-command-stdout>Opening \"Made up\", running in the background (a1b2c3d4)</local-command-stdout>"}"#
        for (id, line) in [(start, opening), (shown, message)] {
            try Data((line + "\n").utf8).write(to: project.appending(path: "\(id).jsonl"))
        }
        var parts = CanvasAgentResumes.Parts()
        parts.terminals = { [] }
        parts.folder = { _ in root.path }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: root.appending(path: "projects"), codexHomeDirectory: root)
        let place = fixture.place
        let card = fixture.lead.id

        // A row that an older Rafu saved names the start session.
        await store.save(pointer(card, .claudeCode, id: start))
        let old = CanvasAgentResumes(store: store, parts: parts)
        await old.prepare(board: place.board, card: card, program: .claudeCode)
        #expect(
            old.pointer(board: place.board, card: card, program: .claudeCode)?.sessionID == shown)
        #expect(await store.rows.map(\.sessionID) == [shown])

        // A live terminal records what it shows. The start session has no message,
        // so also when the live link is gone it gives the conversation behind it.
        let live = CanvasAgentResumes(store: store, parts: parts)
        var signal = ChatTerminalSignal(controllerID: UUID())
        signal.shellProcessID = 42
        signal.program = .claudeCode
        for (background, saved, line) in [
            (nil, shown, nil), (shown, shown, nil), (nil, start, message),
        ] {
            if let line {
                try Data((opening + "\n" + line + "\n").utf8).write(
                    to: project.appending(path: "\(start).jsonl"))
            }
            signal.setClaudeSession(own: start, shown: background, stateOf: start)
            await live.record(signal, at: place, account: "default")
            #expect(await store.rows.map(\.sessionID) == [saved])
        }
    }

    @Test("A stopped terminal where the user typed the program is an agent again")
    func handTypedAgent() async throws {
        let card = try #require(fixture.session.addCanvasStoppedTerminal(fixture.board.id))
        await store.save(pointer(card, .claudeCode))
        try await run { _ async throws in
            #expect(
                !ChatBoardAgentDirectory().agents(on: fixture.board, session: fixture.session)
                    .contains { $0.id == card })
            await resumes.waitForRows(of: fixture.board.id)
            #expect(try agent(card).cli == .claudeCode)
            #expect(ChatAgentActions.canStart(try agent(card), records: records))
        }
    }
}

/// The files are in a temporary folder, laid out like the folder of Grok Build.
@Suite("Grok Build writes an empty session at its start")
@MainActor
struct CanvasEmptySessionResumeTests {
    private actor IndexStore: ChatIndexStore {
        private var rows: [ChatIndexSession] = []

        func sessions(boardID: UUID, cardID: UUID) -> [ChatIndexSession] {
            rows.filter { $0.boardID == boardID && $0.cardID == cardID }
        }
        func save(_ session: ChatIndexSession) { rows.append(session) }
        func readMark(boardID: UUID, cardID: UUID) -> ChatIndexReadMark? { nil }
        func save(_ mark: ChatIndexReadMark) {}
        func removeBoard(_ boardID: UUID) {}
    }

    @MainActor private final class Live { var id: String? }

    private static let old = "bbbbbbbb-1111-4111-8111-111111111111"
    private static let new = "bbbbbbbb-2222-4222-8222-222222222222"

    private let fixture: CanvasAgentProfileBoard
    private let store = MemoryResumeStore()
    private let index = IndexStore()
    private let live = Live()
    private let grok: URL
    private let parts: CanvasAgentResumes.Parts
    private let resumes: CanvasAgentResumes

    init() async throws {
        fixture = try await CanvasAgentProfileBoard()
        let root = try #require(fixture.session.rootURL)
        grok = root.appending(path: "grok-home")
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { [live] _, _ in live.id }
        parts.terminals = { [] }
        parts.folder = { _ in "/work" }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: root, codexHomeDirectory: root, grokDirectory: grok)
        self.parts = parts
        resumes = CanvasAgentResumes(store: store, index: index, parts: parts)
    }

    private var board: CanvasID { fixture.board.id }
    private var card: CanvasCardID { fixture.lead.id }

    @discardableResult
    private func transcript(_ id: String, _ text: String) throws -> URL {
        let folder = grok.appending(path: "projects/work/agent-transcripts/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "\(id).jsonl")
        try Data(text.utf8).write(to: file)
        return file
    }

    private func meta(_ id: String) throws {
        let folder = grok.appending(path: "sessions/\(id)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text =
            #"{"schemaVersion":1,"sessionId":"\#(id)","updatedAtMs":5,"workspacePaths":["/work"]}"#
        try Data(text.utf8).write(to: folder.appending(path: "meta.json"))
    }

    private func row(
        _ id: String, _ file: URL, seen: TimeInterval, supersededBy: String? = nil,
        program: ChatProgram = .grokBuild
    ) async {
        await index.save(
            ChatIndexSession(
                boardID: board.rawValue, cardID: card.rawValue, program: program,
                sessionID: id, filePath: file.path(percentEncoded: false), readOffset: 0,
                fileSize: 0, modifiedAt: Date(timeIntervalSince1970: seen),
                firstSeenAt: Date(timeIntervalSince1970: seen),
                lastSeenAt: Date(timeIntervalSince1970: seen), supersededBy: supersededBy))
    }

    private func pointer(
        _ id: String, card: CanvasCardID? = nil, program: ChatProgram = .grokBuild
    ) -> ChatResumePointer {
        ChatResumePointer(
            boardID: board.rawValue, cardID: (card ?? self.card).rawValue, program: program,
            sessionID: id, folder: "/work", account: ChatResumePointer.defaultAccount,
            savedAt: Date(timeIntervalSince1970: 9_000))
    }

    private func prepared() async -> ChatResumePointer? {
        await resumes.prepare(board: board, card: card, program: .grokBuild)
        return resumes.pointer(board: board, card: card, program: .grokBuild)
    }

    private func record(_ id: String) async {
        live.id = id
        var signal = ChatTerminalSignal(controllerID: UUID())
        signal.shellProcessID = 42
        signal.program = .grokBuild
        await resumes.record(
            signal, at: fixture.place, account: ChatResumePointer.defaultAccount)
    }

    @Test("An empty session does not replace the pointer, and its first message does")
    func emptyIsNotRecorded() async throws {
        try transcript(Self.old, "one")
        try transcript(Self.new, "")
        await record(Self.old)
        await record(Self.new)
        #expect(await store.rows.map(\.sessionID) == [Self.old])
        try transcript(Self.new, "one")
        await record(Self.new)
        #expect(await store.rows.map(\.sessionID) == [Self.new])
        // The user types /resume in Grok Build and takes the older chat.
        await record(Self.old)
        #expect(await store.rows.map(\.sessionID) == [Self.old])
        #expect(
            resumes.pointer(board: board, card: card, program: .grokBuild)?.sessionID == Self.old)
    }

    @Test("A saved pointer to an empty session goes back to the older chat")
    func emptyPointerIsRepaired() async throws {
        try meta(Self.old)
        await row(Self.old, try transcript(Self.old, "one"), seen: 1, supersededBy: Self.new)
        await row(Self.new, try transcript(Self.new, ""), seen: 2)
        await store.save(pointer(Self.new))
        #expect(await prepared()?.sessionID == Self.old)
        #expect(await store.rows.map(\.sessionID) == [Self.old])
        #expect(await store.rows.first?.folder == "/work")
        let plan = await resumes.plan(
            at: fixture.place, program: .grokBuild, folderIsUsable: { _ in true },
            startFolder: { _ in "/work" })
        guard case .resume(_, let line) = plan else {
            Issue.record("The older chat does not resume: \(plan)")
            return
        }
        #expect(line == "grok --resume \(Self.old)")
    }

    @Test("A saved pointer to an empty session with no older chat starts new")
    func emptyPointerIsRemoved() async throws {
        await row(Self.new, try transcript(Self.new, ""), seen: 2)
        await store.save(pointer(Self.new))
        let plan = await resumes.plan(
            at: fixture.place, program: .grokBuild, folderIsUsable: { _ in true },
            startFolder: { _ in "/work" })
        #expect(plan == .newConversation)
        #expect(await store.rows.isEmpty)
        #expect(!resumes.mayResume(board: board, card: card, program: .grokBuild))
    }

    @Test("A saved pointer whose file is gone stays, so the start says so")
    func missingFileStays() async throws {
        await store.save(pointer(Self.old))
        #expect(await prepared()?.sessionID == Self.old)
        #expect(await store.rows.count == 1)
    }

    @Test("A card with no pointer gets its newest chat that has messages")
    func derives() async throws {
        try meta(Self.old)
        await row(Self.old, try transcript(Self.old, "one"), seen: 1)
        await row(Self.new, try transcript(Self.new, ""), seen: 2)
        #expect(await prepared()?.sessionID == Self.old)
    }

    @Test("A chat that another card has is not taken")
    func takenByAnotherCard() async throws {
        try meta(Self.old)
        await row(Self.old, try transcript(Self.old, "one"), seen: 1)
        await store.save(pointer(Self.old, card: CanvasCardID()))
        #expect(await prepared() == nil)
    }

    @Test("A chat that a newer one with messages replaced does not come back")
    func replacedChat() async throws {
        for id in [Self.old, Self.new] { try meta(id) }
        let empty = "bbbbbbbb-3333-4333-8333-333333333333"
        await row(Self.old, try transcript(Self.old, "one"), seen: 9, supersededBy: empty)
        await row(empty, try transcript(empty, ""), seen: 2, supersededBy: Self.new)
        await row(Self.new, try transcript(Self.new, "one"), seen: 3)
        #expect(await prepared()?.sessionID == Self.new)
    }

    @Test("A Claude Code session with only its own bookkeeping counts as empty")
    func claudeBookkeeping() async throws {
        let claude = parts.locations.claudeProjectsDirectory.appending(path: "-made-up")
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        let lines = [
            Self.old: #"{"type":"user","cwd":"/work","message":{"content":"Made up"}}"#,
            Self.new: #"{"type":"mode","cwd":"/work"}"#,
        ]
        for (id, line) in lines {
            let file = claude.appending(path: "\(id).jsonl")
            try Data((line + "\n").utf8).write(to: file)
            await row(id, file, seen: id == Self.old ? 1 : 2, program: .claudeCode)
        }
        var signal = ChatTerminalSignal(controllerID: UUID())
        signal.shellProcessID = 42
        signal.program = .claudeCode
        live.id = Self.new
        await resumes.record(signal, at: fixture.place, account: ChatResumePointer.defaultAccount)
        #expect(await store.rows.isEmpty)

        // A row of an older Rafu, and a card with no row.
        await store.save(pointer(Self.new, program: .claudeCode))
        for resumes in [resumes, CanvasAgentResumes(index: index, parts: parts)] {
            await resumes.prepare(board: board, card: card, program: .claudeCode)
            #expect(
                resumes.pointer(board: board, card: card, program: .claudeCode)?.sessionID
                    == Self.old)
        }
        #expect(await store.rows.map(\.sessionID) == [Self.old])
    }

    @Test("A forgotten card stays forgotten")
    func forgotten() async throws {
        try meta(Self.old)
        await row(Self.old, try transcript(Self.old, "one"), seen: 1)
        await store.save(
            .forgotten(
                boardID: board.rawValue, cardID: card.rawValue, program: .grokBuild,
                savedAt: Date()))
        #expect(await prepared() == nil)
        #expect(await store.rows.first?.isForgotten == true)
    }
}
