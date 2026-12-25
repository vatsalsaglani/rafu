import Foundation
import RafuCore
import SQLite3
import Synchronization
import Testing

@testable import RafuApp

/// The state after Rafu starts again: the chat index has the sessions, and no
/// agent runs. Each file is made by the test. No test reads a home folder.
@Suite("The last conversation of a stopped agent")
@MainActor
struct ChatColdHistoryTests {
    private final class Finder: ChatSessionFinding {
        let result = Mutex(ChatSessionLookup.unknown)
        func find(_ program: ChatProgram, agentProcessIDs: [Int32], sessionID: String?) async
            -> ChatSessionLookup
        { result.withLock { $0 } }
    }

    private final class Folder {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "chat-cold-\(UUID().uuidString)", directoryHint: .isDirectory)
        deinit { try? FileManager.default.removeItem(at: url) }

        func write(_ lines: [String], to path: String) throws -> URL {
            let file = url.appending(path: path, directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
            return file
        }
    }

    private static let id = "0199f0a1-0000-7000-8000-00000000000a"

    private let board: CanvasAgentProfileBoard
    private let folder = Folder()
    private let store: ChatSQLiteIndexStore
    private let finder = Finder()
    private let locations: AgentHistoryLocations
    private let records = ChatStartRecords()
    private let choices = ChatAgentSettingsStore()

    init() async throws {
        board = try await CanvasAgentProfileBoard()
        board.session.canvasResources[board.board.id]?.present(owner: UUID(), as: .chatPanel)
        store = ChatSQLiteIndexStore(databaseURL: folder.url.appending(path: "index.sqlite"))
        locations = AgentHistoryLocations(
            claudeProjectsDirectory: folder.url.appending(path: "claude/projects"),
            codexHomeDirectory: folder.url.appending(path: "codex"),
            antigravityDirectory: folder.url.appending(path: "agy"),
            grokDirectory: folder.url.appending(path: "grok"))
    }

    // MARK: Files

    private var root: String { board.session.rootURL?.path ?? "" }

    private func claude(
        _ text: String, id: String = id, cwd: String? = nil, home: String = "claude"
    ) throws -> URL {
        try folder.write(
            [
                #"{"type":"user","cwd":"\#(cwd ?? root)","sessionId":"\#(id)","message":{"role":"user","content":"Hi"}}"#,
                #"{"type":"assistant","sessionId":"\#(id)","message":{"model":"claude-opus-5-6","content":[{"type":"text","text":"\#(text)"}]}}"#,
            ], to: "\(home)/projects/p/\(id).jsonl")
    }

    private func codex(_ text: String) throws -> URL {
        try folder.write(
            [
                #"{"type":"session_meta","payload":{"id":"\#(Self.id)","cwd":"\#(root)"}}"#,
                #"{"type":"turn_context","payload":{"model":"gpt-a","effort":"low"}}"#,
                #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"\#(text)"}]}}"#,
            ], to: "codex/sessions/2026/12/23/rollout-2026-12-23T01-02-03-\(Self.id).jsonl")
    }

