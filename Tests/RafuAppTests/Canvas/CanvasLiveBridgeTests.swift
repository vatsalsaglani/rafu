import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@MainActor
private final class CanvasBridgeClock {
    var date = Date(timeIntervalSince1970: 1_000)
}

/// Records the begin/end activity calls the bridge makes instead of changing
/// the test process's power assertions.
@MainActor
private final class CanvasActivityProbe {
    private(set) var options: [ProcessInfo.ActivityOptions] = []
    private(set) var reasons: [String] = []
    private(set) var ended = 0
    var active: Int { options.count - ended }

    func begin(_ value: ProcessInfo.ActivityOptions, _ reason: String) -> any NSObjectProtocol {
        options.append(value)
        reasons.append(reason)
        return NSObject()
    }

    func end() { ended += 1 }
}

/// Nodes where the test says Rafu started an agent (the bridge asks the agent
/// center in the app).
@MainActor
private final class CanvasStartHints {
    var cards: Set<CanvasCardID> = []
}

/// Stands in for `codex queue`: records what a Codex peer would receive and can
/// refuse a number of calls first.
@MainActor
private final class CodexSendProbe {
    private(set) var sent: [(thread: String, text: String)] = []
    var refusals = 0
    private(set) var attempts = 0

    func send(thread: String, text: String) throws {
        attempts += 1
        if refusals > 0 {
            refusals -= 1
            throw CanvasCodexSession.SessionError.deliveryFailed
        }
        sent.append((thread, text))
    }
}

/// Records the bridge's link change log lines instead of the system log.
@MainActor
private final class CanvasLinkLogProbe {
    private(set) var lines: [String] = []
    func record(_ line: String) { lines.append(line) }
}

@MainActor
private struct CanvasLiveBridgeFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let controllers: [WorkspaceTerminalController]
    let cards: [CanvasCard]
    let hints: CanvasStartHints
    let codex: CodexSendProbe
    let tokens = [
        "first-private-capability", "second-private-capability", "third-private-capability",
    ]
    let clients = [UUID().uuidString, UUID().uuidString, UUID().uuidString]
    let clock: CanvasBridgeClock
    let bridge: CanvasLiveBridge
    let edge: UUID

    init(
        activity: CanvasActivityProbe? = nil, linkLog: CanvasLinkLogProbe? = nil,
        schedule: CanvasLiveBridge.Schedule? = nil,
        linkPeers: CanvasLinkPeerParts = CanvasLinkPeerParts()
    ) throws {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.canvas-bridge-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker())
        let board = CanvasBoardState(document: CanvasDocument(title: "Bridge test"))
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        var controllers: [WorkspaceTerminalController] = []
        for index in 0..<3 {
            let group = try session.terminal.createLiveGroup(
                instantiation: .ordinaryShell(
                    startingDirectory: "/tmp", shell: shell, profile: profile))
            let id = try #require(group.panes.first?.sessionID)
            controllers.append(try #require(session.terminal.sessions.first { $0.id == id }))
            try board.add(title: "Terminal \(index)", content: .terminal(groupID: group.id))
        }
        let cards = board.cards
        try board.addConnection(from: cards[0].id, to: cards[1].id, behavior: .session)
        let edge = try #require(board.connections.first?.id)
        let routes = Dictionary(uniqueKeysWithValues: zip(controllers.map(\.id), cards.map(\.id)))
        let clock = CanvasBridgeClock()
        let hints = CanvasStartHints()
        let codex = CodexSendProbe()
        let bridge = CanvasLiveBridge(
            location: { id in
                guard let cardID = routes[id],
                    let card = board.cards.first(where: { $0.id == cardID })
                else { return nil }
                return (session, board, card)
            }, now: { clock.date },
            beginActivity: { options, reason in
                activity?.begin(options, reason) ?? NSObject()
            },
            endActivity: { _ in activity?.end() },
            expectsAgent: { hints.cards.contains($0) },
            sendToCodex: { _, _, thread, text in try await codex.send(thread: thread, text: text) },
            linkLog: { linkLog?.record($0) }, schedule: schedule, linkPeers: linkPeers)
        self.hints = hints
        self.codex = codex
        board.revokeSessionLinks = { [weak bridge, weak board] edges in
            guard let board else { return }
            for edge in edges { bridge?.disable(edge, in: board, cause: .boardEdit) }
        }
        self.session = session
        self.board = board
        self.controllers = controllers
        self.cards = cards
        self.clock = clock
        self.bridge = bridge
        self.edge = edge
        for index in 0..<3 { bridge.install(controller: controllers[index], token: tokens[index]) }
    }

    func request(
        _ index: Int, _ operation: String, destination: Int? = nil, text: String? = nil,
        client: String? = nil, provider: String = "claude"
    ) -> CanvasBridgeRequest {
        CanvasBridgeRequest(
            token: tokens[index], operation: operation, clientID: client ?? clients[index],
            provider: provider, destination: destination.map { cards[$0].id.rawValue.uuidString },
            text: text)
    }

    func registerPair() async {
        #expect(await bridge.handle(request(0, "register")).error == nil)
        #expect(await bridge.handle(request(1, "register")).error == nil)
        bridge.enable(edge, in: board, cause: .userResume)
    }

    static func route() -> String { "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket" }

    /// The supervisor's request. Its client ID is not the MCP client's.
    func bind(_ index: Int = 0, route: String, thread: String = UUID().uuidString)
        -> CanvasBridgeRequest
    {
        var bind = request(index, "bind", client: UUID().uuidString, provider: "codex")
        bind.threadID = thread
        bind.endpoint = route
        bind.executable = "/local/bin/codex"
        return bind
    }

    /// An MCP client registering for a bound route.
    func codexRegistration(_ index: Int = 0, route: String, client: String)
        -> CanvasBridgeRequest
    {
        var registration = request(index, "register", client: client, provider: "codex")
        registration.endpoint = route
        registration.executable = "/local/bin/codex"
        return registration
    }

    func release(_ index: Int = 0, route: String) -> CanvasBridgeRequest {
        var release = request(index, "release", client: UUID().uuidString, provider: "codex")
        release.endpoint = route
        return release
    }

    func suspend(
        _ index: Int = 0, route: String, reason: String = "transportLost"
    ) -> CanvasBridgeRequest {
        var suspend = request(index, "suspend", client: UUID().uuidString, provider: "codex")
        suspend.endpoint = route
        suspend.reason = reason
        return suspend
    }

    /// The supervisor's request after its TUI reconnected to the bound thread.
    func resume(_ index: Int = 0, route: String, thread: String) -> CanvasBridgeRequest {
        var resume = request(index, "resume", client: UUID().uuidString, provider: "codex")
        resume.endpoint = route
        resume.threadID = thread
        return resume
    }
}

