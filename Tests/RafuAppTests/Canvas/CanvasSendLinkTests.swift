import Foundation
import RafuCore
import Testing

@testable import RafuApp

private final class SendLinkFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "rafu-send-link-\(UUID().uuidString)")
    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// An open Ensemble with four terminals and no link. Terminal 0, "Lead", is the
/// agent that sends.
@MainActor
private struct SendLinkFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let cards: [CanvasCard]
    let bridge: CanvasLiveBridge
    private let clients = (0..<4).map { _ in UUID().uuidString }
    private let folder = SendLinkFolder()

    init(titles: [String] = ["Lead", "Docs", "Tests", "Shell"]) async throws {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.send-link-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(
                    directory: folder.url.appending(path: "state"))))
        #expect(await session.canvas.configure(root: folder.url))
        let board = try #require(await session.canvas.create(title: "Send test"))
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        var controllers: [WorkspaceTerminalController] = []
        for title in titles {
            let group = try session.terminal.createLiveGroup(
                instantiation: .ordinaryShell(
                    startingDirectory: "/tmp", shell: shell, profile: profile))
            let id = try #require(group.panes.first?.sessionID)
            controllers.append(try #require(session.terminal.sessions.first { $0.id == id }))
            try board.add(title: title, content: .terminal(groupID: group.id))
        }
        let cards = board.cards
        let routes = Dictionary(uniqueKeysWithValues: zip(controllers.map(\.id), cards.map(\.id)))
        let bridge = CanvasLiveBridge(
            location: { id in
                guard let card = board.cards.first(where: { $0.id == routes[id] }) else {
                    return nil
                }
                return (session, board, card)
            }, expectsAgent: { _ in false }, linkLog: { _ in })
        board.revokeSessionLinks = { [weak bridge, weak board] edges in
            guard let board else { return }
            for edge in edges { bridge?.disable(edge, in: board, cause: .boardEdit) }
        }
        for (index, controller) in controllers.enumerated() {
            bridge.install(controller: controller, token: Self.token(index))
        }
        self.session = session
        self.board = board
        self.cards = cards
        self.bridge = bridge
        // The last terminal has a shell and no agent.
        for index in titles.indices.dropLast() {
            #expect(await bridge.handle(request(index, "register")).error == nil)
        }
    }

    private static func token(_ index: Int) -> String { "send-link-capability-\(index)" }

    func id(_ index: Int) -> String { cards[index].id.rawValue.uuidString }

    func request(
        _ index: Int, _ operation: String, to destination: String? = nil, text: String? = nil
    ) -> CanvasBridgeRequest {
        CanvasBridgeRequest(
            token: Self.token(index), operation: operation, clientID: clients[index],
            provider: "claude", destination: destination, text: text)
    }

    func send(_ destination: String, _ text: String = "hello") async -> CanvasBridgeResponse {
        await bridge.handle(request(0, "send", to: destination, text: text))
    }

    func tool(_ call: CanvasAgentToolCall) async -> CanvasBridgeResponse {
        var request = request(0, "tool")
        request.agentCall = call
        return await bridge.handle(request)
    }

    /// The text of each message that waits for the agent.
    func inbox(_ index: Int) async -> [String] {
        var texts: [String] = []
        while let message = await bridge.handle(request(index, "receive")).messages.first {
            texts.append(message.text)
        }
        return texts
    }

    func isLive(_ edge: CanvasConnection) -> Bool { bridge.isEnabled(edge.id, in: board) }

    var approvals: [CanvasAgentApproval] { CanvasAgentCenter.shared.approvals(for: board.id) }

    /// Runs a call, and answers its one question. On a busy Mac the answer can
    /// come after the wait of the call: then the result is in `action_status`.
    func answer(
        _ choice: CanvasAgentApprovalChoice,
        _ run: @escaping @MainActor () async -> CanvasBridgeResponse
    ) async throws -> (response: CanvasBridgeResponse, question: CanvasAgentApproval) {
        let links = board.connections.count
        let running = Task { await run() }
        try await until("the question") { !approvals.isEmpty }
        let question = try #require(approvals.first)
        #expect(approvals.count == 1)
        #expect(board.connections.count == links)
        CanvasAgentCenter.shared.decide(question.id, choice)
        var response = await running.value
        if let id = response.toolResult?.requestID {
            var status = CanvasAgentToolCall(tool: .actionStatus)
            status.requestID = id
            try await until("the late result") {
                response = await tool(status)
                return response.toolResult?.status != .pendingApproval
                    && response.error != "No action matches that request_id."
            }
        }
        return (response, question)
    }

    func send(
        _ destination: String, _ choice: CanvasAgentApprovalChoice
    ) async throws -> (response: CanvasBridgeResponse, question: CanvasAgentApproval) {
        try await answer(choice) { await send(destination) }
    }
}

