import Foundation
import Observation
import RafuCore
import Testing

@testable import RafuApp

/// The user starts Claude Code, types `/resume` and picks a conversation that
/// runs in the background. All ids and texts are made up.
@Suite("The chat follows the background conversation that the terminal shows")
@MainActor
struct ChatShownSessionTests {
    private static let start = "11111111-1111-4111-8111-111111111111"
    private static let shown = "a1b2c3d4-2222-4222-8222-222222222222"

    @Observable
    @MainActor
    final class World {
        var terminals: [AgentShownSessions.Terminal] = []
        var time = Date(timeIntervalSince1970: 1_000)
    }

    /// A folder like `projects` of Claude Code, removed at the end.
    private final class Projects {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "chat-shown-\(UUID().uuidString)", directoryHint: .isDirectory)

        init() throws {
            try FileManager.default.createDirectory(
                at: root.appending(path: "-made-up"), withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func append(_ lines: [String], to id: String) throws {
            let file = root.appending(path: "-made-up/\(id).jsonl")
            if !FileManager.default.fileExists(atPath: file.path) {
                try Data().write(to: file)
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
        }
    }

    private static func user(_ text: String, in id: String) -> String {
        let time = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(Date())
        return
            #"{"type":"user","isSidechain":false,"sessionId":"\#(id)","timestamp":"\#(time)","origin":{"kind":"human"},"message":{"role":"user","content":"\#(text)"}}"#
    }

    private static func reply(_ text: String, in id: String) -> String {
        #"{"type":"assistant","isSidechain":false,"sessionId":"\#(id)","message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
    }

    private static let beginning = [
        #"{"type":"mode","mode":"default","sessionId":"\#(start)"}"#,
        #"{"type":"permission-mode","permissionMode":"default","sessionId":"\#(start)"}"#,
    ]
    private static let opening = [
        #"{"type":"system","subtype":"local_command","isSidechain":false,"isMeta":false,"sessionId":"\#(start)","commandRun":{"command":"resume","args":""},"content":"<local-command-stdout>Opening \"A made-up title\", running in the background (a1b2c3d4)</local-command-stdout>"}"#,
        #"{"type":"data-flow-records","sessionId":"\#(start)","v":1,"records":[]}"#,
        #"{"type":"attachment","isSidechain":false,"sessionId":"\#(start)","attachment":{"type":"session_cron_carry"}}"#,
        #"{"type":"cost-state","sessionId":"\#(start)","totalCostUSD":0}"#,
        #"{"type":"continued-in","sessionId":"\#(start)","continuedInSessionId":"33333333-3333-4333-8333-333333333333"}"#,
    ]

    private func texts(_ model: ChatConversationModel) -> [String] {
        model.events.map { event in
            switch event.kind {
            case .agentReply(let text): text
            case .userMessage(let text, _): "> \(text)"
            case .sessionBoundary(let change): "|\(change)"
            default: "?"
            }
        }
    }

    @Test(
        "A session file that comes late is found with no change of the terminal, and a terminal that ends has nothing"
    )
    func lateFile() async throws {
        let projects = try Projects()
        let world = World()
        world.terminals = [.init(startSessionID: Self.start)]
        try projects.append(["{}"], to: Self.shown)
        var parts = AgentShownSessions.Parts()
        parts.terminals = { world.terminals }
        parts.projectsDirectories = { [root = projects.root] in
            // The first look finds nothing: the file comes right after it.
            defer { try? projects.append(Self.beginning + Self.opening, to: Self.start) }
            return FileManager.default.fileExists(
                atPath: root.appending(path: "-made-up/\(Self.start).jsonl").path) ? [root] : []
        }
        parts.lateLook = .milliseconds(5)
        let sessions = AgentShownSessions(parts: parts)
        sessions.start()
        defer { sessions.stop() }
        try await until("the conversation") {
            sessions.shownSessionID(startSessionID: Self.start) == Self.shown
        }
        world.terminals = []
        try await until("the end") {
            sessions.shownSessionID(startSessionID: Self.start) == nil
        }
    }

    @Test("Only a surely idle Claude Code gets the short time to record a message")
    func shortConfirmation() {
        for (program, state, expected) in [
            (
                ChatProgram.claudeCode, AgentSessionState.finished,
                ChatPendingMessage.State.unconfirmed
            ),
            (.claudeCode, .working, .waiting), (.claudeCode, .waitingForPermission, .waiting),
            (.claudeCode, nil, .waiting), (.codex, .finished, .waiting),
        ] {
            let world = World()
            var parts = ChatFeedParts(
                finder: ChatSessionFinder(
                    locations: AgentHistoryLocations(
                        claudeProjectsDirectory: URL(filePath: "/nowhere"),
                        codexHomeDirectory: URL(filePath: "/nowhere"))))
            parts.agentProcesses = { _, _ in [] }
            parts.now = { world.time }
            let coordinator = ChatFeedCoordinator(
                board: CanvasID(), card: CanvasCardID(), parts: parts)
            defer { coordinator.stop() }
            var signal = ChatTerminalSignal(
                controllerID: UUID(), shellProcessID: 100, program: program)
            signal.hookState = state
            coordinator.update(signal)
            coordinator.model.addPending(ChatPendingMessage(text: "a", sentAt: world.time))
            world.time += ChatConversationModel.idleConfirmationInterval
            coordinator.model.confirmPending()
            #expect(coordinator.model.pending.map(\.state) == [expected])
        }
    }

    @Test("The state of the start session is not the state of the conversation that shows")
    func stateOfShownSession() {
        var signal = ChatTerminalSignal(controllerID: UUID(), program: .claudeCode)
        signal.hookState = .finished
        signal.setClaudeSession(own: Self.start, shown: nil, stateOf: Self.start)
        #expect(signal.knownSessionID == Self.start && signal.hookState == .finished)
        signal.setClaudeSession(own: Self.start, shown: Self.shown, stateOf: Self.shown)
        #expect(signal.knownSessionID == Self.shown && signal.hookState == .finished)
        #expect(signal.hookSessionID == Self.start)
        // The hooks have no row for it.
        signal.setClaudeSession(own: Self.start, shown: Self.shown, stateOf: Self.start)
        #expect(signal.knownSessionID == Self.shown && signal.hookState == nil)
    }

    @Test("It shows the picked conversation, records a message in it, and goes back at the end")
    func followsAndReturns() async throws {
        let projects = try Projects()
        try projects.append(Self.beginning, to: Self.start)
        try projects.append(
            [
                Self.user("Older question", in: Self.shown),
                Self.reply("Older answer", in: Self.shown),
            ],
            to: Self.shown)
        let world = World()
        world.terminals = [.init(startSessionID: Self.start)]
        var shownParts = AgentShownSessions.Parts()
        shownParts.terminals = { world.terminals }
        shownParts.projectsDirectories = { [root = projects.root] in [root] }
        let sessions = AgentShownSessions(parts: shownParts)
        sessions.start()
        defer { sessions.stop() }

        let controller = UUID()
        var parts = ChatFeedParts(
            finder: ChatSessionFinder(
                locations: AgentHistoryLocations(
                    claudeProjectsDirectory: projects.root, codexHomeDirectory: projects.root)))
        parts.agentProcesses = { shell, _ in [shell + 1] }
        parts.retryDelay = { _ in .milliseconds(5) }
        let live = ChatLiveConversations(
            parts: parts,
            locate: { _, _ in
                let shown = sessions.shownSessionID(startSessionID: Self.start)
                var signal = ChatTerminalSignal(
                    controllerID: controller, shellProcessID: 100, program: .claudeCode)
                signal.setClaudeSession(
                    own: Self.start, shown: shown, stateOf: shown ?? Self.start)
                return .onBoard(signal)
            }, peerLog: { nil }, boardChanges: ChatBoardChangeLog(), prompts: ChatTypedPrompts())
        let model = try #require(
            live.conversation(board: CanvasID(), card: CanvasCardID()) as? ChatConversationModel)
        defer { model.stop() }
        try await until("the start session") { model.capabilities != nil }
        #expect(model.events.isEmpty)

        try projects.append(Self.opening, to: Self.start)
        try await until("the picked conversation") {
            texts(model) == ["|resumed", "> Older question", "Older answer"]
        }

        model.addPending(ChatPendingMessage(text: "made-up question", sentAt: Date()))
        try projects.append([Self.user("made-up question", in: Self.shown)], to: Self.shown)
        try await until("the record of the message") {
            if case .recorded(let id) = model.pending.first?.state {
                id.sessionID == Self.shown
            } else {
                false
            }
        }

        // The user leaves it and writes in the start session.
        try projects.append([Self.user("Back again", in: Self.start)], to: Self.start)
        try await until("the start session again") {
            texts(model).suffix(2) == ["|resumed", "> Back again"]
        }
    }
}