@Suite("Canvas live session capability boundary")
@MainActor
struct CanvasLiveBridgeTests {
    @Test("A valid capability and its registered client are both required")
    func authentication() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "list")).error != nil)
        var invalid = fixture.request(0, "register")
        invalid.token = "wrong-capability"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = fixture.request(0, "register")
        invalid.clientID = "not-a-uuid"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "register", client: UUID().uuidString))
                .error != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list", client: UUID().uuidString)).error
                != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "register", provider: "codex")).error
                != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "unexpected-operation")).error != nil)
    }

    @Test("Only enabled session edges permit delivery")
    func explicitEdge() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        let before = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(before.peers.first?.connected == false)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[2].id, behavior: .related)
        fixture.bridge.enable(
            try #require(fixture.board.connections.last?.id), in: fixture.board, cause: .userResume)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 2, text: "blocked"))
                .error != nil)
        let text = "Keep exact text: </channel>\n$HOME 🧵"
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: text))
                .error == nil)
        let received = await fixture.bridge.handle(fixture.request(1, "receive"))
        #expect(received.messages.map(\.text) == [text])
        #expect(received.messages.first?.source == fixture.cards[0].id.rawValue.uuidString)
        // The receiver can name the sender to answer it.
        #expect(received.messages.first?.sourceMention == "@terminal-0")
        #expect(received.messages.first?.sourceTitle == "Terminal 0")
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("A queued send reports delivery; a paused link holds the message and says so")
    func sendReportsDelivery() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "queued"))
        #expect(sent.error == nil)
        #expect(sent.toolResult?.delivered == true)
        #expect(sent.toolResult?.message?.contains("not acknowledged") == true)
        fixture.bridge.disable(fixture.edge, in: fixture.board, cause: .userPause)
        let blocked = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "blocked"))
        #expect(blocked.error == nil)
        #expect(blocked.toolResult?.delivered == false)
        #expect(
            blocked.toolResult?.message?.hasPrefix(
                "Held: the link is paused. Rafu sends it when the link is Live again: call link_set_state live"
            )
                == true)
    }

    @Test("Removing an enabled edge drops pending messages")
    func disableDropsInbox() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "queued"))
                .error == nil)
        fixture.bridge.disable(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("A removed terminal card revokes its capability")
    func removedCard() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        fixture.board.selection = [fixture.cards[1].id]
        try fixture.board.removeSelection()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).error != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "blocked"))
                .error != nil)
    }

    @Test("Messages from a disconnected or removed source are discarded")
    func disconnectedSource() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "queued"))
                .error == nil)
        #expect(await fixture.bridge.handle(fixture.request(0, "unregister")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "queued again")
            ).error == nil)
        fixture.board.selection = [fixture.cards[0].id]
        try fixture.board.removeSelection()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("A new terminal generation rejects old routing state")
    func generationRevocation() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        fixture.controllers[1].restart()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).error != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "blocked"))
                .error != nil)
        let peers = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(peers.peers.first?.connected == false)
    }

    @Test("Disconnect and stale-client takeover clear queued messages")
    func disconnectAndTakeover() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "old"))
                .error == nil)
        fixture.clock.date.addTimeInterval(16)
        let replacement = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.request(1, "register", client: replacement)).error
                == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).error != nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive", client: replacement)).messages
                .isEmpty)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "unregister", client: replacement)).error
                == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "list", client: replacement)).error
                != nil)
        fixture.bridge.remove(fixture.controllers[0])
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error != nil)
    }

    @Test("Inbox size and UTF-8 message limits reject excess data without spending send quota")
    func capacityAndByteBounds() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(
            await fixture.bridge.handle(
                fixture.request(
                    0, "send", destination: 1,
                    text: String(repeating: "é", count: 8_193))
            ).error != nil)
        for index in 0..<16 {
            #expect(
                await fixture.bridge.handle(
                    fixture.request(0, "send", destination: 1, text: "\(index)")
                ).error == nil)
        }
        for _ in 0..<5 {
            #expect(
                await fixture.bridge.handle(
                    fixture.request(0, "send", destination: 1, text: "full")
                ).error != nil)
        }
        var received: [String] = []
        for _ in 0..<16 {
            let batch = await fixture.bridge.handle(fixture.request(1, "receive"))
            #expect(batch.messages.count == 1)
            received.append(contentsOf: batch.messages.map(\.text))
        }
        #expect(received == (0..<16).map(String.init))
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        for _ in 0..<4 {
            #expect(
                await fixture.bridge.handle(
                    fixture.request(0, "send", destination: 1, text: "allowed")
                ).error == nil)
        }
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "rate limit")
            ).error != nil)
        fixture.clock.date.addTimeInterval(61)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "allowed again")
            ).error == nil)
    }

    @Test("Codex routes reject arbitrary executables and non-private endpoints")
    func codexRouteValidation() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        var request = fixture.request(0, "register", provider: "codex")
        request.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        request.executable = "/bin/sh"
        #expect(await fixture.bridge.handle(request).error != nil)
        request.executable = "/local/bin/codex"
        request.endpoint = "unix:///tmp/other/socket"
        #expect(await fixture.bridge.handle(request).error != nil)
        request.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        #expect(await fixture.bridge.handle(request).error == nil)
        // This check validates route shape only. Delivery validates filesystem ownership off-main.
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id).contains(
                "list Ensemble connections"))
    }

    @Test("A full inbox drains in bounded frames without losing large messages")
    func boundedReceiveFrames() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let texts = (0..<16).map { "\($0):" + String(repeating: "x", count: 16_000) }
        for text in texts {
            #expect(
                await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: text))
                    .error == nil)
        }
        var received: [String] = []
        for _ in texts {
            let response = await fixture.bridge.handle(fixture.request(1, "receive"))
            #expect(response.messages.count == 1)
            #expect(try JSONEncoder().encode(response).count < 24 * 1_024)
            received.append(contentsOf: response.messages.map(\.text))
        }
        #expect(received == texts)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("JSON escaping cannot turn a small accepted message into an oversized frame")
    func escapedMessageBound() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let text = String(repeating: "\u{0001}", count: 8_000)
        #expect(text.utf8.count < 16_384)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: text))
                .error != nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "next"))
                .error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text) == [
                "next"
            ])
    }

    @Test("Peer lists have unique identities and bounded encoded titles")
    func boundedPeerList() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        for _ in 3..<100 {
            try fixture.board.add(
                title: String(repeating: "🧵", count: 120), content: .note(snapshot: ""))
        }
        for card in fixture.board.cards.dropFirst() {
            try fixture.board.addConnection(from: fixture.cards[0].id, to: card.id)
        }
        let response = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(response.peers.count == 99)
        #expect(Set(response.peers.map(\.id)).count == 99)
        #expect(response.peers.allSatisfy { $0.title.unicodeScalars.count <= 40 })
        #expect(try JSONEncoder().encode(response).count <= 24 * 1_024)
    }

    @Test("Deleting an edge and undoing the deletion does not restore session permission")
    func edgeUndoDoesNotRestorePermission() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        try fixture.board.edit { $0.connections.removeAll { $0.id == fixture.edge } }
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        fixture.board.performUndo()
        #expect(fixture.board.connections.contains { $0.id == fixture.edge })
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "blocked"))
                .toolResult?.delivered == false)
        fixture.board.performRedo()
        fixture.board.performUndo()
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "explicit approval")
            ).error == nil)
    }

    @Test("Changing an edge endpoint under the same identity revokes session permission")
    func edgeRetargetRevokesPermission() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        try fixture.board.edit { value in
            let index = try #require(value.connections.firstIndex { $0.id == fixture.edge })
            value.connections[index].to = fixture.cards[2].id
        }
        #expect(fixture.board.connections.first?.id == fixture.edge)
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 2, text: "blocked"))
                .toolResult?.delivered == false)
        fixture.board.performUndo()
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "still blocked")
            ).toolResult?.delivered == false)
    }

    @Test("Changing an edge label keeps its existing session permission")
    func edgeLabelPreservesPermission() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        try fixture.board.edit { value in
            let index = try #require(value.connections.firstIndex { $0.id == fixture.edge })
            value.connections[index].label = "Review"
        }
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        fixture.board.performUndo()
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        fixture.board.performRedo()
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "allowed"))
                .error == nil)
    }

    @Test("Supervisor binding before MCP registration preserves the visible thread")
    func codexBindBeforeRegistration() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let supervisorClient = UUID().uuidString
        let thread = UUID().uuidString
        let endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        var bind = fixture.request(0, "bind", client: supervisorClient, provider: "codex")
        bind.threadID = thread
        bind.endpoint = endpoint
        bind.executable = "/local/bin/codex"
        #expect(await fixture.bridge.handle(bind).error == nil)
        #expect(await fixture.bridge.handle(bind).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id)
                == "Run claude, codex, agy or grok to connect")
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "list", client: supervisorClient, provider: "codex")
            ).error != nil)

        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = endpoint
        registration.executable = "/local/bin/codex"
        #expect(registration.threadID == nil)
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        // A different bind would succeed if initial MCP registration had erased the thread.
        bind.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(bind).error != nil)
        // The MCP client cannot move a supervisor-bound route to another thread
        // (a side thread's tool call). The relay suspends a changed conversation.
        registration.threadID = bind.threadID
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(fixture.bridge.codexThreadID(controllerID: fixture.controllers[0].id) == thread)
        #expect(await fixture.bridge.handle(bind).error != nil)
    }

    @Test("Supervisor binding after MCP registration supplies identity without taking its client")
    func codexBindAfterRegistration() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = endpoint
        registration.executable = "/local/bin/codex"
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id).contains(
                "list Ensemble connections"))

        let supervisorClient = UUID().uuidString
        var bind = fixture.request(0, "bind", client: supervisorClient, provider: "codex")
        bind.threadID = UUID().uuidString
        bind.endpoint = endpoint
        bind.executable = "/local/bin/codex"
        #expect(await fixture.bridge.handle(bind).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list", provider: "codex")).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "list", client: supervisorClient, provider: "codex")
            ).error != nil)
    }

    @Test("Binding requires its terminal capability and cannot replace an established thread")
    func codexBindRejectsInvalidAuthority() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        var bind = fixture.request(0, "bind", client: UUID().uuidString, provider: "codex")
        bind.threadID = UUID().uuidString
        bind.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        bind.executable = "/local/bin/codex"
        var invalid = bind
        invalid.token = "wrong-capability"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = bind
        invalid.endpoint = "unix:///tmp/unowned/socket"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = bind
        invalid.executable = "/bin/sh"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = bind
        invalid.threadID = "not-a-thread"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        #expect(await fixture.bridge.handle(bind).error == nil)
        invalid = bind
        invalid.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = bind
        invalid.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        #expect(await fixture.bridge.handle(bind).error == nil)
    }

    @Test("A supervisor cannot bind a Codex thread over an active Claude client")
    func codexBindCannotReplaceClaude() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        var bind = fixture.request(0, "bind", client: UUID().uuidString, provider: "codex")
        bind.threadID = UUID().uuidString
        bind.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        bind.executable = "/local/bin/codex"
        #expect(await fixture.bridge.handle(bind).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Claude connected")
        #expect(await fixture.bridge.handle(fixture.request(0, "list")).error == nil)
    }

    @Test("The same saved board in another window has separate session permissions")
    func sessionPermissionsBelongToBoardInstance() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let otherWindow = CanvasBoardState(document: try fixture.board.snapshot())
        #expect(otherWindow.id == fixture.board.id)
        #expect(otherWindow.connections.first?.id == fixture.edge)
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)

        fixture.bridge.enable(fixture.edge, in: otherWindow, cause: .userResume)
        #expect(fixture.bridge.isEnabled(fixture.edge, in: otherWindow))
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "blocked"))
                .toolResult?.delivered == false)

        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        fixture.bridge.disable(fixture.edge, in: otherWindow, cause: .userPause)
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: otherWindow))
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "allowed"))
                .error == nil)

        let reopened = CanvasBoardState(document: try fixture.board.snapshot())
        #expect(!fixture.bridge.isEnabled(fixture.edge, in: reopened))
        #expect(fixture.bridge.isEnabled(fixture.edge, in: fixture.board))
    }

    @Test("Supervisor suspension disconnects the peer and blocks all later session operations")
    func suspendedCodexCannotReconnect() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        var registration = fixture.request(1, "register", provider: "codex")
        registration.threadID = UUID().uuidString
        registration.endpoint = endpoint
        registration.executable = "/local/bin/codex"
        #expect(await fixture.bridge.handle(registration).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list")).peers.first?.connected == true)

        var suspend = fixture.request(1, "suspend", client: UUID().uuidString, provider: "codex")
        suspend.endpoint = endpoint
        #expect(suspend.clientID != registration.clientID)
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[1].id)
                == "Codex shows another conversation. Go back to the linked conversation in this terminal and send a message, or start a new terminal."
        )
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list")).peers.first?.connected == false)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "blocked"))
                .error != nil)

        for operation in ["register", "bind", "list", "send", "receive"] {
            var request = registration
            request.operation = operation
            request.destination = fixture.cards[0].id.rawValue.uuidString
            request.text = "blocked"
            #expect(await fixture.bridge.handle(request).error != nil)
        }
        fixture.clock.date.addTimeInterval(16)
        registration.clientID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error != nil)
    }

    @Test("Suspension requires the terminal capability, Codex provider, and matching bound route")
    func invalidSuspensionDoesNotDisconnect() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = endpoint
        registration.executable = "/local/bin/codex"
        registration.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        var suspend = fixture.request(0, "suspend", client: UUID().uuidString, provider: "codex")
        suspend.endpoint = endpoint
        var invalid = suspend
        invalid.token = "wrong-capability"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = suspend
        invalid.clientID = "not-a-client"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = suspend
        invalid.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = suspend
        invalid.endpoint = nil
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = suspend
        invalid.provider = "claude"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list", provider: "codex")).error == nil)

        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        suspend.token = fixture.tokens[1]
        #expect(await fixture.bridge.handle(suspend).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[1].id) == "Claude connected")
    }

    @Test("A reconnected Codex terminal resumes a transport loss on its own route and thread only")
    func resumeClearsTransportLoss() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let route = CanvasLiveBridgeFixture.route()
        let thread = UUID().uuidString
        let client = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(route: route, thread: thread)).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.codexRegistration(route: route, client: client))
                .error == nil)
        // A live route has nothing to resume.
        #expect(
            await fixture.bridge.handle(fixture.resume(route: route, thread: thread)).error != nil)
        #expect(await fixture.bridge.handle(fixture.suspend(route: route)).error == nil)
        let lost = "Connection lost. Run codex again to reconnect."
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == lost)

        var invalid = fixture.resume(route: route, thread: UUID().uuidString)
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = fixture.resume(route: CanvasLiveBridgeFixture.route(), thread: thread)
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = fixture.resume(route: route, thread: thread)
        invalid.provider = "claude"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = fixture.resume(route: route, thread: thread)
        invalid.token = "wrong-capability"
        #expect(await fixture.bridge.handle(invalid).error != nil)
        invalid = fixture.resume(1, route: route, thread: thread)
        #expect(await fixture.bridge.handle(invalid).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == lost)

        #expect(
            await fixture.bridge.handle(fixture.resume(route: route, thread: thread)).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "list", client: client, provider: "codex")
            )
            .error == nil)
    }

    @Test("A changed conversation resumes on its own route and bound thread only")
    func resumeClearsSessionChangeOnTheBoundThread() async throws {
        for transportFirst in [false, true] {
            let fixture = try CanvasLiveBridgeFixture()
            let route = CanvasLiveBridgeFixture.route()
            let thread = UUID().uuidString
            let client = UUID().uuidString
            #expect(
                await fixture.bridge.handle(fixture.bind(route: route, thread: thread)).error == nil
            )
            #expect(
                await fixture.bridge.handle(
                    fixture.codexRegistration(route: route, client: client)
                ).error == nil)
            if transportFirst {
                #expect(await fixture.bridge.handle(fixture.suspend(route: route)).error == nil)
            }
            #expect(
                await fixture.bridge.handle(fixture.suspend(route: route, reason: "sessionChanged"))
                    .error == nil)
            let changed = CanvasLinkDisconnectReason.conversationChanged.message
            #expect(fixture.bridge.status(for: fixture.controllers[0].id) == changed)
            // Another thread or another route never clears it.
            #expect(
                await fixture.bridge.handle(
                    fixture.resume(route: route, thread: UUID().uuidString)
                ).error != nil)
            #expect(
                await fixture.bridge.handle(
                    fixture.resume(route: CanvasLiveBridgeFixture.route(), thread: thread)
                ).error != nil)
            #expect(fixture.bridge.status(for: fixture.controllers[0].id) == changed)
            #expect(
                await fixture.bridge.handle(fixture.resume(route: route, thread: thread)).error
                    == nil)
            #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
            #expect(fixture.bridge.codexThreadID(controllerID: fixture.controllers[0].id) == thread)
        }
    }

    @Test("Each link state change writes one line with the edge id and a fixed cause")
    func linkChangesAreLogged() async throws {
        let log = CanvasLinkLogProbe()
        let fixture = try CanvasLiveBridgeFixture(linkLog: log)
        let edge = fixture.edge.uuidString
        func line(_ change: String, _ cause: String) -> String {
            "link \(edge) \(change) cause=\(cause)"
        }
        #expect(log.lines == [line("none->paused", "board_loaded")])
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let route = CanvasLiveBridgeFixture.route()
        let thread = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: thread)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(1, route: route, client: fixture.clients[1])
            ).error == nil)
        // Nothing changed while the link was paused.
        #expect(log.lines.count == 1)
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        var suspend = fixture.suspend(1, route: route, reason: "sessionChanged")
        suspend.cause = "thread_start"
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.resume(1, route: route, thread: thread)).error
                == nil)
        // A cause that is not a fixed word is never written.
        suspend.cause = "private /path text"
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.resume(1, route: route, thread: thread)).error
                == nil)
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .agentTool)
        fixture.bridge.resumeAll(in: fixture.board)
        fixture.bridge.pauseAll(in: fixture.board)
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .profileChange)
        // Both agents go quiet; the next change names the silence.
        fixture.clock.date.addTimeInterval(20)
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        fixture.bridge.remove(fixture.controllers[1])
        let conversation = "disconnected:conversation_changed"
        #expect(
            log.lines == [
                line("none->paused", "board_loaded"),
                line("paused->live", "user_resume"),
                line("live->\(conversation)", "relay_thread_start"),
                line("\(conversation)->live", "relay_resumed"),
                line("live->\(conversation)", "relay_suspend"),
                line("\(conversation)->live", "relay_resumed"),
                line("live->paused", "agent_tool"),
                line("paused->live", "resume_all"),
                line("live->paused", "pause_all"),
                line("paused->live", "profile_change"),
                line("live->disconnected:agent_not_running", "agent_silent"),
                line(
                    "disconnected:agent_not_running->disconnected:session_ended", "terminal_ended"),
            ])
        let text = log.lines.joined(separator: "\n")
        #expect(!text.contains(thread))
        #expect(!text.contains("rafu-cdx-"))
        #expect(!text.contains("Terminal"))
        #expect(!text.contains("private"))
    }

    @Test("Only a new terminal capability clears suspension")
    func replacementCapabilityClearsSuspension() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = endpoint
        registration.executable = "/local/bin/codex"
        registration.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        var suspend = registration
        suspend.operation = "suspend"
        suspend.clientID = UUID().uuidString
        #expect(await fixture.bridge.handle(suspend).error == nil)

        let replacement = "replacement-private-capability"
        fixture.bridge.install(controller: fixture.controllers[0], token: replacement)
        #expect(await fixture.bridge.handle(registration).error != nil)
        #expect(await fixture.bridge.handle(suspend).error != nil)
        registration.token = replacement
        registration.clientID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
    }

    @Test("Peer providers identify live Claude and Codex without exposing private routes")
    func livePeerProviders() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        let initial = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(initial.peers.first?.connected == false)
        #expect(initial.peers.first?.linkState == "disconnected")
        #expect(initial.peers.first?.provider == nil)

        var registration = fixture.request(1, "register", provider: "codex")
        registration.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        registration.executable = "/local/bin/codex"
        registration.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        let claudePeers = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(claudePeers.peers.first?.provider == "codex")
        #expect(claudePeers.peers.first?.title == fixture.cards[1].title)
        #expect(claudePeers.peers.first?.kind == "Terminal")
        #expect(claudePeers.peers.first?.connected == true)
        #expect(claudePeers.peers.first?.linkState == "live")
        let codexPeers = await fixture.bridge.handle(fixture.request(1, "list", provider: "codex"))
        #expect(codexPeers.peers.first?.provider == "claude")
        let encoded = String(decoding: try JSONEncoder().encode(claudePeers), as: UTF8.self)
        #expect(!encoded.contains(fixture.tokens[1]))
        #expect(!encoded.contains("/local/bin"))
        #expect(!encoded.contains("rafu-cdx-"))

        fixture.bridge.disable(fixture.edge, in: fixture.board, cause: .userPause)
        let paused = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(paused.peers.first?.provider == nil)
        #expect(paused.peers.first?.connected == false)
        #expect(paused.peers.first?.linkState == "paused")
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        fixture.controllers[1].restart()
        let stopped = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(stopped.peers.first?.provider == nil)
        #expect(stopped.peers.first?.connected == false)
    }

    @Test("Renamed peers route by current mention and preserve UUID routing")
    func renamedPeerMentions() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        try fixture.board.edit { value in
            let index = try #require(value.cards.firstIndex { $0.id == fixture.cards[1].id })
            value.cards[index].title = "Frontend Claude"
        }
        let peers = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(peers.peers.first?.mention == "@frontend-claude")
        var named = fixture.request(0, "send", text: "first")
        named.destination = "@frontend-claude"
        #expect(await fixture.bridge.handle(named).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text) == [
                "first"
            ])

        try fixture.board.edit { value in
            let index = try #require(value.cards.firstIndex { $0.id == fixture.cards[1].id })
            value.cards[index].title = "Docs Reviewer"
        }
        #expect(await fixture.bridge.handle(named).error != nil)
        named.destination = "@DOCS-REVIEWER"
        named.text = "renamed"
        #expect(await fixture.bridge.handle(named).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text) == [
                "renamed"
            ])
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "by UUID"))
                .error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text) == [
                "by UUID"
            ])
    }

    @Test("Duplicate normalized names require a peer UUID and never choose a recipient")
    func duplicateMentionsRequireIdentity() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[2].id, behavior: .session)
        fixture.bridge.enable(
            try #require(fixture.board.connections.last?.id), in: fixture.board, cause: .userResume)
        try fixture.board.edit { value in
            for index in value.cards.indices where value.cards[index].id != fixture.cards[0].id {
                value.cards[index].title = index == 1 ? "Résumé" : "Resume"
            }
        }
        let peers = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(peers.peers.filter { $0.mention == "@resume" && $0.connected }.count == 2)
        var named = fixture.request(0, "send", text: "must not be delivered")
        named.destination = "@resume"
        let rejected = await fixture.bridge.handle(named)
        #expect(rejected.error?.contains("More than one") == true)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        #expect(await fixture.bridge.handle(fixture.request(2, "receive")).messages.isEmpty)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "explicit identity")
            ).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text) == [
                "explicit identity"
            ])
        #expect(await fixture.bridge.handle(fixture.request(2, "receive")).messages.isEmpty)
    }

    @Test("Unknown and unrelated mentions do not grant access; a paused mention only holds")
    func mentionsRequireAuthorizedConnection() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        try fixture.board.edit { value in
            let index = try #require(value.cards.firstIndex { $0.id == fixture.cards[2].id })
            value.cards[index].title = "Other Agent"
        }
        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[2].id, behavior: .related)
        fixture.bridge.enable(
            try #require(fixture.board.connections.last?.id), in: fixture.board, cause: .userResume)
        for mention in ["@unknown", "@other-agent", "@", "@!!!"] {
            var request = fixture.request(0, "send", text: "blocked")
            request.destination = mention
            #expect(await fixture.bridge.handle(request).error != nil)
        }
        let listed = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(
            listed.peers.first(where: { $0.id == fixture.cards[2].id.rawValue.uuidString })?.mention
                == nil)
        fixture.bridge.disable(fixture.edge, in: fixture.board, cause: .userPause)
        var paused = fixture.request(0, "send", text: "blocked")
        paused.destination = "@terminal-1"
        #expect(await fixture.bridge.handle(paused).toolResult?.delivered == false)
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        #expect(await fixture.bridge.handle(fixture.request(2, "receive")).messages.isEmpty)
    }

    @Test("A transport failure shows connection loss and remains closed")
    func suspensionDistinguishesTransportLoss() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        registration.executable = "/local/bin/codex"
        registration.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        var suspend = registration
        suspend.operation = "suspend"
        suspend.clientID = UUID().uuidString
        suspend.reason = "transportLost"
        #expect(await fixture.bridge.handle(suspend).error == nil)
        let expected = "Connection lost. Run codex again to reconnect."
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == expected)
        #expect(
            fixture.bridge.notice
                == "Codex lost its terminal connection. Run codex again in its terminal to reconnect."
        )
        #expect(await fixture.bridge.handle(registration).error == expected)
        // A legacy retry cannot replace the first cause with a navigation message.
        suspend.reason = nil
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == expected)
    }

    @Test("Suspension accepts fixed causes only and never displays raw failure text")
    func suspensionReasonAllowlist() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        var registration = fixture.request(0, "register", provider: "codex")
        registration.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
        registration.executable = "/local/bin/codex"
        registration.threadID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        var suspend = registration
        suspend.operation = "suspend"
        suspend.clientID = UUID().uuidString
        suspend.reason = "malformed frame: private payload"
        #expect(await fixture.bridge.handle(suspend).error == "Unsupported suspension reason.")
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        #expect(fixture.bridge.notice == nil)
        suspend.reason = "sessionChanged"
        #expect(await fixture.bridge.handle(suspend).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id)
                == "Codex shows another conversation. Go back to the linked conversation in this terminal and send a message, or start a new terminal."
        )
        #expect(
            fixture.bridge.notice
                == "Codex shows another conversation. Go back to the linked conversation in this terminal and send a message, or start a new terminal."
        )
    }

    // MARK: Relaunching Codex in the same terminal

    @Test("A relaunched Codex binds and registers after the previous run released the route")
    func codexRebindAfterPreviousCodexExit() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let first = CanvasLiveBridgeFixture.route()
        let second = CanvasLiveBridgeFixture.route()
        let firstClient = UUID().uuidString
        #expect(await fixture.bridge.handle(fixture.bind(route: first)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: first, client: firstClient)
            ).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")

        #expect(await fixture.bridge.handle(fixture.release(route: first)).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id)
                == "Run claude, codex, agy or grok to connect")

        let secondThread = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(route: second, thread: secondThread)).error
                == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: second, client: UUID().uuidString)
            ).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
    }

    @Test("A relaunched Codex replaces a route whose agent never unregistered")
    func codexRebindAfterUnregisterFailed() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let first = CanvasLiveBridgeFixture.route()
        let second = CanvasLiveBridgeFixture.route()
        let firstClient = UUID().uuidString
        let secondClient = UUID().uuidString
        #expect(await fixture.bridge.handle(fixture.bind(route: first)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: first, client: firstClient)
            ).error == nil)

        fixture.clock.date.addTimeInterval(16)
        #expect(await fixture.bridge.handle(fixture.bind(route: second)).error == nil)
        // The old client lost its registration, and it cannot retake the new route.
        var receive = fixture.request(0, "receive", client: firstClient, provider: "codex")
        let lost = await fixture.bridge.handle(receive)
        #expect(lost.error == CanvasBridgeResponse.unregisteredMessage)
        #expect(lost.code == CanvasBridgeResponse.unregisteredCode)
        receive = fixture.codexRegistration(route: first, client: firstClient)
        #expect(await fixture.bridge.handle(receive).error != nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: second, client: secondClient)
            ).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
    }

    @Test("A relaunched Codex replaces a suspended route at once and clears its notice")
    func codexRebindAfterSuspension() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let first = CanvasLiveBridgeFixture.route()
        let second = CanvasLiveBridgeFixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: first)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: first, client: UUID().uuidString)
            ).error == nil)
        #expect(await fixture.bridge.handle(fixture.suspend(route: first)).error == nil)
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id)
                == "Connection lost. Run codex again to reconnect.")
        #expect(fixture.bridge.notice != nil)

        #expect(await fixture.bridge.handle(fixture.bind(route: second)).error == nil)
        #expect(fixture.bridge.notice == nil)
        let client = UUID().uuidString
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: second, client: client)
            ).error == nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "list", client: client, provider: "codex")
            ).error == nil)
    }

    @Test("A second agent is refused while the first holds a fresh route")
    func concurrentSecondAgentStillRefused() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let first = CanvasLiveBridgeFixture.route()
        let second = CanvasLiveBridgeFixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: first)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: first, client: UUID().uuidString)
            ).error == nil)

        #expect(await fixture.bridge.handle(fixture.bind(route: second)).error != nil)
        var claude = fixture.request(0, "register", client: UUID().uuidString)
        #expect(await fixture.bridge.handle(claude).error != nil)
        claude = fixture.codexRegistration(route: second, client: UUID().uuidString)
        #expect(await fixture.bridge.handle(claude).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")

        fixture.clock.date.addTimeInterval(16)
        #expect(await fixture.bridge.handle(fixture.bind(route: second)).error == nil)
    }

    @Test("Release needs the matching route and changes nothing otherwise")
    func releaseRequiresMatchingEndpoint() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let route = CanvasLiveBridgeFixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: route)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(route: route, client: UUID().uuidString)
            ).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.release(route: CanvasLiveBridgeFixture.route()))
                .error != nil)
        var claude = fixture.release(route: route)
        claude.provider = "claude"
        #expect(await fixture.bridge.handle(claude).error != nil)
        var other = fixture.release(1, route: route)
        other.token = "wrong-capability"
        #expect(await fixture.bridge.handle(other).error != nil)
        #expect(fixture.bridge.status(for: fixture.controllers[0].id) == "Codex connected")
    }

    @Test("An agent can unregister while its route is suspended")
    func unregisterWorksWhileSuspended() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let route = CanvasLiveBridgeFixture.route()
        let client = UUID().uuidString
        #expect(await fixture.bridge.handle(fixture.bind(route: route)).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.codexRegistration(route: route, client: client))
                .error == nil)
        #expect(await fixture.bridge.handle(fixture.suspend(route: route)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "unregister", client: client, provider: "codex")
            ).error == nil)
        // The route stays suspended until a new run replaces it.
        #expect(
            fixture.bridge.status(for: fixture.controllers[0].id)
                == "Connection lost. Run codex again to reconnect.")
        #expect(
            await fixture.bridge.handle(fixture.request(0, "list", client: client)).error != nil)
        #expect(
            await fixture.bridge.handle(fixture.bind(route: CanvasLiveBridgeFixture.route()))
                .error == nil)
    }

    @Test("An unknown client is told to register again")
    func unknownClientGetsAStableCode() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let unknown = await fixture.bridge.handle(
            fixture.request(0, "list", client: UUID().uuidString))
        #expect(unknown.code == CanvasBridgeResponse.unregisteredCode)
    }

    @Test("The power activity is held only while an agent route exists")
    func activityHeldOnlyWhileAgentsAreConnected() async throws {
        let probe = CanvasActivityProbe()
        let fixture = try CanvasLiveBridgeFixture(activity: probe)
        #expect(probe.options.isEmpty)

        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(probe.options.count == 1)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        #expect(probe.options.count == 1)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "unregister")).error == nil)
        #expect(probe.active == 1)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "unregister")).error == nil)
        #expect(probe.active == 0)

        let route = CanvasLiveBridgeFixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: route)).error == nil)
        #expect(probe.active == 1)
        #expect(await fixture.bridge.handle(fixture.suspend(route: route)).error == nil)
        #expect(probe.active == 0)
        #expect(
            await fixture.bridge.handle(fixture.bind(route: CanvasLiveBridgeFixture.route()))
                .error == nil)
        #expect(probe.active == 1)
        fixture.bridge.remove(fixture.controllers[0])
        #expect(probe.active == 0)

        // Prevent App Nap only. Never keep the Mac or the display awake.
        for options in probe.options {
            #expect(options == .userInitiatedAllowingIdleSystemSleep)
            #expect(!options.contains(.idleSystemSleepDisabled))
            #expect(!options.contains(.idleDisplaySleepDisabled))
        }
    }

    @Test("A released Codex route ends the activity")
    func releaseEndsActivity() async throws {
        let probe = CanvasActivityProbe()
        let fixture = try CanvasLiveBridgeFixture(activity: probe)
        let route = CanvasLiveBridgeFixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: route)).error == nil)
        #expect(probe.active == 1)
        #expect(await fixture.bridge.handle(fixture.release(route: route)).error == nil)
        #expect(probe.active == 0)
    }

    // MARK: Per-link state (redesign W6b)

    @Test("A new message link is Paused until the user resumes it, and pause is per link")
    func perLinkPauseAndResume() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let edge = try #require(fixture.board.connections.first)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .paused)
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .paused)
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .paused)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "held"))
                .toolResult?.delivered == false)

        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[2].id, behavior: .session)
        let second = try #require(fixture.board.connections.last)
        fixture.bridge.resumeAll(in: fixture.board)
        let states = fixture.bridge.linkStates(in: fixture.board)
        #expect(states[fixture.edge] == .live)
        // The third terminal has a capability but no connected agent.
        #expect(states[second.id] == .disconnected(.agentNotRunning))
        fixture.bridge.pauseAll(in: fixture.board)
        #expect(
            fixture.bridge.linkStates(in: fixture.board).values.allSatisfy { $0 == .paused })
    }

    @Test("A stopped terminal makes the link Disconnected, not Failed")
    func stoppedTerminalDisconnects() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let edge = try #require(fixture.board.connections.first)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
        fixture.bridge.remove(fixture.controllers[1])
        #expect(
            fixture.bridge.linkState(of: edge, in: fixture.board)
                == .disconnected(.sessionEnded))
    }

    @Test("A quit agent leaves the terminal running but the link Disconnected")
    func quitAgentDisconnects() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let edge = try #require(fixture.board.connections.first)
        #expect(await fixture.bridge.handle(fixture.request(0, "unregister")).error == nil)
        #expect(
            fixture.bridge.linkState(of: edge, in: fixture.board)
                == .disconnected(.agentNotRunning))
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
    }

    @Test("A changed Codex conversation and a lost transport map to their own reasons")
    func suspensionMapsToDisconnected() async throws {
        for (reason, expected) in [
            ("sessionChanged", CanvasLinkDisconnectReason.conversationChanged),
            ("transportLost", CanvasLinkDisconnectReason.connectionLost),
        ] {
            let fixture = try CanvasLiveBridgeFixture()
            #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
            var registration = fixture.request(1, "register", provider: "codex")
            registration.threadID = UUID().uuidString
            registration.endpoint = "unix:///tmp/rafu-cdx-\(UUID().uuidString)/socket"
            registration.executable = "/local/bin/codex"
            #expect(await fixture.bridge.handle(registration).error == nil)
            fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
            let edge = try #require(fixture.board.connections.first)
            #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
            var suspend = registration
            suspend.operation = "suspend"
            suspend.clientID = UUID().uuidString
            suspend.reason = reason
            #expect(await fixture.bridge.handle(suspend).error == nil)
            #expect(
                fixture.bridge.linkState(of: edge, in: fixture.board) == .disconnected(expected))
        }
    }

    @Test("A refused send marks the link Failed until the next accepted message or user action")
    func refusedSendFails() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        let edge = try #require(fixture.board.connections.first)
        for index in 0..<16 {
            #expect(
                await fixture.bridge.handle(
                    fixture.request(0, "send", destination: 1, text: "m\(index)")
                ).error == nil)
        }
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
        let refused = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "overflow"))
        #expect(refused.error == "The destination inbox is full.")
        #expect(
            fixture.bridge.linkState(of: edge, in: fixture.board)
                == .failed("The destination inbox is full."))
        // Draining makes room, and the next accepted message clears the failure.
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.count == 1)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "ok"))
                .error == nil)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
        // Pausing and resuming also clear a recorded refusal.
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "full"))
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board).kind == .failed)
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(fixture.bridge.linkState(of: edge, in: fixture.board) == .live)
    }

    @Test("An accepted message publishes its connection and direction, never its body")
    func acceptedMessageEvent() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(fixture.bridge.lastMessageEvent == nil)
        #expect(
            fixture.bridge.activity(of: fixture.edge, in: fixture.board).count == 0)
        #expect(
            await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "forward")
            ).error == nil)
        var event = try #require(fixture.bridge.lastMessageEvent)
        #expect(event.connectionID == fixture.edge)
        #expect(event.direction == .forward)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "send", destination: 0, text: "back"))
                .error == nil)
        event = try #require(fixture.bridge.lastMessageEvent)
        #expect(event.direction == .reverse)
        let activity = fixture.bridge.activity(of: fixture.edge, in: fixture.board)
        #expect(activity.count == 2)
        #expect(activity.serial == 2)
        // A refused send is not an event.
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "held"))
        #expect(fixture.bridge.activity(of: fixture.edge, in: fixture.board).count == 2)
    }
}