    private func antigravity(_ text: String, workspaces: [String]) throws -> URL {
        let file = try folder.write(
            [
                #"{"type":"PLANNER_RESPONSE","step_index":1,"model":"gemini-a","content":"\#(text)"}"#
            ],
            to: "agy/brain/\(Self.id)/.system_generated/logs/transcript_full.jsonl")
        let uris = workspaces.map { "\"file://\($0)\"" }.joined(separator: ",")
        var database: OpaquePointer?
        let path = folder.url.appending(path: "agy/conversation_summaries.db").path
        #expect(sqlite3_open(path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        let sql = """
            CREATE TABLE conversation_summaries (conversation_id text, title text, preview text,
                step_count integer, last_modified_time text, workspace_uris text,
                parent_conversation_id text, nesting_depth integer, app_data_dir text);
            INSERT INTO conversation_summaries VALUES ('\(Self.id)', '', '', 3,
                '2026-12-23 01:02:03+00:00', '[\(uris)]', '', 0, 'antigravity-cli');
            """
        #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
        return file
    }

    private func grok(_ text: String) throws -> URL {
        let side = "grok/sessions/\(Self.id)"
        _ = try folder.write(
            [#"{"sessionId":"\#(Self.id)","turns":[{"totalTokens":9}]}"#], to: "\(side)/usage.json")
        _ = try folder.write(["grok-a"], to: "\(side)/grok-session-model")
        return try folder.write(
            [#"{"role":"assistant","message":{"content":[{"type":"text","text":"\#(text)"}]}}"#],
            to: "grok/projects/p/agent-transcripts/\(Self.id)/\(Self.id).jsonl")
    }

    // MARK: Parts

    private func addAgent(_ cli: ConductorCLIID) throws -> CanvasCardID {
        let card = try #require(board.session.addCanvasStoppedTerminal(board.board.id))
        board.board.refreshResources { document in
            for index in document.cards.indices where document.cards[index].id == card {
                document.cards[index].startedBy = .user(cli)
            }
        }
        return card
    }

    private func save(
        _ card: CanvasCardID, _ program: ChatProgram, _ file: URL, id: String = id,
        seen: TimeInterval = 1, supersededBy: String? = nil
    ) async throws {
        try await store.save(
            ChatIndexSession(
                boardID: board.board.id.rawValue, cardID: card.rawValue, program: program,
                sessionID: id, filePath: file.path(percentEncoded: false), readOffset: 0,
                fileSize: 0, modifiedAt: Date(timeIntervalSince1970: seen),
                firstSeenAt: Date(timeIntervalSince1970: seen),
                lastSeenAt: Date(timeIntervalSince1970: seen), supersededBy: supersededBy))
    }

    private func coordinator(_ card: CanvasCardID) -> ChatFeedCoordinator {
        var parts = ChatFeedParts(finder: finder)
        parts.agentProcesses = { shell, _ in [shell] }
        parts.store = store
        parts.lastGrokFacts = { [locations] in
            await GrokSessionFacts.current(sessionID: $0, locations: locations)
        }
        parts.retryDelay = { _ in .milliseconds(1) }
        parts.saveInterval = .milliseconds(1)
        return ChatFeedCoordinator(board: board.board.id, card: card, parts: parts)
    }

    private func resumes() -> CanvasAgentResumes {
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { _, _ in nil }
        parts.terminals = { [] }
        parts.locations = locations
        return CanvasAgentResumes(store: store, index: store, parts: parts)
    }

    private func plan(
        _ card: CanvasCardID, _ program: ChatProgram, _ resumes: CanvasAgentResumes,
        folderIsUsable: Bool = true, startFolder: String? = nil,
        request: CanvasAgentConfigureRequest = .init()
    ) async -> CanvasAgentResumePlan {
        let plan = await resumes.plan(
            at: CanvasAgentProfilePlace(board: board.board, card: card, session: board.session),
            program: program, request: request, folderIsUsable: { _ in folderIsUsable },
            startFolder: { _ in startFolder ?? root })
        if case .resume(let pointer, _) = plan { resumes.release(pointer) }
        return plan
    }

    private func line(_ plan: CanvasAgentResumePlan) -> String? {
        if case .resume(_, let line) = plan { line } else { nil }
    }

    private func texts(_ model: ChatConversationModel) -> [String] {
        model.events.compactMap {
            switch $0.kind {
            case .agentReply(let text): text
            case .sessionBoundary: "|"
            default: nil
            }
        }
    }

    // MARK: Tests

    /// The state of the user's Mac on 2026-12-23.
    @Test("Four nodes in the chat index and no resume row: each shows its text, and three resume")
    func fourNodes() async throws {
        let nodes: [(program: ChatProgram, card: CanvasCardID, file: URL, model: String)] = [
            (.claudeCode, try addAgent(.claudeCode), try claude("reply"), "claude-opus-5-6"),
            (.codex, try addAgent(.codex), try codex("reply"), "gpt-a"),
            (
                .antigravity, try addAgent(.antigravity),
                try antigravity("reply", workspaces: [root]), "gemini-a"
            ),
            (.grokBuild, try addAgent(.grokBuild), try grok("reply"), "grok-a"),
        ]
        for node in nodes { try await save(node.card, node.program, node.file) }
        #expect(try await store.resumePointers(boardID: board.board.id.rawValue).isEmpty)

        for node in nodes {
            let coordinator = coordinator(node.card)
            defer { coordinator.stop() }
            coordinator.update(nil)
            coordinator.loadHistory()
            try await until("the text of \(node.program)") {
                coordinator.model.settings?.model == node.model
                    && texts(coordinator.model) == ["reply"]
            }
            #expect(coordinator.model.problem == nil && coordinator.model.unreadCount == 0)
        }

        let resumes = resumes()
        let expected = [
            "claude --resume \(Self.id)", "codex resume \(Self.id)",
            "agy --conversation=\(Self.id)", nil,
        ]
        for (node, expected) in zip(nodes, expected) {
            #expect(
                resumes.mayResume(board: board.board.id, card: node.card, program: node.program))
            let plan = await plan(node.card, node.program, resumes)
            #expect(line(plan) == expected)
            if expected == nil { #expect(plan == .newConversation) }
            let pointer = resumes.pointer(
                board: board.board.id, card: node.card, program: node.program)
            #expect((pointer != nil) == (expected != nil))
            // Only the recorder writes the row.
            #expect(try await store.resumePointers(boardID: board.board.id.rawValue).isEmpty)
        }
    }

    @Test("The chain of older sessions has a limit, and a session with no file is left out")
    func chain() async throws {
        let card = try addAgent(.claudeCode)
        let ids = ["a", "b", "c", "d", "e"]
        for (index, id) in ids.enumerated() {
            let file = try claude("reply \(id)", id: id)
            if id == "c" { try FileManager.default.removeItem(at: file) }
            try await save(
                card, .claudeCode, file, id: id, seen: Double(index),
                supersededBy: index + 1 < ids.count ? ids[index + 1] : nil)
        }
        let coordinator = coordinator(card)
        defer { coordinator.stop() }
        coordinator.loadHistory()
        try await until("the newest session") {
            texts(coordinator.model) == ["reply b", "|", "reply d", "|", "reply e"]
        }
        // It keeps how far it read, and the time that says which one is newest.
        try await until("the offset") {
            let row = try? await store.sessions(
                boardID: board.board.id.rawValue, cardID: card.rawValue
            ).last
            guard let row, let size = ChatFileStamp.read(URL(filePath: row.filePath))?.size else {
                return false
            }
            return row.readOffset == size && row.lastSeenAt == Date(timeIntervalSince1970: 4)
        }
    }

    @Test("An agent that continues the conversation adds its new lines only")
    func continues() async throws {
        let card = try addAgent(.claudeCode)
        let file = try claude("old")
        try await save(card, .claudeCode, file)
        let coordinator = coordinator(card)
        defer { coordinator.stop() }
        coordinator.loadHistory()
        try await until("the old text") { texts(coordinator.model) == ["old"] }
        finder.result.withLock {
            $0 = .found(ChatSessionRef(program: .claudeCode, sessionID: Self.id, fileURL: file))
        }
        coordinator.update(
            ChatTerminalSignal(
                controllerID: UUID(), shellProcessID: 100, program: .claudeCode,
                knownSessionID: Self.id))
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(
            contentsOf: Data(
                (#"{"type":"assistant","message":{"model":"claude-opus-5-6","content":"new"}}"#
                    + "\n").utf8))
        try handle.close()
        try await until("the new text") { texts(coordinator.model) == ["old", "new"] }
        #expect(coordinator.model.settings?.model == "claude-opus-5-6")
    }

    @Test("An agent that runs keeps its live session, and the index is not shown")
    func liveWins() async throws {
        let card = try addAgent(.claudeCode)
        try await save(card, .claudeCode, try claude("old", id: "old"), id: "old")
        let live = try claude("live")
        finder.result.withLock {
            $0 = .found(ChatSessionRef(program: .claudeCode, sessionID: Self.id, fileURL: live))
        }
        let coordinator = coordinator(card)
        defer { coordinator.stop() }
        coordinator.update(
            ChatTerminalSignal(controllerID: UUID(), shellProcessID: 100, program: .claudeCode))
        coordinator.loadHistory()
        try await until("the live text") { texts(coordinator.model) == ["live"] }
        coordinator.update(nil)
        coordinator.loadHistory()
        await Task.yield()
        #expect(texts(coordinator.model) == ["live"])
    }

    @Test("With no file there is a reason, and with no row there is none")
    func nothingToRead() async throws {
        let (gone, new) = (try addAgent(.claudeCode), try addAgent(.claudeCode))
        try await save(gone, .claudeCode, folder.url.appending(path: "none.jsonl"))
        let (first, second) = (coordinator(gone), coordinator(new))
        defer {
            first.stop()
            second.stop()
        }
        first.loadHistory()
        try await until("the reason") { first.model.problem == .fileUnreadable }
        second.loadHistory()
        await Task.yield()
        #expect(second.model.problem == nil && second.model.events.isEmpty)
    }

    @Test("The guards of a resume stay for a session from the index")
    func guards() async throws {
        let card = try addAgent(.claudeCode)
        try await save(card, .claudeCode, try claude("reply"))
        let resumes = resumes()
        #expect(
            await plan(card, .claudeCode, resumes, folderIsUsable: false)
                == .blocked(.folderMissing))
        #expect(
            await plan(card, .claudeCode, resumes, startFolder: "/elsewhere")
                == .blocked(.otherFolder))
        #expect(
            line(await plan(card, .claudeCode, resumes, request: .init(model: "opus")))
                == "claude --resume \(Self.id) --model opus")
    }

    @Test("Two Antigravity folders, and a file of a removed profile, give a new conversation")
    func notRecorded() async throws {
        let two = try addAgent(.antigravity)
        try await save(two, .antigravity, try antigravity("reply", workspaces: [root, "/other"]))
        let removed = try addAgent(.claudeCode)
        try await save(removed, .claudeCode, try claude("reply", home: "claude-old"))
        let resumes = resumes()
        #expect(await plan(two, .antigravity, resumes) == .newConversation)
        #expect(await plan(removed, .claudeCode, resumes) == .newConversation)
    }

    @Test("The account is the profile whose folder has the file")
    func profile() async throws {
        let card = try addAgent(.claudeCode)
        try await save(card, .claudeCode, try claude("reply", home: "claude-work"))
        let profile = AgentProfile(
            kind: .claude, name: "Work",
            configDirectory: folder.url.appending(path: "claude-work").path)
        let suite = TestDefaultsSuite.name("dev.rafu.chat-cold-tests")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let profiles = CanvasAgentProfiles(
            assignments: AgentProfileAssignmentStore(defaults: defaults),
            loadProfiles: { [profile] })
        await CanvasAgentProfiles.$override.withValue(profiles) {
            let resumes = resumes()
            // The node uses the default account now.
            #expect(await plan(card, .claudeCode, resumes) == .blocked(.otherAccount))
            #expect(
                resumes.pointer(board: board.board.id, card: card, program: .claudeCode)?.account
                    == profile.id.uuidString)
        }
    }

    @Test("Start types the chosen model. After Start New Conversation the old one stays away")
    func starts() async throws {
        let card = try addAgent(.claudeCode)
        try await save(card, .claudeCode, try claude("reply"))
        choices.setNextStart(
            .init(model: "opus"), for: card, on: board.board.id, cli: .claudeCode)
        let resumes = resumes()
        let agent = try #require(
            ChatBoardAgentDirectory().agents(on: board.board, session: board.session)
                .first { $0.id == card })
        await CanvasAgentResumes.$override.withValue(resumes) {
            #expect(ChatAgentActions.startHelp(agent, on: board.board).hasSuffix("conversation."))
            await ChatAgentActions.prepareStart(agent, on: board.board)
            #expect(ChatAgentActions.resumesLast(agent, on: board.board))
            // No shell runs, so the queued line stays.
            await CanvasTerminalStarter.$drainSeams.withValue(
                .init(isReady: { _ in false }, send: { _, _ in false })
            ) {
                await CanvasTerminalStarter.$confirmSteps.withValue(1) {
                    #expect(
                        ChatAgentActions.start(
                            agent, on: board.board, session: board.session, mode: .newConversation,
                            records: records, choices: choices))
                    #expect(await waitUntil { !records.isStarting(card) })
                    #expect(
                        board.board.pendingTerminalLines[card]?.map(\.text)
                            == ["claude --model opus"])
                    board.board.pendingTerminalLines[card] = nil
                }
            }
            #expect(!ChatAgentActions.resumesLast(agent, on: board.board))
        }
        try await until("the mark") {
            (try? await store.resumePointers(boardID: board.board.id.rawValue))?.first?.isForgotten
                == true
        }
        // Rafu starts again, and the index still has the old session.
        #expect(await plan(card, .claudeCode, self.resumes()) == .newConversation)
    }
}