@MainActor
@Suite("A message to an agent with no link", .timeLimit(.minutes(5)))
struct CanvasSendLinkTests {
    @Test("Allow: a node ID or a mention makes one live link and sends", arguments: [true, false])
    func allow(byID: Bool) async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        let sent = await fixture.send(byID ? fixture.id(1).lowercased() : "@Docs", "one")
        #expect(sent.error == nil)
        #expect(sent.toolResult?.delivered == true)
        #expect(fixture.board.connections.count == 1)
        let edge = try #require(fixture.board.connections.first)
        #expect(edge.from == fixture.cards[0].id && edge.to == fixture.cards[1].id)
        #expect(edge.isMessageLink && fixture.isLive(edge))
        #expect(sent.toolResult?.edgeID == edge.id.uuidString)
        // The next one uses the same link.
        #expect(await fixture.send("@docs", "two").toolResult?.delivered == true)
        #expect(fixture.board.connections.count == 1)
        #expect(await fixture.inbox(1) == ["one", "two"])
        #expect(await fixture.inbox(2).isEmpty)
        #expect(
            CanvasAgentCenter.shared.log(for: fixture.board.id).map(\.action)
                == ["Link two agents and send a message"])
    }

    @Test("Off refuses, and nothing changes")
    func off() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.off)
        #expect(await fixture.send(fixture.id(1)).error == CanvasAgentPolicy.offMessage)
        #expect(fixture.board.connections.isEmpty)
        #expect(await fixture.inbox(1).isEmpty)
        #expect(await fixture.bridge.handle(fixture.request(0, "list")).peers.isEmpty)
    }

    @Test("Ask: one question names both agents; Allow Once links and sends")
    func askYes() async throws {
        let fixture = try await SendLinkFixture()
        let (sent, question) = try await fixture.send("@docs", .once)
        let lines = question.summary
        #expect(lines.contains { $0.contains("Lead") && $0.contains("Docs") })
        #expect(!lines.contains { $0.contains("hello") || $0.contains(fixture.id(1)) })
        #expect(sent.toolResult?.delivered == true)
        #expect(fixture.board.connections.map { fixture.isLive($0) } == [true])
        #expect(await fixture.inbox(1) == ["hello"])
    }

    @Test("Ask: a no makes no link and sends nothing")
    func askNo() async throws {
        let fixture = try await SendLinkFixture()
        let sent = try await fixture.send(fixture.id(1), .deny).response
        #expect(sent.error == CanvasAgentActions.deniedMessage)
        #expect(fixture.board.connections.isEmpty)
        #expect(await fixture.inbox(1).isEmpty)
    }

    @Test("Always covers the link and its state; for only one of them Rafu still asks")
    func always() async throws {
        let fixture = try await SendLinkFixture()
        #expect(try await fixture.send("@docs", .always).response.error == nil)
        let center = CanvasAgentCenter.shared
        #expect(center.isAlwaysAllowed(.edgeCreate, on: fixture.board.id))
        #expect(center.isAlwaysAllowed(.linkSetState, on: fixture.board.id))
        #expect(await fixture.send("@tests").toolResult?.delivered == true)
        #expect(fixture.board.connections.count == 2)

        let other = try await SendLinkFixture()
        var note = CanvasAgentToolCall(tool: .edgeCreate)
        note.from = other.id(1)
        note.to = other.id(2)
        note.kind = "relationship"
        #expect(try await other.answer(.always) { await other.tool(note) }.response.error == nil)
        let denied = try await other.send("@docs", .deny).response
        #expect(denied.error == CanvasAgentActions.deniedMessage)
    }

    @Test("Two agents with one name: the answer has both IDs, and there is no link")
    func twoMatches() async throws {
        let fixture = try await SendLinkFixture(titles: ["Lead", "Docs", "Docs", "Shell"])
        fixture.board.setAgentControlMode(.allow)
        let error = try #require(await fixture.send("@docs").error)
        #expect(error.contains(fixture.id(1)) && error.contains(fixture.id(2)))
        #expect(fixture.board.connections.isEmpty)
        #expect(await fixture.send(fixture.id(2)).error == nil)
        #expect(await fixture.inbox(2) == ["hello"])
    }

    @Test("A paused link stays paused, and holds the message")
    func pausedLink() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[1].id, behavior: .session)
        for destination in ["@docs", fixture.id(1)] {
            #expect(await fixture.send(destination).toolResult?.delivered == false)
        }
        #expect(fixture.board.connections.map { fixture.isLive($0) } == [false])
        #expect(await fixture.inbox(1).isEmpty)
    }

    @Test("No link to a terminal with no agent, to itself, to another node or another Ensemble")
    func noAgent() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        let other = try await SendLinkFixture()
        try fixture.board.add(title: "Plan", content: .note(snapshot: "x"))
        let note = try #require(fixture.board.cards.last).id.rawValue.uuidString
        for destination in [
            fixture.id(3), "@shell", fixture.id(0), "@lead", note, "@plan", other.id(1),
        ] {
            #expect(await fixture.send(destination).error != nil, "\(destination)")
        }
        #expect(fixture.board.connections.isEmpty && other.board.connections.isEmpty)
        #expect(await other.inbox(1).isEmpty)
    }

    @Test("The agent can undo its link, and can make it again")
    func undoByAgent() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        #expect(await fixture.send("@docs").error == nil)
        var undo = CanvasAgentToolCall(tool: .ensembleEdit)
        undo.action = CanvasAgentEnsembleAction.undo.rawValue
        #expect(await fixture.tool(undo).error == nil)
        #expect(fixture.board.connections.isEmpty)
        #expect(await fixture.send("@docs").error == nil)
        #expect(fixture.board.connections.count == 1)
    }

    @Test("A link that the user removed does not come back by itself", arguments: [true, false])
    func removedByUser(withUndo: Bool) async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        #expect(await fixture.send("@docs").error == nil)
        if withUndo {
            fixture.board.performUndo()
        } else {
            try fixture.board.edit { $0.connections.removeAll() }
        }
        #expect(fixture.board.connections.isEmpty)
        #expect(await fixture.send("@docs").error == CanvasLiveBridge.userRemovedLinkText)
        #expect(await fixture.send(fixture.id(1)).error == CanvasLiveBridge.userRemovedLinkText)
        #expect(fixture.board.connections.isEmpty)
        let peers = await fixture.bridge.handle(fixture.request(0, "list")).peers
        #expect(peers.map(\.id) == [fixture.id(2)])
        // A line that is only visual says nothing about messages.
        try fixture.board.addConnection(
            from: fixture.cards[0].id, to: fixture.cards[2].id, behavior: .related)
        try fixture.board.edit { $0.connections.removeAll() }
        #expect(await fixture.send("@tests").error == nil)
    }

    @Test("list_connections names each running agent with no link, and send_message to it works")
    func listsUnlinked() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        let peers = await fixture.bridge.handle(fixture.request(0, "list")).peers
        #expect(peers.map(\.id) == [fixture.id(1), fixture.id(2)])
        #expect(peers.allSatisfy { !$0.connected && $0.linkState == "not_linked" })
        #expect(peers.allSatisfy { $0.next == CanvasLiveBridge.sendMakesLinkText })
        #expect(await fixture.send(try #require(peers.first?.mention)).error == nil)
        let after = await fixture.bridge.handle(fixture.request(0, "list")).peers
        #expect(after.map(\.linkState) == ["live", "not_linked"])
        #expect(after.map(\.connected) == [true, false])
    }

    @Test("A call that says it links and sends cannot name another sender")
    func forgedSender() async throws {
        let fixture = try await SendLinkFixture()
        fixture.board.setAgentControlMode(.allow)
        var call = CanvasAgentToolCall(tool: .edgeCreate)
        call.from = fixture.id(1)
        call.to = fixture.id(2)
        call.kind = "message"
        call.link = true
        call.text = "hello"
        #expect(await fixture.tool(call).error != nil)
        #expect(fixture.board.connections.isEmpty)
        #expect(throws: CanvasAgentToolError.self) {
            _ = try CanvasAgentToolCall.parse(
                tool: "edge_create",
                arguments: [
                    "from": fixture.id(0), "to": fixture.id(1), "kind": "message", "link": true,
                ])
        }
    }
}