/// The start-up window of a peer: its terminal runs, but its agent has not
/// connected yet. A message then waits; it does not fail the link.
@Suite("Canvas messages to a peer that is still starting")
@MainActor
struct CanvasHeldMessageTests {
    /// Bounded by a wall-clock deadline: waits until `done`. The flush runs in
    /// its own task. A missed deadline shows in the assertions that follow.
    private func settle(_ done: () -> Bool) async {
        _ = await waitUntil { done() }
    }

    private func quiet() async {
        for _ in 0..<100 { await Task.yield() }
    }

    private func held(_ fixture: CanvasLiveBridgeFixture, _ index: Int) -> Int {
        fixture.bridge.heldMessageCount(for: fixture.controllers[index].id)
    }

    private func state(_ fixture: CanvasLiveBridgeFixture) throws -> CanvasLinkState {
        let edge = try #require(fixture.board.connections.first)
        return fixture.bridge.linkState(of: edge, in: fixture.board)
    }

    @Test(
        "A message to a starting peer is held, keeps the link out of Failed, then arrives in order")
    func heldUntilTheStartingPeerConnects() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)

        let first = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "first"))
        let second = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "second"))
        #expect(first.error == nil)
        #expect(second.error == nil)
        #expect(first.toolResult?.delivered == false)
        #expect(first.toolResult?.message?.contains("Held") == true)
        #expect(held(fixture, 1) == 2)
        // Not connected yet is Disconnected, never Failed.
        #expect(try state(fixture) == .disconnected(.agentNotRunning))

        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        await settle { held(fixture, 1) == 0 }
        #expect(try state(fixture) == .live)
        let one = await fixture.bridge.handle(fixture.request(1, "receive"))
        let two = await fixture.bridge.handle(fixture.request(1, "receive"))
        #expect([one.messages.first?.text, two.messages.first?.text] == ["first", "second"])
        #expect(
            one.messages.first?.source == fixture.cards[0].id.rawValue.uuidString)
        #expect(fixture.bridge.lastMessageEvent?.connectionID == fixture.edge)
    }

    @Test(
        "Codex registers before its supervisor binds the thread: the message waits, the link stays Live"
    )
    func codexRegisteredBeforeItHasAThread() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let route = CanvasLiveBridgeFixture.route()
        // The start order that used to fail the link: A created B with a prompt
        // and a link, B's MCP client registered, A sent a second message before
        // the thread and route were known.
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(1, route: route, client: fixture.clients[1])
            ).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)

        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "second message"))
        #expect(sent.error == nil)
        #expect(sent.toolResult?.delivered == false)
        #expect(fixture.codex.attempts == 0)
        #expect(held(fixture, 1) == 1)
        #expect(try state(fixture) == .live)

        let thread = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: thread)).error == nil)
        await settle { held(fixture, 1) == 0 }
        #expect(fixture.codex.sent.map(\.thread) == [thread])
        #expect(fixture.codex.sent.first?.text.contains("second message") == true)
        #expect(try state(fixture) == .live)
        #expect(fixture.bridge.lastMessageEvent?.connectionID == fixture.edge)
    }

    /// A Codex peer that is bound and registered, with its link Live.
    private func codexPeer(_ fixture: CanvasLiveBridgeFixture) async throws {
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let route = CanvasLiveBridgeFixture.route()
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: UUID().uuidString))
                .error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(1, route: route, client: fixture.clients[1])
            ).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
    }

    private func heartbeat(_ fixture: CanvasLiveBridgeFixture) async {
        _ = await fixture.bridge.handle(fixture.request(0, "receive"))
        _ = await fixture.bridge.handle(fixture.request(1, "receive", provider: "codex"))
    }

    @Test("A Codex refusal right after it connected is retried, not a failure")
    func codexRefusalDuringStartIsRetried() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        try await codexPeer(fixture)
        fixture.codex.refusals = 1
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "retry me"))
        #expect(sent.error == nil)
        #expect(sent.toolResult?.delivered == false)
        #expect(try state(fixture) == .live)

        // Before the retry time the heartbeat does not try again.
        await heartbeat(fixture)
        await quiet()
        #expect(fixture.codex.attempts == 1)

        fixture.clock.date.addTimeInterval(CanvasLiveBridge.retryInterval + 1)
        await heartbeat(fixture)
        await settle { held(fixture, 1) == 0 }
        #expect(fixture.codex.attempts == 2)
        #expect(fixture.codex.sent.count == 1)
        #expect(try state(fixture) == .live)
    }

    @Test("A message held for Codex survives a changed conversation and goes after the resume")
    func heldMessageSurvivesAChangedConversation() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let route = CanvasLiveBridgeFixture.route()
        let thread = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: thread)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(1, route: route, client: fixture.clients[1])
            ).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        fixture.codex.refusals = 1
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "wait for me"))
        #expect(sent.toolResult?.delivered == false)
        #expect(
            await fixture.bridge.handle(
                fixture.suspend(1, route: route, reason: "sessionChanged")
            ).error == nil)
        #expect(try state(fixture) == .disconnected(.conversationChanged))
        #expect(held(fixture, 1) == 1)

        fixture.clock.date.addTimeInterval(CanvasLiveBridge.retryInterval + 1)
        #expect(
            await fixture.bridge.handle(fixture.resume(1, route: route, thread: thread)).error
                == nil)
        await settle { held(fixture, 1) == 0 }
        #expect(fixture.codex.sent.map(\.thread) == [thread])
        #expect(try state(fixture) == .live)
    }

    @Test("A helper registration cannot move a supervisor-bound Codex route to another thread")
    func helperCannotChangeTheBoundThread() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        let route = CanvasLiveBridgeFixture.route()
        let thread = UUID().uuidString
        let side = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: thread)).error == nil)
        var registration = fixture.codexRegistration(1, route: route, client: fixture.clients[1])
        registration.threadID = side
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(fixture.bridge.codexThreadID(controllerID: fixture.controllers[1].id) == thread)
        // A new helper after the old one left: the supervisor still owns the thread.
        #expect(
            await fixture.bridge.handle(
                fixture.request(1, "unregister", provider: "codex")
            ).error == nil)
        registration.clientID = UUID().uuidString
        #expect(await fixture.bridge.handle(registration).error == nil)
        #expect(fixture.bridge.codexThreadID(controllerID: fixture.controllers[1].id) == thread)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "to the bound thread"))
        #expect(sent.toolResult?.delivered == true)
        #expect(fixture.codex.sent.map(\.thread) == [thread])
    }

    @Test("A Codex refusal long after it connected is a real failure")
    func codexRefusalAfterTheGraceFails() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        try await codexPeer(fixture)
        for _ in 0..<5 {
            fixture.clock.date.addTimeInterval(10)
            await heartbeat(fixture)
        }
        fixture.codex.refusals = 1
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "late"))
        #expect(sent.error?.contains("could not accept") == true)
        #expect(held(fixture, 1) == 0)
        #expect(try state(fixture).kind == .failed)
    }

    @Test("A held message the peer never takes expires, and the link then shows Failed")
    func heldMessageExpires() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "lost"))
        #expect(held(fixture, 1) == 1)

        fixture.clock.date.addTimeInterval(CanvasLiveBridge.heldLifetime + 1)
        fixture.bridge.expireHeldMessages()
        #expect(held(fixture, 1) == 0)
        // The sender and the late peer both connect: the failure is visible.
        _ = await fixture.bridge.handle(fixture.request(0, "receive"))
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        #expect(
            try state(fixture)
                == .failed("The peer did not connect in time. Send the message again."))
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("A plain shell or a quit agent is not starting: its sender gets an error")
    func notStartingIsAnError() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        // No agent was ever expected in the second node.
        let plain = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "hello"))
        #expect(plain.error?.contains("Connect two live terminal nodes") == true)
        #expect(held(fixture, 1) == 0)

        // An agent that connected and then quit is not starting either.
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "unregister")).error == nil)
        let quit = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "hello"))
        #expect(quit.error?.contains("Connect two live terminal nodes") == true)
        #expect(held(fixture, 1) == 0)
        #expect(try state(fixture).kind != .failed)
    }

    @Test("A held message says why it waits, in its own words for each cause")
    func holdTextsNameTheirCause() async throws {
        // 1. The peer has no client yet.
        let starting = try CanvasLiveBridgeFixture()
        starting.hints.cards = [starting.cards[1].id]
        #expect(await starting.bridge.handle(starting.request(0, "register")).error == nil)
        starting.bridge.enable(starting.edge, in: starting.board, cause: .userResume)
        let notConnected = await starting.bridge.handle(
            starting.request(0, "send", destination: 1, text: "one"))
        let notConnectedText = try #require(notConnected.toolResult?.message)
        #expect(notConnectedText.contains("not connected yet"))
        #expect(notConnectedText.contains("5 minutes"))

        // 2. The peer is connected, but its Codex agent has no thread yet.
        let notReady = try CanvasLiveBridgeFixture()
        #expect(await notReady.bridge.handle(notReady.request(0, "register")).error == nil)
        #expect(
            await notReady.bridge.handle(
                notReady.codexRegistration(
                    1, route: CanvasLiveBridgeFixture.route(), client: notReady.clients[1])
            ).error == nil)
        notReady.bridge.enable(notReady.edge, in: notReady.board, cause: .userResume)
        let notReadyText = try #require(
            await notReady.bridge.handle(
                notReady.request(0, "send", destination: 1, text: "three")
            ).toolResult?.message)
        #expect(notReadyText.contains("is connected, but its agent cannot take messages yet"))
        #expect(!notReadyText.contains("not connected yet"))

        // 4. The peer is connected, and earlier held messages go first.
        let behindText = try #require(
            await notReady.bridge.handle(
                notReady.request(0, "send", destination: 1, text: "four")
            ).toolResult?.message)
        #expect(behindText.contains("earlier messages"))
        #expect(!behindText.contains("not connected yet"))

        // 3. Codex refused the message while it started.
        let refused = try CanvasLiveBridgeFixture()
        try await codexPeer(refused)
        refused.codex.refusals = 1
        let refusedText = try #require(
            await refused.bridge.handle(
                refused.request(0, "send", destination: 1, text: "four")
            ).toolResult?.message)
        #expect(refusedText.contains("refused the message while it starts"))
        #expect(!refusedText.contains("not connected yet"))
    }

    @Test("A message that expired shows as lastDelivery in list_connections, with no pending")
    func expiredMessageIsVisibleToTheSender() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "lost"))

        let waiting = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(waiting.peers.first?.pending == 1)
        #expect(waiting.peers.first?.lastDelivery == nil)

        fixture.clock.date.addTimeInterval(CanvasLiveBridge.heldLifetime + 1)
        fixture.bridge.expireHeldMessages()
        _ = await fixture.bridge.handle(fixture.request(0, "receive"))
        let listed = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(listed.peers.first?.pending == 0)
        #expect(listed.peers.first?.lastDelivery == "expired")

        // The next message the peer takes clears it.
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "again"))
        await settle { held(fixture, 1) == 0 }
        let cleared = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(cleared.peers.first?.lastDelivery == nil)
    }

    @Test("An accepted message to a Codex peer tells the sender how to wake an idle agent")
    func acceptedCodexSendNamesTerminalSend() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        try await codexPeer(fixture)
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "work"))
        #expect(sent.toolResult?.delivered == true)
        #expect(sent.toolResult?.message?.contains("terminal_send") == true)
        // A busy Codex takes the message when its current turn ends.
        #expect(sent.toolResult?.message?.contains("when its current turn ends") == true)
        // The text Codex receives names the sender and how to answer.
        let received = try #require(fixture.codex.sent.first?.text)
        #expect(received.hasPrefix("Ensemble message from @terminal-0 (peer id "))
        #expect(received.contains(fixture.cards[0].id.rawValue.uuidString))
        #expect(received.hasSuffix("\nwork"))

        // A Claude peer reads its inbox on its own: no terminal_send advice.
        let claude = try CanvasLiveBridgeFixture()
        await claude.registerPair()
        let plain = await claude.bridge.handle(
            claude.request(0, "send", destination: 1, text: "work"))
        #expect(plain.toolResult?.message?.contains("terminal_send") == false)
        #expect(plain.toolResult?.message?.contains("Codex") == false)
    }

    @Test("A Codex client that sends no route keys keeps the bound route and thread")
    func codexRegistrationWithoutRouteKeepsTheRoute() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        try await codexPeer(fixture)
        // The first client went quiet; a new MCP client registers without route keys.
        fixture.clock.date.addTimeInterval(20)
        _ = await fixture.bridge.handle(fixture.request(0, "receive"))
        let client = UUID().uuidString
        let registration = fixture.request(1, "register", client: client, provider: "codex")
        #expect(await fixture.bridge.handle(registration).error == nil)

        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "still routed"))
        #expect(sent.toolResult?.delivered == true)
        #expect(fixture.codex.sent.count == 1)
        #expect(held(fixture, 1) == 0)
    }

    @Test("Held messages are bounded, and a pause keeps them for the resume")
    func heldMessagesAreBoundedAndPauseKeepsThem() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        for index in 0..<CanvasLiveBridge.heldLimit {
            let held = await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "m\(index)"))
            #expect(held.error == nil)
        }
        let over = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "one too many"))
        #expect(over.error?.contains("already wait") == true)
        #expect(held(fixture, 1) == CanvasLiveBridge.heldLimit)
        #expect(try state(fixture).kind != .failed)

        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(held(fixture, 1) == CanvasLiveBridge.heldLimit)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
        await quiet()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)

        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        await settle { held(fixture, 1) == 0 }
        let first = await fixture.bridge.handle(fixture.request(1, "receive"))
        #expect(first.messages.map(\.text) == ["m0"])
    }

    // MARK: Paused link

    private func pausedPair() async throws -> CanvasLiveBridgeFixture {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        return fixture
    }

    private func send(_ text: String, _ fixture: CanvasLiveBridgeFixture, from: Int = 0) async
        -> CanvasBridgeResponse
    {
        await fixture.bridge.handle(fixture.request(from, "send", destination: 1, text: text))
    }

    private func log(_ fixture: CanvasLiveBridgeFixture, _ index: Int) -> [ChatPeerLogEntry] {
        fixture.bridge.peerLog.entries(controllerID: fixture.controllers[index].id)
    }

    @Test("Messages on a paused link wait, then arrive in order after the resume")
    func pausedLinkHoldsThenDelivers() async throws {
        let fixture = try await pausedPair()
        #expect(await send("first", fixture).toolResult?.delivered == false)
        #expect(await send("second", fixture).toolResult?.delivered == false)
        await quiet()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
        let listed = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(listed.peers.first?.linkState == "paused")
        #expect(listed.peers.first?.pending == 2)
        #expect(log(fixture, 0).map(\.message.state) == [.held, .held])
        let ids = log(fixture, 1).map(\.id)

        fixture.bridge.resumeAll(in: fixture.board)
        #expect(await send("third", fixture).toolResult?.delivered == false)
        await settle { held(fixture, 1) == 0 }
        var texts: [String] = []
        for _ in 0..<3 {
            texts += await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text)
        }
        #expect(texts == ["first", "second", "third"])
        #expect(log(fixture, 0).map(\.message.state) == [.delivered, .delivered, .delivered])
        #expect(Array(log(fixture, 1).map(\.id).prefix(2)) == ids)
    }

    @Test("A message that waits on a paused link holds back no other sender")
    func pausedLinkBlocksOnlyItself() async throws {
        let fixture = try await pausedPair()
        #expect(await fixture.bridge.handle(fixture.request(2, "register")).error == nil)
        try fixture.board.addConnection(
            from: fixture.cards[2].id, to: fixture.cards[1].id, behavior: .session)
        fixture.bridge.resume(
            try #require(fixture.board.connections.last?.id), in: fixture.board, cause: .userResume)
        _ = await send("waits", fixture)
        #expect(await send("goes", fixture, from: 2).toolResult?.delivered == true)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text)
                == ["goes"])
        #expect(held(fixture, 1) == 1)
    }

    @Test("A held message never goes out after its link was removed, also after Undo and Resume")
    func removedLinkDropsHeld() async throws {
        let fixture = try await pausedPair()
        _ = await send("secret", fixture)
        #expect(held(fixture, 1) == 1)
        try fixture.board.edit { $0.connections.removeAll { $0.id == fixture.edge } }
        #expect(held(fixture, 1) == 0)
        #expect(log(fixture, 0).isEmpty)
        #expect(log(fixture, 1).isEmpty)

        fixture.board.performUndo()
        #expect(fixture.board.connections.map(\.id) == [fixture.edge])
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        await quiet()
        #expect(await fixture.bridge.handle(fixture.request(1, "receive")).messages.isEmpty)
    }

    @Test("A message on a link that stays paused expires, and the sender can see it")
    func pausedMessageExpires() async throws {
        let fixture = try await pausedPair()
        _ = await send("late", fixture)
        fixture.clock.date.addTimeInterval(CanvasLiveBridge.heldLifetime + 1)
        fixture.bridge.expireHeldMessages()
        #expect(held(fixture, 1) == 0)
        #expect(log(fixture, 0).isEmpty)
        #expect(try state(fixture) == .paused)
        let listed = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(listed.peers.first?.pending == 0)
        #expect(listed.peers.first?.lastDelivery == "expired")
    }

    @Test("A paused link to a node with no agent holds nothing; the limit has its own words")
    func pausedLinkRefusals() async throws {
        let fixture = try await pausedPair()
        for index in 0..<CanvasLiveBridge.heldLimit { _ = await send("m\(index)", fixture) }
        #expect(await send("over", fixture).error?.contains("Call link_set_state live") == true)

        let empty = try await pausedPair()
        #expect(await empty.bridge.handle(empty.request(1, "unregister")).error == nil)
        #expect(await send("hello", empty).error?.contains("no agent is connected") == true)
        #expect(held(empty, 1) == 0)
    }

    @Test("Both terminals log a message; a terminal that goes away loses its log")
    func messagesAreLogged() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await fixture.registerPair()
        #expect(await send("hello", fixture).toolResult?.delivered == true)
        let sent = try #require(log(fixture, 0).first)
        let received = try #require(log(fixture, 1).first)
        #expect(sent.id == received.id)
        #expect(sent.message.direction == .sent)
        #expect(sent.message.peerName == "@terminal-1")
        #expect(received.message.peerName == "@terminal-0")
        #expect(sent.peerCardID == fixture.cards[1].id)
        #expect(sent.message.text == "hello")
        #expect(sent.message.state == .delivered)
        #expect(sent.message.form == .bridgeLog)
        #expect(received.message.direction == .received)
        #expect(received.peerCardID == fixture.cards[0].id)

        fixture.bridge.remove(fixture.controllers[1])
        #expect(log(fixture, 1).isEmpty)
        #expect(log(fixture, 0).count == 1)
    }
}

/// Antigravity (`agy`) is a tools-only peer: its messages wait in the inbox
/// until it calls `receive_messages`; its heartbeat never takes one.
@Suite("Canvas messages to an Antigravity peer")
@MainActor
struct CanvasAntigravityPeerTests {
    private func registerAntigravity(_ fixture: CanvasLiveBridgeFixture) async {
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "register", provider: "agy")).error
                == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
    }

    @Test("An agy peer registers, takes a message only with receive, never with heartbeat")
    func inboxAndHeartbeat() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await registerAntigravity(fixture)
        #expect(fixture.bridge.status(for: fixture.controllers[1].id) == "Antigravity connected")
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "work"))
        #expect(sent.toolResult?.delivered == true)
        #expect(sent.toolResult?.message?.contains("receive_messages") == true)
        #expect(sent.toolResult?.message?.contains("terminal_send") == true)
        #expect(sent.toolResult?.message?.contains("Codex") == false)

        let beat = await fixture.bridge.handle(fixture.request(1, "heartbeat", provider: "agy"))
        #expect(beat.error == nil)
        #expect(beat.messages.isEmpty)
        let received = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(received.messages.map(\.text) == ["work"])
        #expect(received.messages.first?.sourceMention == "@terminal-0")
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy")).messages
                .isEmpty)
        // The peer list names the provider.
        let list = await fixture.bridge.handle(fixture.request(0, "list"))
        #expect(
            list.peers.first { $0.id == fixture.cards[1].id.rawValue.uuidString }?.provider
                == "agy")
    }

    @Test("Sixteen messages fill an agy inbox")
    func inboxBound() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await registerAntigravity(fixture)
        for index in 0..<16 {
            let sent = await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: "m\(index)"))
            #expect(sent.error == nil)
        }
        let full = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "one more"))
        #expect(full.error == "The destination inbox is full.")
    }

    @Test("The agy heartbeat keeps the route live past the freshness window")
    func heartbeatKeepsTheRouteLive() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await registerAntigravity(fixture)
        for _ in 0..<3 {
            fixture.clock.date.addTimeInterval(10)
            _ = await fixture.bridge.handle(fixture.request(0, "heartbeat"))
            #expect(
                await fixture.bridge.handle(fixture.request(1, "heartbeat", provider: "agy")).error
                    == nil)
        }
        #expect(fixture.bridge.status(for: fixture.controllers[1].id) == "Antigravity connected")
        fixture.clock.date.addTimeInterval(16)
        #expect(
            fixture.bridge.status(for: fixture.controllers[1].id)
                == "Run claude, codex, agy or grok to connect")
    }

    @Test("A message held while agy starts is sent when it registers")
    func heldUntilAntigravityConnects() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        fixture.hints.cards = [fixture.cards[1].id]
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        let held = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "first"))
        #expect(held.toolResult?.delivered == false)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "register", provider: "agy")).error
                == nil)
        _ = await waitUntil {
            fixture.bridge.heldMessageCount(for: fixture.controllers[1].id) == 0
        }
        let received = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(received.messages.map(\.text) == ["first"])
    }

    @Test("An agy client cannot change its provider")
    func providerChangeRefused() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        await registerAntigravity(fixture)
        let changed = await fixture.bridge.handle(
            fixture.request(1, "register", provider: "claude"))
        #expect(changed.error == "The session provider cannot change.")
        let other = await fixture.bridge.handle(fixture.request(1, "register", provider: "gemini"))
        #expect(other.error != nil)
    }
}

/// Records the Antigravity marker writes in call order, with no file.
private final class MessageNoteProbe: Sendable {
    let calls = Mutex<[String]>([])

    var writer: CanvasMessageNoteWriter {
        CanvasMessageNoteWriter(
            arm: { token in self.calls.withLock { $0.append("arm \(token)") } },
            clear: { token in self.calls.withLock { $0.append("clear \(token)") } },
            clearAll: { self.calls.withLock { $0.append("clearAll") } })
    }

    var all: [String] { calls.withLock { $0 } }

    func reset() { calls.withLock { $0 = [] } }
}

/// The marker that tells a busy Antigravity agent at its turn end that
/// Ensemble messages wait (`AntigravityMessageNote`).
@Suite("Antigravity message markers in the bridge")
@MainActor
struct CanvasAntigravityMessageNoteTests {
    private func fixture(peer provider: String = "agy") async throws -> (
        CanvasLiveBridgeFixture, MessageNoteProbe
    ) {
        let fixture = try CanvasLiveBridgeFixture()
        let probe = MessageNoteProbe()
        fixture.bridge.installMessageNotes(probe.writer)
        #expect(probe.all == ["clearAll"])
        probe.reset()
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "register", provider: provider)).error
                == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        return (fixture, probe)
    }

    @Test("Each message to an agy peer writes the marker once; the last receive clears it")
    func armAndClear() async throws {
        let (fixture, probe) = try await fixture()
        let target = fixture.controllers[1].id
        let token = fixture.tokens[1]
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 0)
        for text in ["one", "two"] {
            let sent = await fixture.bridge.handle(
                fixture.request(0, "send", destination: 1, text: text))
            #expect(sent.toolResult?.delivered == true)
        }
        #expect(probe.all == ["arm \(token)", "arm \(token)"])
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 2)
        _ = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 1)
        #expect(probe.all.filter { $0.hasPrefix("clear") }.isEmpty)
        _ = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 0)
        #expect(probe.all.last == "clear \(token)")
        // The writer gets the token only, never message text.
        #expect(probe.all.allSatisfy { !$0.contains("one") && !$0.contains("two") })
    }

    @Test("Pausing the link clears the marker and the count")
    func pauseClears() async throws {
        let (fixture, probe) = try await fixture()
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        #expect(fixture.bridge.antigravityWaitingCount(for: fixture.controllers[1].id) == 1)
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(fixture.bridge.antigravityWaitingCount(for: fixture.controllers[1].id) == 0)
        #expect(probe.all.last == "clear \(fixture.tokens[1])")
        // Resuming the link makes the waiting message deliverable again.
        fixture.bridge.resume(fixture.edge, in: fixture.board, cause: .userResume)
        #expect(fixture.bridge.antigravityWaitingCount(for: fixture.controllers[1].id) == 1)
        #expect(probe.all.last == "arm \(fixture.tokens[1])")
    }

    @Test("A paused link writes no marker")
    func pausedLinkWritesNothing() async throws {
        let (fixture, probe) = try await fixture()
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "x"))
        #expect(sent.toolResult?.delivered == false)
        #expect(probe.all.isEmpty)
    }

    @Test("A Claude peer gets no marker")
    func claudeGetsNoMarker() async throws {
        let (fixture, probe) = try await fixture(peer: "claude")
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "x"))
        #expect(sent.toolResult?.delivered == true)
        #expect(probe.all.isEmpty)
        #expect(fixture.bridge.antigravityWaitingCount(for: fixture.controllers[1].id) == 0)
    }

    @Test("A Codex peer gets no marker")
    func codexGetsNoMarker() async throws {
        let fixture = try CanvasLiveBridgeFixture()
        let probe = MessageNoteProbe()
        fixture.bridge.installMessageNotes(probe.writer)
        probe.reset()
        let route = CanvasLiveBridgeFixture.route()
        let thread = UUID().uuidString
        #expect(
            await fixture.bridge.handle(fixture.bind(1, route: route, thread: thread)).error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.codexRegistration(1, route: route, client: fixture.clients[1])
            ).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume)
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "x"))
        #expect(sent.toolResult?.delivered == true)
        #expect(fixture.codex.sent.count == 1)
        #expect(probe.all.isEmpty)
    }

    @Test("The sender is told that an agy peer learns of the message at its turn end")
    func senderText() async throws {
        let (fixture, _) = try await fixture()
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "x"))
        #expect(sent.toolResult?.message?.contains("at the end of its turn") == true)
    }

    @Test("A grok peer gets the same marker, count and receive path")
    func grokPeer() async throws {
        let (fixture, probe) = try await fixture(peer: "grok")
        let target = fixture.controllers[1].id
        let token = fixture.tokens[1]
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "one"))
        #expect(sent.toolResult?.delivered == true)
        #expect(sent.toolResult?.message?.contains("A Grok Build peer is told") == true)
        #expect(probe.all == ["arm \(token)"])
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 1)
        // The heartbeat never takes a message.
        _ = await fixture.bridge.handle(fixture.request(1, "heartbeat", provider: "grok"))
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 1)
        let received = await fixture.bridge.handle(
            fixture.request(1, "receive", provider: "grok"))
        #expect(received.messages.map(\.text) == ["one"])
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 0)
        #expect(probe.all.last == "clear \(token)")
        #expect(fixture.bridge.status(for: target) == "Grok Build connected")
    }

    @Test("Removing the agy terminal clears its marker")
    func removeClears() async throws {
        let (fixture, probe) = try await fixture()
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        fixture.bridge.remove(fixture.controllers[1])
        #expect(probe.all.last == "clear \(fixture.tokens[1])")
        #expect(fixture.bridge.antigravityWaitingCount(for: fixture.controllers[1].id) == 0)
    }

    @Test("A new writer clears old markers and arms terminals with waiting messages")
    func installArmsWaiting() async throws {
        let (fixture, _) = try await fixture()
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        let second = MessageNoteProbe()
        fixture.bridge.installMessageNotes(second.writer)
        #expect(second.all == ["clearAll", "arm \(fixture.tokens[1])"])
    }
}

/// Records the arm marker writes of the `agy` message waiter, with no file.
private final class WaitNoteProbe: Sendable {
    let calls = Mutex<[String]>([])

    var writer: CanvasMessageNoteWriter {
        CanvasMessageNoteWriter(
            arm: { _ in }, clear: { _ in }, clearAll: {},
            armWait: { token in self.calls.withLock { $0.append("armWait \(token)") } },
            clearWait: { token in self.calls.withLock { $0.append("clearWait \(token)") } })
    }

    var all: [String] { calls.withLock { $0 } }
}

/// The bridge's timers, run by hand: the hold of a waiter request and the
/// freshness after it.
@MainActor
private final class WaitTimers {
    private(set) var items: [(delay: TimeInterval, work: @MainActor () -> Void)] = []

    /// Holds the probe strongly: a test may drop its own reference.
    var schedule: CanvasLiveBridge.Schedule {
        { delay, work in
            self.items.append((delay, work))
            return Task {}
        }
    }

    /// Runs the newest timer of `delay`.
    func run(_ delay: TimeInterval) {
        guard let index = items.lastIndex(where: { abs($0.delay - delay) < 0.001 }) else {
            Issue.record("no timer of \(delay) s")
            return
        }
        items.remove(at: index).work()
    }
}

/// Two Claude Code sessions in one terminal: the user decides which one has
/// the Ensemble link.
@Suite("The question about the Ensemble link")
@MainActor
struct CanvasLinkQuestionTests {
    private typealias Fixture = CanvasLiveBridgeFixture
    private let new = UUID().uuidString

    /// Terminals 0 and 1 are connected and terminal 0 has one waiting message.
    private func fixture(log: CanvasLinkLogProbe? = nil) async throws -> (Fixture, WaitTimers) {
        let timers = WaitTimers()
        let fixture = try Fixture(linkLog: log, schedule: timers.schedule)
        await fixture.registerPair()
        return (fixture, timers)
    }

    private func question(_ fixture: Fixture) -> CanvasAgentRequest? {
        AgentRequestStore.shared.requests(for: fixture.controllers[0].id)
            .first(where: CanvasLinkQuestion.isLinkQuestion)
    }

    private func ask(_ fixture: Fixture, _ client: String? = nil) async -> String? {
        await fixture.bridge.handle(fixture.request(0, "register", client: client ?? new)).error
    }

    private func send(_ fixture: Fixture, _ text: String) async {
        #expect(
            await fixture.bridge.handle(fixture.request(1, "send", destination: 0, text: text))
                .error == nil)
    }

    private func receive(_ fixture: Fixture, _ client: String? = nil) async -> [String] {
        await fixture.bridge.handle(fixture.request(0, "receive", client: client)).messages
            .map(\.text)
    }

    /// The sender of the messages stays connected.
    private func pass(_ fixture: Fixture, _ seconds: TimeInterval) async {
        fixture.clock.date.addTimeInterval(seconds)
        #expect(await fixture.bridge.handle(fixture.request(1, "register")).error == nil)
    }

    private func answer(_ fixture: Fixture, useNew: Bool) throws {
        let request = try #require(question(fixture))
        #expect(
            fixture.bridge.answerLinkQuestion(
                controllerID: fixture.controllers[0].id, key: request.key, useNew: useNew))
        #expect(question(fixture) == nil)
    }

    @Test("It opens one time, and with no answer nothing changes")
    func opensOnce() async throws {
        let log = CanvasLinkLogProbe()
        let (fixture, _) = try await fixture(log: log)
        #expect(question(fixture) == nil)
        #expect(await ask(fixture) == CanvasLinkQuestion.waitingText)
        let first = try #require(question(fixture))
        #expect(await ask(fixture) == CanvasLinkQuestion.waitingText)
        #expect(await ask(fixture, UUID().uuidString) == CanvasLinkQuestion.waitingText)
        let id = fixture.controllers[0].id
        #expect(AgentRequestStore.shared.requests(for: id).map(\.key) == [first.key])
        #expect(log.lines.filter { $0.hasPrefix("link_question") }.count == 1)
        // The first session keeps its place.
        #expect(await ask(fixture, fixture.clients[0]) == nil)
        #expect(await fixture.bridge.handle(fixture.request(0, "list")).error == nil)
        #expect(await fixture.bridge.handle(fixture.request(0, "list", client: new)).error != nil)
        #expect(question(fixture)?.key == first.key)
    }

    @Test("Use New Session: the new one has the place and the messages, the old one stays out")
    func useNew() async throws {
        let (fixture, _) = try await fixture()
        _ = await ask(fixture)
        await send(fixture, "one")
        await send(fixture, "two")
        // The messages wait for the answer.
        #expect(await receive(fixture).isEmpty)
        try answer(fixture, useNew: true)
        // The old session cannot be first, and gets the reason.
        let old = fixture.clients[0]
        #expect(await ask(fixture, old) == CanvasLinkQuestion.displacedText)
        #expect(await ask(fixture) == nil)
        #expect(await receive(fixture, new) == ["one"])
        #expect(await receive(fixture, new) == ["two"])
        // Also not when the new session is quiet, or gone.
        await pass(fixture, 16)
        #expect(await ask(fixture, old) == CanvasLinkQuestion.displacedText)
        #expect(await ask(fixture) == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "unregister", client: new)).error == nil)
        #expect(await ask(fixture, old) == CanvasLinkQuestion.displacedText)
        #expect(question(fixture) == nil)

        // A terminal that starts again forgets it.
        fixture.bridge.install(controller: fixture.controllers[0], token: fixture.tokens[0])
        #expect(await ask(fixture, old) == nil)
    }

    @Test("Keep ends the questions until the terminal starts again")
    func keep() async throws {
        let (fixture, _) = try await fixture()
        _ = await ask(fixture)
        await send(fixture, "one")
        #expect(await receive(fixture).isEmpty)
        try answer(fixture, useNew: false)
        #expect(await receive(fixture) == ["one"])
        #expect(await ask(fixture) == CanvasLinkQuestion.keptText)
        #expect(await ask(fixture, UUID().uuidString) == CanvasLinkQuestion.keptText)
        #expect(question(fixture) == nil)

        fixture.bridge.install(controller: fixture.controllers[0], token: fixture.tokens[0])
        #expect(await ask(fixture, fixture.clients[0]) == nil)
        #expect(await ask(fixture) == CanvasLinkQuestion.waitingText)
        #expect(question(fixture) != nil)
    }

    @Test("After Keep, a free place goes to the other session in the normal way")
    func keepThenFree() async throws {
        let (fixture, _) = try await fixture()
        _ = await ask(fixture)
        try answer(fixture, useNew: false)
        _ = await fixture.bridge.handle(fixture.request(0, "unregister"))
        #expect(await ask(fixture) == nil)
    }

    @Test("Other programs and Codex routes get the old refusal and no question")
    func otherPrograms() async throws {
        let refusal = "Another agent is already connected in this terminal."
        let (fixture, _) = try await fixture()
        for provider in ["codex", "agy", "grok"] {
            let other = fixture.request(
                0, "register", client: UUID().uuidString, provider: provider)
            #expect(await fixture.bridge.handle(other).error == refusal)
        }
        #expect(question(fixture) == nil)

        let codex = try Fixture()
        let route = Fixture.route()
        #expect(await codex.bridge.handle(codex.bind(route: route)).error == nil)
        #expect(
            await codex.bridge.handle(
                codex.codexRegistration(route: route, client: UUID().uuidString)
            ).error == nil)
        #expect(await ask(codex) == refusal)
        #expect(question(codex) == nil)
    }

    @Test("Only the two buttons answer it: not a decision, a tool of an agent or \"Allow\"")
    func onlyTheUser() async throws {
        let (fixture, _) = try await fixture()
        fixture.board.setAgentControlMode(.allow)
        _ = await ask(fixture)
        let id = fixture.controllers[0].id
        let request = try #require(question(fixture))
        #expect(request.terminalOnly)
        for decision in [
            CanvasAgentRequestDecision.accept, .acceptForSession, .decline, .cancel, .answers([:]),
        ] {
            #expect(
                AgentRequestStore.shared.choose(
                    controllerID: id, key: request.key, decision: decision) == .invalid)
        }
        // The operations that a process in the terminal can send.
        for client in [new, fixture.clients[0]] {
            for operation in CanvasAgentRequest.operations {
                for provider in ["claude", "codex"] {
                    var call = fixture.request(0, operation, client: client, provider: provider)
                    call.approvalKey = request.key
                    #expect(await fixture.bridge.handle(call).error != nil)
                }
            }
        }
        #expect(question(fixture) == request)
        // A key of an older question does nothing.
        #expect(!fixture.bridge.answerLinkQuestion(controllerID: id, key: UUID(), useNew: true))
        #expect(question(fixture) == request)
    }

    @Test("When the old session ends, the question closes and the other one gets the place")
    func oldSessionEnds() async throws {
        let (fixture, _) = try await fixture()
        _ = await ask(fixture)
        await send(fixture, "one")
        _ = await fixture.bridge.handle(fixture.request(0, "unregister"))
        #expect(question(fixture) == nil)
        #expect(await ask(fixture) == nil)
        #expect(await receive(fixture, new) == ["one"])
    }

    @Test("When the old session goes silent, the question closes the same way")
    func oldSessionIsSilent() async throws {
        let (fixture, timers) = try await fixture()
        _ = await ask(fixture)
        await send(fixture, "one")
        await pass(fixture, 14)
        _ = await ask(fixture)
        await pass(fixture, 2)
        timers.run(15)
        #expect(question(fixture) == nil)
        #expect(await ask(fixture) == nil)
        #expect(await receive(fixture, new) == ["one"])
        // A session that was silent is not one that the user sent away.
        await pass(fixture, 16)
        #expect(await ask(fixture, fixture.clients[0]) == nil)
    }

    @Test("When the new session goes away, the question closes and the old one gets its messages")
    func newSessionGoesAway() async throws {
        let (fixture, timers) = try await fixture()
        _ = await ask(fixture)
        await send(fixture, "one")
        _ = await fixture.bridge.handle(fixture.request(0, "unregister", client: new))
        #expect(question(fixture) == nil)
        #expect(await receive(fixture) == ["one"])

        // The same with no goodbye.
        _ = await ask(fixture)
        await send(fixture, "two")
        await pass(fixture, 10)
        _ = await ask(fixture, fixture.clients[0])
        timers.run(15)
        #expect(question(fixture) != nil)
        await pass(fixture, 6)
        _ = await ask(fixture, fixture.clients[0])
        timers.run(15)
        #expect(question(fixture) == nil)
        #expect(await receive(fixture) == ["two"])
        // It may ask again later.
        #expect(await ask(fixture) == CanvasLinkQuestion.waitingText)
        #expect(question(fixture) != nil)
    }

    @Test("The card, the notch card and the notice show the question with its buttons")
    func shownPlaces() {
        let request = CanvasLinkQuestion.request()
        #expect(CompanionNoticeActions.handles(request))
        #expect(
            CanvasApprovalStripContent.resolve(
                request: request, decision: nil, asks: false, columns: 60)
                == .review(CanvasApprovalStripContent.linkText))
        #expect(
            ApprovalPeekContent.resolve(request: request, decision: nil, oversize: false)
                == .terminalOnly)
        #expect(request.text == CanvasLinkQuestion.text && !request.textIsCut)
        #expect(
            ApprovalPeekText.announcement(
                for: ApprovalPeekEntry(
                    controllerID: UUID(), title: "t", cli: .claudeCode, request: request))
                == "Claude Code needs you: Ensemble link. Answer on the card.")
    }
}

/// The user opened a conversation with /resume: its helper has a token of an
/// older launch of Rafu and gets the link of the terminal with no question.
/// All ids are made up, and no process is read.
@Suite("The Ensemble link follows the conversation that a terminal shows")
@MainActor
struct CanvasLinkAdoptionTests {
    private typealias Fixture = CanvasLiveBridgeFixture

    /// The terminals, the hooks and the processes of a test.
    @MainActor private final class World {
        var shown: [UUID: String] = [:]
        var hooks: [String: [Int32]] = [:]
        nonisolated let processes = Mutex<[ProcessIdentity: CanvasLinkPeer.Conversation]>([:])
        nonisolated let reads = Mutex(0)

        var parts: CanvasLinkPeerParts {
            CanvasLinkPeerParts(
                shownConversations: { self.shown }, hookProcesses: { self.hooks[$0] },
                conversation: { peer in
                    self.reads.withLock { $0 += 1 }
                    return self.processes.withLock { $0[peer] }
                })
        }
    }

    private static let shown = "a1b2c3d4-2222-4222-8222-222222222222"
    private static let claude = ProcessIdentity(processID: 500, startedAt: 7)
    private static let peer = ProcessIdentity(processID: 501, startedAt: 8)
    private static let oldToken = "a-token-of-an-older-launch"

    private let world = World()
    private let log = CanvasLinkLogProbe()
    private let timers = WaitTimers()
    private let fixture: Fixture
    private let helper = UUID().uuidString

    /// Terminals 0 and 1 are connected and linked. Terminal 0 shows the
    /// conversation of `helper`.
    init() async throws {
        fixture = try Fixture(linkLog: log, schedule: timers.schedule, linkPeers: world.parts)
        await fixture.registerPair()
        world.shown[fixture.controllers[0].id] = Self.shown
        world.processes.withLock {
            $0[Self.peer] = CanvasLinkPeer.Conversation(id: Self.shown, process: Self.claude)
        }
    }

    /// A request of the helper of the shown conversation.
    private func call(
        _ operation: String, token: String = oldToken, client: String? = nil,
        peer: ProcessIdentity? = peer, provider: String = "claude", text: String? = nil
    ) async -> CanvasBridgeResponse {
        var request = fixture.request(
            0, operation, destination: text == nil ? nil : 1, text: text,
            client: client ?? helper, provider: provider)
        request.token = token
        return await fixture.bridge.handle(request, peer: peer)
    }

    /// The session that started in terminal 0.
    private func start(_ operation: String = "register", client: Int = 0) async -> String? {
        await fixture.bridge.handle(
            fixture.request(0, operation, client: fixture.clients[client])
        ).error
    }

    private var question: CanvasAgentRequest? {
        AgentRequestStore.shared.requests(for: fixture.controllers[0].id)
            .first(where: CanvasLinkQuestion.isLinkQuestion)
    }

    private func pass(_ seconds: TimeInterval) async {
        fixture.clock.date.addTimeInterval(seconds)
        _ = await fixture.bridge.handle(fixture.request(1, "register"))
    }

    @Test("The helper of the shown conversation gets the place, the tools and the messages")
    func adopted() async throws {
        #expect(
            await fixture.bridge.handle(
                fixture.request(1, "send", destination: 0, text: "one")
            ).error == nil)
        let response = await call("register")
        #expect(response.error == nil)
        #expect(response.peers.map(\.connected) == [true])
        #expect(question == nil)
        #expect(await call("list").peers.count == 1)
        #expect(await call("receive").messages.map(\.text) == ["one"])
        #expect(await call("send", text: "two").error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive")).messages.map(\.text)
                == ["two"])
        #expect(world.reads.withLock { $0 } == 1)
        #expect(log.lines.filter { $0.hasPrefix("link_adoption") }.count == 1)
        #expect(!log.lines.contains { $0.contains(Self.oldToken) || $0.contains(Self.shown) })

        // The session that started there waits, with no question.
        #expect(await start("list") != nil)
        #expect(await start() == CanvasLinkQuestion.shownText)
        #expect(question == nil)
        #expect(await call("list").error == nil)
    }

    @Test("Each check that fails alone gives the old answer")
    func refusals() async throws {
        func refused(_ peer: ProcessIdentity? = Self.peer, provider: String = "claude") async
            -> Bool
        {
            await pass(3)
            #expect(await start() == nil)
            let error = await call("register", peer: peer, provider: provider).error
            return error?.hasPrefix("This terminal session is no longer available.") == true
        }
        let id = fixture.controllers[0].id
        // No process from the kernel, another process with the same id, or a
        // process that is not a helper of a known conversation.
        #expect(await refused(nil))
        #expect(await refused(ProcessIdentity(processID: 501, startedAt: 9)))
        #expect(await refused(provider: "codex"))
        // The terminal shows another conversation, its own one, or two show it.
        world.shown[id] = "b1b2c3d4-3333-4333-8333-333333333333"
        #expect(await refused())
        world.shown[id] = nil
        #expect(await refused())
        world.shown = [id: Self.shown, fixture.controllers[1].id: Self.shown]
        #expect(await refused())
        // Also when the second terminal is not in an Ensemble.
        world.shown = [id: Self.shown, UUID(): Self.shown]
        #expect(await refused())
        world.shown = [UUID(): Self.shown]
        #expect(await refused())
        // The hooks saw this conversation in another process.
        world.shown = [id: Self.shown]
        world.hooks[Self.shown] = [900, 901]
        #expect(await refused())
        world.hooks[Self.shown] = [900, Self.claude.processID]
        #expect(!(await refused()))
    }

    @Test("Only the process that registered can use the adoption")
    func oneProcess() async throws {
        #expect(await call("register").error == nil)
        let other = ProcessIdentity(processID: 777, startedAt: 1)
        for peer in [nil, other] {
            #expect(await call("list", peer: peer).error != nil)
            #expect(await call("register", peer: peer).error != nil)
        }
        #expect(await call("list", client: UUID().uuidString).error != nil)
        #expect(await call("list", token: "another-old-token").error != nil)
        #expect(await call("list").error == nil)

        // A second helper of the same conversation waits while the first is live.
        world.processes.withLock { $0[other] = $0[Self.peer] }
        let second = UUID().uuidString
        #expect(await call("register", client: second, peer: other).error != nil)
        #expect(await call("list").error == nil)
        await pass(16)
        #expect(await call("register", client: second, peer: other).error == nil)
        #expect(await call("list").error != nil)
    }

    @Test("A helper that has no answer is read again only after 2 seconds")
    func throttle() async throws {
        world.processes.withLock { $0 = [:] }
        for _ in 0..<3 { #expect(await call("register").error != nil) }
        #expect(world.reads.withLock { $0 } == 1)
        await pass(3)
        #expect(await call("register").error != nil)
        #expect(world.reads.withLock { $0 } == 2)
        // With no shown conversation, no process is read.
        await pass(3)
        world.shown = [:]
        #expect(await call("register").error != nil)
        #expect(world.reads.withLock { $0 } == 2)
    }

    @Test("The start session gets the link back, with its messages, when the show ends")
    func ends() async throws {
        #expect(await call("register").error == nil)
        #expect(
            await fixture.bridge.handle(
                fixture.request(1, "send", destination: 0, text: "late")
            ).error == nil)
        #expect(await start() == CanvasLinkQuestion.shownText)
        world.shown = [:]
        #expect(await start() == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(0, "receive")).messages.map(\.text)
                == ["late"])
        for operation in ["list", "register"] { #expect(await call(operation).error != nil) }
        #expect(await start("list") == nil)
        #expect(question == nil)

        // The user opens it again, and then it shows in a second terminal too.
        world.shown[fixture.controllers[0].id] = Self.shown
        #expect(await call("register").error == nil)
        world.shown[fixture.controllers[1].id] = Self.shown
        #expect(await call("list").error != nil)
        #expect(await start() == nil)
        // It is only in the other terminal now: the link goes there.
        world.shown[fixture.controllers[0].id] = nil
        await pass(3)
        #expect(await call("register").error == nil)
        #expect(await start("list") == nil)
        #expect(await fixture.bridge.handle(fixture.request(1, "list")).error != nil)
    }

    @Test("The terminal that closes or starts again ends it")
    func terminalEnds() async throws {
        #expect(await call("register").error == nil)
        fixture.bridge.install(controller: fixture.controllers[0], token: "a-new-token")
        #expect(await call("list").error != nil)
        #expect(await call("register").error == nil)
        fixture.bridge.remove(fixture.controllers[0])
        #expect(await call("list").error != nil)
    }

    @Test("No useless question: an open one closes, and another session gets a fixed answer")
    func question() async throws {
        world.shown = [:]
        #expect(await start(client: 2) == CanvasLinkQuestion.waitingText)
        #expect(question != nil)
        // Rafu sees the record of /resume a moment later.
        world.shown[fixture.controllers[0].id] = Self.shown
        timers.run(15)
        #expect(question == nil)
        #expect(await start(client: 2) == CanvasLinkQuestion.shownText)
        #expect(question == nil)

        // The question is open when the helper comes.
        world.shown = [:]
        #expect(await start(client: 2) == CanvasLinkQuestion.waitingText)
        world.shown[fixture.controllers[0].id] = Self.shown
        #expect(await call("register").error == nil)
        #expect(question == nil)
        #expect(await start(client: 2) == CanvasLinkQuestion.shownText)
        #expect(await call("list").error == nil)
    }

    @Test("A session that the user sent away gets the link when the user opens it again")
    func ownToken() async throws {
        world.shown = [:]
        let token = fixture.tokens[0]
        #expect(await call("register", token: token).error == CanvasLinkQuestion.waitingText)
        let request = try #require(question)
        fixture.bridge.answerLinkQuestion(
            controllerID: fixture.controllers[0].id, key: request.key, useNew: true)
        #expect(await start() == CanvasLinkQuestion.displacedText)
        // The first session is the background conversation that /resume opened.
        world.shown[fixture.controllers[0].id] = Self.shown
        let first = fixture.clients[0]
        #expect(await call("register", token: token, client: first).error == nil)
        #expect(await call("list", token: token, client: first).error == nil)
        #expect(await call("send", token: token, client: first, text: "one").error == nil)
        #expect(await start(client: 2) == CanvasLinkQuestion.shownText)
    }

    @Test("Another program in the terminal keeps its place")
    func otherPrograms() async throws {
        #expect(await start("unregister") == nil)
        for provider in ["agy", "grok"] {
            let client = UUID().uuidString
            let own = fixture.request(0, "register", client: client, provider: provider)
            #expect(await fixture.bridge.handle(own, peer: Self.peer).error == nil)
            await pass(3)
            #expect(await fixture.bridge.handle(own).error == nil)
            #expect(await call("register").error != nil)
            _ = await fixture.bridge.handle(
                fixture.request(0, "unregister", client: client, provider: provider))
        }
        let route = Fixture.route()
        #expect(await fixture.bridge.handle(fixture.bind(route: route)).error == nil)
        await pass(3)
        #expect(await call("register").error != nil)
    }

    @Test("Only a Claude Code session of an unknown terminal is told how to get the link")
    func text() async throws {
        world.shown = [:]
        let claude = await call("register").error
        #expect(claude?.hasSuffix(CanvasLinkQuestion.unknownTerminalText) == true)
        // The helper cuts the reason at 300 characters.
        #expect((claude?.count ?? 0) <= 300)
        #expect(
            await call("register", provider: "agy").error
                == "This terminal session is no longer available.")
    }
}

/// The background pull of `agy` (`rafu-wait-messages`): one waiter for each
/// route, bounded holds, fixed answer words, and the arm marker and code
/// only while no waiter is registered.
@Suite("Antigravity message waiter in the bridge")
@MainActor
struct CanvasAntigravityMessageWaiterTests {
    private let waiterClient = UUID().uuidString

    private func fixture(
        notes: WaitNoteProbe? = nil, linkLog: CanvasLinkLogProbe? = nil, live: Bool = true
    ) async throws -> (CanvasLiveBridgeFixture, WaitTimers) {
        let timers = WaitTimers()
        let fixture = try CanvasLiveBridgeFixture(linkLog: linkLog, schedule: timers.schedule)
        if let notes { fixture.bridge.installMessageNotes(notes.writer) }
        #expect(await fixture.bridge.handle(fixture.request(0, "register")).error == nil)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "register", provider: "agy")).error
                == nil)
        if live { fixture.bridge.enable(fixture.edge, in: fixture.board, cause: .userResume) }
        return (fixture, timers)
    }

    private func wait(
        _ fixture: CanvasLiveBridgeFixture, _ index: Int = 1, client: String? = nil
    ) -> CanvasBridgeRequest {
        CanvasBridgeMessageWait.request(
            token: fixture.tokens[index], clientID: client ?? waiterClient)
    }

    /// Starts a held request and returns when the bridge registered it.
    private func hold(
        _ fixture: CanvasLiveBridgeFixture, client: String? = nil
    ) async -> Task<CanvasBridgeResponse, Never> {
        let request = wait(fixture, client: client)
        let task = Task { await fixture.bridge.handle(request) }
        let target = fixture.controllers[1].id
        #expect(await waitUntil { fixture.bridge.hasMessageWaiter(controllerID: target) })
        return task
    }

    private func heartbeat(_ fixture: CanvasLiveBridgeFixture) async {
        _ = await fixture.bridge.handle(fixture.request(0, "heartbeat"))
        _ = await fixture.bridge.handle(fixture.request(1, "heartbeat", provider: "agy"))
    }

    @Test("A held waiter wakes with messages when a message arrives; no text is logged")
    func wakesOnMessage() async throws {
        let log = CanvasLinkLogProbe()
        let (fixture, _) = try await fixture(linkLog: log)
        let target = fixture.controllers[1].id
        let task = await hold(fixture)
        let sent = await fixture.bridge.handle(
            fixture.request(0, "send", destination: 1, text: "secret work"))
        #expect(sent.toolResult?.delivered == true)
        let answer = await task.value
        #expect(answer.code == "messages")
        #expect(answer.messages.isEmpty && answer.peers.isEmpty && answer.error == nil)
        // The registration ends at once; the nudge holds its line for 10 s.
        #expect(!fixture.bridge.hasMessageWaiter(controllerID: target))
        #expect(fixture.bridge.messageWaiterHolds(controllerID: target, within: 10))
        fixture.clock.date.addTimeInterval(11)
        #expect(!fixture.bridge.messageWaiterHolds(controllerID: target, within: 10))
        // The waiter never takes the message: it waits for receive.
        #expect(fixture.bridge.antigravityWaitingCount(for: target) == 1)
        let waits = log.lines.filter { $0.hasPrefix("message_wait") }
        #expect(waits.contains("message_wait \(target.uuidString) waiter_registered"))
        #expect(waits.contains("message_wait \(target.uuidString) waiter_woke"))
        #expect(
            log.lines.allSatisfy { !$0.contains("secret") && !$0.contains("private-capability") })
    }

    @Test("A message that already waits answers at once")
    func messageAlreadyWaits() async throws {
        let (fixture, timers) = try await fixture()
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        #expect(await fixture.bridge.handle(wait(fixture)).code == "messages")
        #expect(!fixture.bridge.hasMessageWaiter(controllerID: fixture.controllers[1].id))
        #expect(timers.items.isEmpty)
    }

    @Test("The hold ends with none after 12 s; the waiter stays registered and asks again")
    func holdTimesOut() async throws {
        let (fixture, timers) = try await fixture()
        let target = fixture.controllers[1].id
        let task = await hold(fixture)
        #expect(timers.items.map(\.delay) == [CanvasBridgeMessageWait.holdSeconds])
        fixture.clock.date.addTimeInterval(12)
        timers.run(CanvasBridgeMessageWait.holdSeconds)
        #expect(await task.value.code == "none")
        #expect(fixture.bridge.hasMessageWaiter(controllerID: target))
        // The next request holds again, on the same registration.
        let again = await hold(fixture)
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        #expect(await again.value.code == "messages")
    }

    @Test("A waiter that stops asking is lost after 20 s; the nudge guard opens")
    func lostAfterFreshness() async throws {
        let log = CanvasLinkLogProbe()
        let (fixture, timers) = try await fixture(linkLog: log)
        let target = fixture.controllers[1].id
        let task = await hold(fixture)
        fixture.clock.date.addTimeInterval(12)
        timers.run(CanvasBridgeMessageWait.holdSeconds)
        #expect(await task.value.code == "none")
        // Killed: no next request.
        fixture.clock.date.addTimeInterval(8)
        await heartbeat(fixture)
        #expect(fixture.bridge.hasMessageWaiter(controllerID: target))
        timers.run(CanvasBridgeMessageWait.freshSeconds - CanvasBridgeMessageWait.holdSeconds)
        #expect(!fixture.bridge.hasMessageWaiter(controllerID: target))
        #expect(!fixture.bridge.messageWaiterHolds(controllerID: target, within: 10))
        // A leftover OSC working reads by the hook session for 20 s more.
        #expect(fixture.bridge.messageWaiterRecent(controllerID: target))
        fixture.clock.date.addTimeInterval(21)
        #expect(!fixture.bridge.messageWaiterRecent(controllerID: target))
        #expect(log.lines.contains("message_wait \(target.uuidString) waiter_lost"))
    }

    @Test("Two early losses in one hour: no more arm requests for that tool server")
    func twoLossesTypedOnly() async throws {
        let log = CanvasLinkLogProbe()
        let notes = WaitNoteProbe()
        let (fixture, timers) = try await fixture(notes: notes, linkLog: log)
        let target = fixture.controllers[1].id
        for _ in 0..<2 {
            let task = await hold(fixture, client: UUID().uuidString)
            fixture.clock.date.addTimeInterval(12)
            timers.run(CanvasBridgeMessageWait.holdSeconds)
            _ = await task.value
            fixture.clock.date.addTimeInterval(8)
            await heartbeat(fixture)
            timers.run(CanvasBridgeMessageWait.freshSeconds - CanvasBridgeMessageWait.holdSeconds)
        }
        #expect(log.lines.contains("message_wait \(target.uuidString) typed_line_only"))
        let arms = notes.all.filter { $0.hasPrefix("armWait") }.count
        // One hour later the budget would permit, but the route is typed-line only.
        fixture.clock.date.addTimeInterval(3_700)
        await heartbeat(fixture)
        #expect(notes.all.filter { $0.hasPrefix("armWait") }.count == arms)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy")).code == nil)
    }

    @Test("The waiter waits only on a live agy route of its own token")
    func refusals() async throws {
        let (fixture, _) = try await fixture()
        // A Claude route.
        #expect(await fixture.bridge.handle(wait(fixture, 0)).code == "stop_not_agent")
        // A terminal with no message link.
        #expect(
            await fixture.bridge.handle(fixture.request(2, "register", provider: "agy")).error
                == nil)
        #expect(await fixture.bridge.handle(wait(fixture, 2)).code == "stop_no_link")
        // An unknown token.
        let unknown = CanvasBridgeMessageWait.request(token: "other", clientID: waiterClient)
        #expect(await fixture.bridge.handle(unknown).error != nil)
        // A paused link.
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(await fixture.bridge.handle(wait(fixture)).code == "stop_paused")
    }

    @Test("Pausing the link ends a held waiter with stop_paused")
    func pauseEndsTheWait() async throws {
        let (fixture, _) = try await fixture()
        let task = await hold(fixture)
        fixture.bridge.pause(fixture.edge, in: fixture.board, cause: .userPause)
        #expect(await task.value.code == "stop_paused")
        #expect(!fixture.bridge.hasMessageWaiter(controllerID: fixture.controllers[1].id))
    }

    @Test("One waiter for each route: a second one is refused")
    func oneWaiterPerRoute() async throws {
        let (fixture, _) = try await fixture()
        let first = await hold(fixture)
        let second = await fixture.bridge.handle(wait(fixture, client: UUID().uuidString))
        #expect(second.code == "stop_other_waiter")
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        #expect(await first.value.code == "messages")
    }

    @Test("A new tool server ends the waiter of the old one")
    func newToolServerEndsTheWaiter() async throws {
        let (fixture, _) = try await fixture()
        let task = await hold(fixture)
        _ = await fixture.bridge.handle(fixture.request(1, "unregister", provider: "agy"))
        #expect(await task.value.code == "stop_not_agent")
        let newClient = UUID().uuidString
        #expect(
            await fixture.bridge.handle(
                fixture.request(1, "register", client: newClient, provider: "agy")
            ).error == nil)
        // The old waiter's next request starts nothing on the new route by mistake:
        // it is a new registration for the new tool server.
        #expect(fixture.bridge.status(for: fixture.controllers[1].id) == "Antigravity connected")
    }

    @Test("A waiter request never keeps the tool server fresh")
    func waiterDoesNotRefreshTheRoute() async throws {
        let (fixture, timers) = try await fixture()
        let task = await hold(fixture)
        fixture.clock.date.addTimeInterval(12)
        timers.run(CanvasBridgeMessageWait.holdSeconds)
        _ = await task.value
        fixture.clock.date.addTimeInterval(4)
        // 16 s with no tool-server request: the route is not connected.
        #expect(
            fixture.bridge.status(for: fixture.controllers[1].id)
                == "Run claude, codex, agy or grok to connect")
        #expect(await fixture.bridge.handle(wait(fixture)).code == "stop_not_agent")
    }

    @Test("The arm marker is written only while no waiter is registered")
    func armMarkerOnlyWithNoWaiter() async throws {
        let notes = WaitNoteProbe()
        let (fixture, _) = try await fixture(notes: notes)
        let token = fixture.tokens[1]
        #expect(notes.all == ["armWait \(token)"])
        // The heartbeat does not write it again inside the budget.
        await heartbeat(fixture)
        #expect(notes.all == ["armWait \(token)"])
        let task = await hold(fixture)
        #expect(notes.all == ["armWait \(token)", "clearWait \(token)"])
        await heartbeat(fixture)
        #expect(notes.all.count == 2)
        // A Claude route never gets one.
        #expect(notes.all.allSatisfy { !$0.contains(fixture.tokens[0]) })
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        #expect(await task.value.code == "messages")
        // A wake is a normal end: the route is asked again at once.
        #expect(notes.all.last == "armWait \(token)")
    }

    @Test("A paused link writes no arm marker")
    func pausedLinkWritesNoArmMarker() async throws {
        let notes = WaitNoteProbe()
        let (fixture, _) = try await fixture(notes: notes, live: false)
        await heartbeat(fixture)
        #expect(notes.all.isEmpty)
    }

    @Test("The arm code comes only with an empty inbox and no waiter")
    func armCodeOnlyWithNoWaiter() async throws {
        let notes = WaitNoteProbe()
        let (fixture, _) = try await fixture(notes: notes)
        let token = fixture.tokens[1]
        // The written marker moves to the answer: one request, not two.
        let first = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(first.code == CanvasBridgeMessageWait.armCode)
        #expect(notes.all == ["armWait \(token)", "clearWait \(token)"])
        // Inside the budget it is not asked again.
        let second = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(second.code == nil)
        // With a waiter registered: no code.
        fixture.clock.date.addTimeInterval(601)
        await heartbeat(fixture)
        let task = await hold(fixture)
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy")).code == nil)
        // With a message: the message, no code.
        _ = await fixture.bridge.handle(fixture.request(0, "send", destination: 1, text: "x"))
        _ = await task.value
        let message = await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy"))
        #expect(message.messages.count == 1)
        #expect(message.code == nil)
        // A Claude route never gets the code.
        let claude = await fixture.bridge.handle(fixture.request(0, "receive"))
        #expect(claude.code == nil)
    }

    @Test("With no marker writer the bridge never asks for a waiter")
    func noWriterNoArm() async throws {
        let (fixture, _) = try await fixture()
        #expect(
            await fixture.bridge.handle(fixture.request(1, "receive", provider: "agy")).code == nil)
    }
}
