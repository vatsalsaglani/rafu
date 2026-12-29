import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Removes the fixture's temporary workspace when the fixture goes away.
private final class CanvasAgentScratchFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "rafu-agent-actions-\(UUID().uuidString)")
    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

@MainActor
struct CanvasAgentFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let cards: [CanvasCard]
    let bridge: CanvasLiveBridge
    let token = "agent-tools-private-capability"
    let client = UUID().uuidString
    private let scratch = CanvasAgentScratchFolder()

    /// The board is open in the session's store, as in the app. `presented`
    /// also gives it a visible owner, like a selected Ensemble tab.
    init(presented: Bool = true) async throws {
        let scratch = scratch
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.canvas-agent-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: scratch.url.appending(path: "state"))
            ))
        #expect(await session.canvas.configure(root: scratch.url))
        // A started node needs a workspace folder, and no test may spawn a shell.
        session.descriptor = WorkspaceDescriptor(
            displayName: "Agent test",
            location: .local(LocalWorkspaceReference(path: scratch.url.path)))
        session.spawnsHeadlessCanvasTerminals = false
        let board = try #require(await session.canvas.create(title: "Agent test"))
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        let group = try session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(startingDirectory: "/tmp", shell: shell, profile: profile)
        )
        let id = try #require(group.panes.first?.sessionID)
        let controller = try #require(session.terminal.sessions.first { $0.id == id })
        try board.add(title: "Lead", content: .terminal(groupID: group.id))
        try board.add(title: "Plan", content: .note(snapshot: "# Plan\n## Tasks\n"))
        let cards = board.cards
        let bridge = CanvasLiveBridge(location: { controllerID in
            guard controllerID == id, let card = board.cards.first else { return nil }
            return (session, board, card)
        })
        bridge.install(controller: controller, token: token)
        if presented {
            session.installCanvasResources(for: board)
            session.canvasResources[board.id]?.present(owner: UUID())
        }
        self.session = session
        self.board = board
        self.cards = cards
        self.bridge = bridge
        #expect(
            await bridge.handle(
                CanvasBridgeRequest(
                    token: token, operation: "register", clientID: client, provider: "claude")
            ).error == nil)
    }

    func call(_ tool: String, _ arguments: [String: Any] = [:]) async throws
        -> CanvasBridgeResponse
    {
        let call = try CanvasAgentToolCall.parse(tool: tool, arguments: arguments)
        return await bridge.handle(
            CanvasBridgeRequest(
                token: token, operation: "tool", clientID: client, provider: "claude",
                agentCall: call))
    }

    /// Bounded by a wall-clock deadline: waits until an approval for this
    /// board appears.
    func pendingApproval() async -> CanvasAgentApproval? {
        let boardID = board.id
        _ = await waitUntil { !CanvasAgentCenter.shared.approvals(for: boardID).isEmpty }
        return CanvasAgentCenter.shared.approvals(for: boardID).first
    }
}

@Suite("Ensemble agent actions")
@MainActor
struct CanvasAgentActionsTests {
    @Test("A board without Agent control decodes as Ask and round-trips a saved choice")
    func agentControlIsBackwardCompatible() throws {
        let legacy = try JSONEncoder().encode(CanvasDocument(title: "Old"))
        #expect(!String(decoding: legacy, as: UTF8.self).contains("agentControl"))
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: legacy)
        #expect(decoded.agentControl == nil)
        #expect(CanvasBoardState(document: decoded).agentControlMode == .ask)
        var document = CanvasDocument(title: "New")
        document.agentControl = CanvasAgentControl(mode: .off)
        let reloaded = try JSONDecoder().decode(
            CanvasDocument.self, from: JSONEncoder().encode(document))
        #expect(reloaded.agentControl?.mode == .off)
    }

    @Test("A web card for this Mac needs no question, and an agent never sees a typed address")
    func webCardsStayLocalForAgents() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let made = try await fixture.call(
            "node_create", ["kind": "web", "url": "http://localhost:3000/app?token=x"])
        #expect(made.error == nil)
        let local = try #require(fixture.board.cards.last)
        #expect(
            local.content
                == .web(destination: try CanvasWebDestination("http://localhost:3000/app")))

        let typed = try CanvasWebDestination(typed: "https://example.com/private?key=secret")
        try fixture.board.add(title: typed.siteLabel, content: .web(destination: typed))
        let described = try await fixture.call("ensemble_describe")
        let paths = described.toolResult?.nodes?.compactMap(\.path) ?? []
        #expect(paths.contains("https://example.com"))
        #expect(paths.contains("http://localhost:3000/app"))
        let text = String(decoding: try JSONEncoder().encode(described), as: UTF8.self)
        #expect(!text.contains("secret"))
        #expect(!text.contains("private?"))
    }

    @Test("link_set_state live names the real reason when the link does not turn Live")
    func linkSetStateNamesTheRealReason() {
        let changed = CanvasAgentActions.linkStateMessage(
            requested: "live", state: .disconnected(.conversationChanged))
        #expect(
            changed
                == "The link is disconnected. "
                + CanvasLinkDisconnectReason.conversationChanged.message
                + " Reason: conversation_changed.")
        #expect(!changed.contains("It turns Live when"))
        let lost = CanvasAgentActions.linkStateMessage(
            requested: "live", state: .disconnected(.connectionLost))
        #expect(lost.hasSuffix("Reason: connection_lost."))
        #expect(
            CanvasAgentActions.linkStateMessage(
                requested: "live", state: .failed("The destination inbox is full."))
                == "The link is failed. The destination inbox is full.")
        // Only an agent that does not run gets the general advice.
        #expect(
            CanvasAgentActions.linkStateMessage(
                requested: "live", state: .disconnected(.agentNotRunning))
                == "The link is disconnected. It turns Live when both terminals run claude, codex, agy or grok."
        )
        #expect(
            CanvasAgentActions.linkStateMessage(requested: "live", state: .live)
                == "The link is live.")
        // A requested pause states the pause only.
        #expect(
            CanvasAgentActions.linkStateMessage(requested: "paused", state: .paused)
                == "The link is paused.")
    }

    @Test("Undo never changes Agent control")
    func undoKeepsAgentControl() throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Undo"))
        try board.add(title: "Note", content: .note(snapshot: ""))
        board.setAgentControlMode(.allow)
        board.performUndo()
        #expect(board.cards.isEmpty)
        #expect(board.agentControlMode == .allow)
        board.performRedo()
        #expect(board.agentControlMode == .allow)
    }

    @Test("ensemble_describe reads without asking and names the caller")
    func describe() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        fixture.board.setAgentControlMode(.off)
        let response = try await fixture.call("ensemble_describe")
        let result = try #require(response.toolResult)
        #expect(response.error == nil)
        #expect(result.callerNodeID == fixture.cards[0].id.rawValue.uuidString)
        #expect(result.agentControl == "off")
        #expect(result.nodes?.map(\.kind) == ["terminal", "note"])
        let note = try await fixture.call(
            "note_read", ["node_id": fixture.cards[1].id.rawValue.uuidString])
        #expect(note.toolResult?.text == "# Plan\n## Tasks\n")
    }

    @Test("Off blocks every change")
    func offBlocksChanges() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.off)
        let response = try await fixture.call("note_create", ["title": "Blocked"])
        #expect(response.error == CanvasAgentPolicy.offMessage)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("An open Ensemble accepts changes while its tab is not on screen")
    func mutationWorksWhenBoardIsOpenButNotPresented() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        #expect(fixture.session.canvasResources[fixture.board.id]?.isPresented != true)
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("note_create", ["title": "Background"])
        #expect(created.error == nil)
        #expect(fixture.board.cards.count == 3)
        let noteID = fixture.cards[1].id.rawValue.uuidString
        let written = try await fixture.call(
            "note_write", ["node_id": noteID, "mode": "append", "text": "- from the background"])
        #expect(written.error == nil)
        let edge = try await fixture.call(
            "edge_create",
            [
                "from": noteID, "to": try #require(created.toolResult?.nodeID),
                "kind": "relationship",
            ])
        #expect(edge.error == nil)
        let stopped = try await fixture.call("terminal_create", ["title": "Parked shell"])
        #expect(stopped.error == nil)
        #expect(fixture.board.cards.count == 4)
    }

    @Test("Ask still gates a background change and pends without a visible Ensemble")
    func askPendsWhileBoardIsNotPresented() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        let task = Task { try await fixture.call("note_create", ["title": "Asked"]) }
        let approval = try #require(await fixture.pendingApproval())
        CanvasAgentCenter.shared.decide(approval.id, .once)
        let response = try await task.value
        #expect(response.error == nil)
        #expect(fixture.board.cards.count == 3)
    }

    @Test("A closed Ensemble refuses changes even in Allow")
    func mutationRefusedWhenBoardIsClosed() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.session.canvas.forgetClosed(fixture.board.id)
        let response = try await fixture.call("note_create", ["title": "Closed"])
        #expect(response.error == CanvasAgentActions.hiddenMessage)
        #expect(response.error?.contains("closed") == true)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("Starting a terminal works while the Ensemble is in the background")
    func processToolsStartWithoutTheBoardShown() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        fixture.board.setAgentControlMode(.allow)
        let viewBefore = fixture.board.viewport
        let started = try await fixture.call(
            "terminal_create", ["title": "Agent", "agent": "claude"])
        #expect(started.error == nil)
        #expect(started.toolResult?.state == "running")
        #expect(fixture.board.cards.count == 3)
        let card = try #require(fixture.board.cards.last)
        guard case .terminal(let groupID) = card.content else {
            Issue.record("not a terminal card")
            return
        }
        let pane = try #require(fixture.session.terminal.terminalGroup(groupID)?.panes.first)
        #expect(pane.status == .live)
        #expect(pane.sessionID != nil)
        // No card consumed anything, and the user's view and focus stay put.
        #expect(fixture.board.terminalStartRequest == nil)
        #expect(fixture.board.viewport == viewBefore)
        #expect(fixture.session.canvasTerminalOwners[groupID] == nil)
        #expect(fixture.session.editorLayout.tab(matching: .terminalGroup(groupID: groupID)) == nil)
    }

    @Test("Allow runs changes at once; each is undoable and logged")
    func allowRunsUndoableChanges() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call(
            "note_create",
            [
                "title": "Findings", "markdown": "- one",
                "near": fixture.cards[1].id.rawValue.uuidString,
            ])
        let id = try #require(created.toolResult?.nodeID)
        #expect(fixture.board.cards.count == 3)
        let card = try #require(fixture.board.cards.last)
        #expect(card.id.rawValue.uuidString == id)
        #expect(card.rect.x > fixture.cards[1].rect.x)
        let link = try await fixture.call(
            "edge_create",
            ["from": fixture.cards[1].id.rawValue.uuidString, "to": id, "kind": "relationship"])
        #expect(link.error == nil)
        #expect(fixture.board.connections.count == 1)
        fixture.board.performUndo()
        #expect(fixture.board.connections.isEmpty)
        fixture.board.performUndo()
        #expect(fixture.board.cards.count == 2)
        #expect(
            CanvasAgentCenter.shared.log(for: fixture.board.id).contains {
                $0.action == CanvasAgentTool.noteCreate.actionTitle
            })
    }

    @Test("An agent edit marks the card and posts a notice whose Undo is gated")
    func agentEditProvenanceAndUndo() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("note_create", ["title": "Findings"])
        let id = try #require(created.toolResult?.nodeID)
        let card = try #require(fixture.board.cards.first { $0.id.rawValue.uuidString == id })
        let store = CanvasAgentProvenanceStore.shared
        let mark = try #require(store.record(for: card.id, now: Date()))
        #expect(mark.agentName == "Claude")
        #expect(mark.verb == "added")
        #expect(mark.boardID == fixture.board.id)
        #expect(mark.changeStamp == fixture.board.changeStamp)

        let notice = try #require(fixture.board.notice)
        #expect(notice.tone == .info)
        #expect(notice.message == "Claude added Findings")
        let undo = try #require(notice.action)
        #expect(undo.title == "Undo")
        #expect(store.allowsAction(noticeID: notice.id, board: fixture.board))
        undo.perform()
        #expect(fixture.board.cards.count == 2)

        // Again; then a later edit makes the notice's Undo a no-op.
        _ = try await fixture.call("note_create", ["title": "Second"])
        let second = try #require(fixture.board.notice)
        let secondUndo = try #require(second.action)
        try fixture.board.edit { $0.cards[0].rect.x += 40 }
        #expect(!store.allowsAction(noticeID: second.id, board: fixture.board))
        secondUndo.perform()
        #expect(fixture.board.cards.count == 3)
        #expect(fixture.board.cards[0].rect.x == fixture.cards[0].rect.x + 40)
    }

    @Test("A read leaves no mark and no notice")
    func readLeavesNoMark() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        _ = try await fixture.call("ensemble_describe")
        #expect(fixture.board.notice == nil)
        #expect(
            CanvasAgentProvenanceStore.shared.record(for: fixture.cards[1].id, now: Date()) == nil)
    }

    @Test("Ask waits for the user; Allow Once runs the action")
    func askThenAllowOnce() async throws {
        let fixture = try await CanvasAgentFixture()
        let task = Task { try await fixture.call("note_create", ["title": "Asked"]) }
        let approval = try #require(await fixture.pendingApproval())
        #expect(approval.call.tool == .noteCreate)
        #expect(approval.allowsAlways)
        #expect(fixture.board.cards.count == 2)
        CanvasAgentCenter.shared.decide(approval.id, .once)
        let response = try await task.value
        #expect(response.error == nil)
        #expect(fixture.board.cards.count == 3)
    }

    @Test("Ask then Deny changes nothing")
    func askThenDeny() async throws {
        let fixture = try await CanvasAgentFixture()
        let task = Task { try await fixture.call("note_create", ["title": "Denied"]) }
        let approval = try #require(await fixture.pendingApproval())
        CanvasAgentCenter.shared.decide(approval.id, .deny)
        let response = try await task.value
        #expect(response.error == CanvasAgentActions.deniedMessage)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("Always covers later edits on this Ensemble but never a removal")
    func alwaysCoversEditsOnly() async throws {
        let fixture = try await CanvasAgentFixture()
        let first = Task { try await fixture.call("note_create", ["title": "One"]) }
        let approval = try #require(await fixture.pendingApproval())
        CanvasAgentCenter.shared.decide(approval.id, .always)
        _ = try await first.value
        let second = try await fixture.call("note_create", ["title": "Two"])
        #expect(second.error == nil)
        #expect(fixture.board.cards.count == 4)
        let removal = Task {
            try await fixture.call(
                "node_remove", ["node_id": fixture.cards[1].id.rawValue.uuidString])
        }
        let question = try #require(await fixture.pendingApproval())
        #expect(question.call.tool == .nodeRemove)
        #expect(!question.allowsAlways)
        CanvasAgentCenter.shared.decide(question.id, .deny)
        _ = try await removal.value
        #expect(fixture.board.cards.count == 4)
        CanvasAgentCenter.shared.forgetGrants(on: fixture.board.id)
    }

    @Test("An agent cannot remove its own node or type into a terminal it did not create")
    func confinement() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let own = try await fixture.call(
            "node_remove", ["node_id": fixture.cards[0].id.rawValue.uuidString])
        #expect(own.error != nil)
        #expect(fixture.board.cards.count == 2)
        let typed = try await fixture.call(
            "terminal_send",
            ["node_id": fixture.cards[0].id.rawValue.uuidString, "command": ["ls"]])
        #expect(typed.error != nil)
    }

    @Test("An agent's removal of a running terminal stops it and removes node and links silently")
    func agentRemovalOfRunningTerminalIsSilent() async throws {
        let fixture = try await CanvasAgentFixture()
        let session = fixture.session
        let board = fixture.board
        board.setAgentControlMode(.allow)
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        let group = try session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(startingDirectory: "/tmp", shell: shell, profile: profile)
        )
        let sessionID = try #require(group.panes.first?.sessionID)
        let controller = try #require(session.terminal.sessions.first { $0.id == sessionID })
        controller.markRunningForTesting()
        #expect(controller.hasLiveProcess)
        try board.add(title: "Worker", content: .terminal(groupID: group.id))
        let worker = try #require(board.cards.last)
        try board.addConnection(
            from: fixture.cards[0].id, to: worker.id, label: "Message", behavior: .session)
        session.canvasTerminalOwners[group.id] = board.id
        #expect(board.connections.count == 1)
        #expect(board.notice == nil)

        let response = try await fixture.call(
            "node_remove", ["node_id": worker.id.rawValue.uuidString])

        #expect(response.error == nil)
        // The process stopped, the group closed, the node and its edge are gone.
        #expect(session.terminal.terminalGroup(group.id) == nil)
        #expect(!session.terminal.sessions.contains { $0.id == sessionID })
        #expect(!board.cards.contains { $0.id == worker.id })
        #expect(board.connections.isEmpty)
        #expect(session.canvasTerminalOwners[group.id] == nil)
        // Nothing asks or announces: no confirmation, alert, dialog, notice or approval.
        #expect(session.pendingTerminalGroupClose == nil)
        #expect(session.pendingCanvasRemoval == nil)
        #expect(session.canvasDialog == nil)
        #expect(!session.isTerminalGroupErrorPresented)
        #expect(!session.isOpenFolderErrorPresented)
        #expect(board.notice == nil)
        #expect(CanvasAgentCenter.shared.approvals(for: board.id).isEmpty)
        // Removal stays one undo step.
        board.performUndo()
        #expect(board.cards.contains { $0.id == worker.id })
        #expect(board.connections.count == 1)
    }

    @Test("In Ask, the approval is the only prompt for an agent's terminal removal")
    func agentRemovalOfTerminalAsksOnceThenStaysSilent() async throws {
        let fixture = try await CanvasAgentFixture()
        let session = fixture.session
        let board = fixture.board
        session.addCanvasStoppedTerminal(board.id)
        let worker = try #require(board.cards.last)
        guard case .terminal(let groupID) = worker.content else {
            Issue.record("not a terminal card")
            return
        }
        let removal = Task {
            try await fixture.call("node_remove", ["node_id": worker.id.rawValue.uuidString])
        }
        let approval = try #require(await fixture.pendingApproval())
        #expect(approval.call.tool == .nodeRemove)
        CanvasAgentCenter.shared.decide(approval.id, .once)
        let response = try await removal.value
        #expect(response.error == nil)
        #expect(!board.cards.contains { $0.id == worker.id })
        #expect(session.terminal.terminalGroup(groupID) == nil)
        #expect(session.pendingTerminalGroupClose == nil)
        #expect(!session.isTerminalGroupErrorPresented)
        #expect(board.notice == nil)
        #expect(CanvasAgentCenter.shared.approvals(for: board.id).isEmpty)
    }

    @Test("An agent can create more terminals than the old window bounds allowed")
    func agentCreatesTerminalsPastTheOldBounds() async throws {
        let fixture = try await CanvasAgentFixture()
        let session = fixture.session
        let board = fixture.board
        board.setAgentControlMode(.allow)
        let count = TerminalGroupLimits.maximumGroupsPerWindow + 5
        for index in 0..<count {
            let response = try await fixture.call("terminal_create", ["title": "Worker \(index)"])
            #expect(response.error == nil)
        }
        let terminals = board.cards.filter {
            if case .terminal = $0.content { return true }
            return false
        }
        #expect(terminals.count == count + 1)
        #expect(session.terminal.terminalGroups.count == count + 1)
        // Only the editor-tab group the fixture made counts toward the window bound.
        #expect(
            session.terminal.terminalGroups.filter {
                !session.terminal.isEnsembleTerminalGroup($0.id)
            }.count == 1)
    }

    @Test("note_write appends through the note and respects the note limit")
    func noteWrite() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let id = fixture.cards[1].id.rawValue.uuidString
        let response = try await fixture.call(
            "note_write",
            ["node_id": id, "mode": "insert_after_heading", "heading": "Tasks", "text": "- [ ] a"])
        #expect(response.error == nil)
        let read = try await fixture.call("note_read", ["node_id": id])
        #expect(read.toolResult?.text == "# Plan\n## Tasks\n- [ ] a\n")
        let big = String(repeating: "x", count: 16 * 1_024)
        var last = CanvasBridgeResponse()
        for _ in 0..<5 {
            last = try await fixture.call(
                "note_write", ["node_id": id, "mode": "append", "text": big])
        }
        #expect(last.error != nil)
    }

    /// Regression: the app used to create the node first and then fail the long
    /// prompt as a bare `Invalid value for "command"`.
    @Test("A long prompt is refused by name and leaves no node behind")
    func longPromptIsAtomic() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let groupsBefore = fixture.session.terminal.terminalGroups.count
        var call = CanvasAgentToolCall(tool: .terminalCreate)
        call.agent = "claude"
        call.prompt = String(repeating: "word ", count: 500)
        let response = await fixture.bridge.handle(
            CanvasBridgeRequest(
                token: fixture.token, operation: "tool", clientID: fixture.client,
                provider: "claude", agentCall: call))
        let error = try #require(response.error)
        #expect(error.contains("\"prompt\""))
        #expect(error.contains("1,024"))
        #expect(!error.contains("word word"))
        #expect(fixture.board.cards.count == 2)
        #expect(fixture.session.terminal.terminalGroups.count == groupsBefore)
        #expect(
            !CanvasAgentCenter.shared.log(for: fixture.board.id).contains {
                $0.outcome.contains("word word")
            })
    }

    @Test("An over-long terminal_send argument is refused with the limit")
    func longSendArgumentNamesTheLimit() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        var call = CanvasAgentToolCall(tool: .terminalSend)
        call.nodeID = fixture.cards[0].id.rawValue.uuidString
        call.command = ["echo", String(repeating: "x", count: 1_500)]
        let response = await fixture.bridge.handle(
            CanvasBridgeRequest(
                token: fixture.token, operation: "tool", clientID: fixture.client,
                provider: "claude", agentCall: call))
        let error = try #require(response.error)
        #expect(error.contains("argument 2"))
        #expect(error.contains("1,500 bytes"))
        #expect(error.contains("1,024"))
    }

    @Test("terminal_create link adds one message link from the caller to the new node")
    func createLinksThePeer() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await fixture.call(
            "terminal_create", ["title": "Helper Agent", "link": true])
        #expect(response.error == nil)
        let result = try #require(response.toolResult)
        #expect(fixture.board.cards.count == 3)
        let created = try #require(fixture.board.cards.last)
        #expect(result.nodeID == created.id.rawValue.uuidString)
        #expect(fixture.board.connections.count == 1)
        let edge = try #require(fixture.board.connections.first)
        #expect(edge.isMessageLink)
        #expect(edge.from == fixture.cards[0].id)
        #expect(edge.to == created.id)
        #expect(result.edgeID == edge.id.uuidString)
        #expect(result.mention == "@helper-agent")
        // Without `link` there is no edge and no mention.
        let plain = try await fixture.call("terminal_create", ["title": "Solo"])
        #expect(plain.toolResult?.edgeID == nil)
        #expect(plain.toolResult?.mention == nil)
        #expect(fixture.board.connections.count == 1)
    }

    @Test("A linked terminal_create under Ask pends, then returns the link")
    func createLinkUnderAsk() async throws {
        let fixture = try await CanvasAgentFixture()
        let task = Task { try await fixture.call("terminal_create", ["link": true]) }
        let approval = try #require(await fixture.pendingApproval())
        #expect(approval.summary.contains { $0.hasPrefix("Link:") })
        CanvasAgentCenter.shared.decide(approval.id, .once)
        let response = try await task.value
        #expect(response.error == nil)
        #expect(response.toolResult?.edgeID != nil)
        #expect(fixture.board.connections.count == 1)
        CanvasAgentCenter.shared.forgetGrants(on: fixture.board.id)
    }

    @Test("Text into a shell node without a connected agent points to the message link")
    func textIntoShellPointsToTheFix() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        let nodeID = try #require(created.toolResult?.nodeID)
        let refused = try await fixture.call("terminal_send", ["node_id": nodeID, "text": "hello"])
        #expect(refused.error == CanvasAgentActions.noAgentTextMessage)
        #expect(refused.error?.contains("edge_create") == true)
        #expect(refused.error?.contains("link_set_state") == true)
        // A launched-agent hint labels the node in ensemble_describe but never
        // opens the text path: only a connected agent does.
        let card = try #require(fixture.board.cards.last)
        CanvasAgentCenter.shared.noteLaunchedAgent(card.id, agent: "claude")
        let described = try await fixture.call("ensemble_describe")
        #expect(described.toolResult?.nodes?.last?.agent == "claude")
        let again = try await fixture.call("terminal_send", ["node_id": nodeID, "text": "hello"])
        #expect(again.error == CanvasAgentActions.noAgentTextMessage)
    }
}

/// A text the tests plant in prompts and commands, to prove it never comes back
/// in a result or the activity log.
private let secretLine = "ZEBRA-SECRET-PROMPT"

/// Runs a body with the start wait cut to a few steps: no card view exists in
/// these tests, so a start is never confirmed and the full wait would only slow
/// them. The value is task-local, so parallel tests never see it.
@MainActor
private func withShortStartWait<T>(steps: Int = 1, _ body: () async throws -> T) async rethrows
    -> T
{
    try await CanvasTerminalStarter.$confirmSteps.withValue(steps) { try await body() }
}

@MainActor
private final class TypedLines {
    var lines: [String] = []
}

@Suite("Ensemble terminal start and queued lines")
@MainActor
struct CanvasTerminalStartTests {
    @Test("terminal_create that cannot start says stopped and queued, and never repeats the prompt")
    func createReportsStoppedAndQueued() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await withShortStartWait {
            try await fixture.call(
                "terminal_create", ["agent": "claude", "prompt": "fix \(secretLine) now"])
        }
        #expect(response.error == nil)
        let result = try #require(response.toolResult)
        #expect(result.state == "stopped")
        let message = try #require(result.message)
        #expect(message.contains("stopped"))
        #expect(message.contains("queued, not typed"))
        #expect(message.contains("terminal_start"))
        #expect(!message.contains(secretLine))
        let card = try #require(fixture.board.cards.last)
        #expect(fixture.board.pendingTerminalLineCount(for: card.id) == 1)
        #expect(
            !CanvasAgentCenter.shared.log(for: fixture.board.id).contains {
                $0.outcome.contains(secretLine) || $0.outcome.contains("Done")
            })
    }

    @Test("terminal_send into a stopped node says queued, not typing, and keeps the line")
    func sendIntoStoppedNodeIsQueued() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        #expect(created.toolResult?.state == "stopped")
        let nodeID = try #require(created.toolResult?.nodeID)
        let response = try await withShortStartWait {
            try await fixture.call(
                "terminal_send", ["node_id": nodeID, "command": ["echo", secretLine]])
        }
        #expect(response.error == nil)
        let result = try #require(response.toolResult)
        #expect(result.state == "stopped")
        let message = try #require(result.message)
        #expect(message.contains("queued, not typed"))
        #expect(!message.contains("Typing"))
        #expect(!message.contains(secretLine))
        let card = try #require(fixture.board.cards.last)
        #expect(fixture.board.pendingTerminalLineCount(for: card.id) == 1)
        #expect(
            !CanvasAgentCenter.shared.log(for: fixture.board.id).contains {
                $0.outcome.contains(secretLine)
            })
    }

    @Test("terminal_start on a stopped node with queued lines says they stay queued")
    func startKeepsQueuedLines() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await withShortStartWait {
            try await fixture.call("terminal_create", ["agent": "codex", "prompt": "hello"])
        }
        let nodeID = try #require(created.toolResult?.nodeID)
        let started = try await withShortStartWait {
            try await fixture.call("terminal_start", ["node_id": nodeID])
        }
        let result = try #require(started.toolResult)
        #expect(result.state == "stopped")
        #expect(result.message?.contains("still stopped") == true)
        #expect(result.message?.contains("1 line stays queued") == true)
        // The same start request is not set twice, and the line is not doubled.
        let card = try #require(fixture.board.cards.last)
        #expect(fixture.board.pendingTerminalLineCount(for: card.id) == 1)
        #expect(fixture.board.terminalStartRequest == card.id)
    }

    @Test("A start request for another card is not overwritten")
    func startRequestIsNotOverwritten() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let other = fixture.cards[1].id
        fixture.board.terminalStartRequest = other
        let created = try await withShortStartWait {
            try await fixture.call("terminal_create", ["agent": "claude"])
        }
        #expect(created.error == nil)
        #expect(fixture.board.terminalStartRequest == other)
    }

    @Test("Starting a node far from the view pans it into view and says so")
    func startRevealsTheNode() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.board.visibleSize = CGSize(width: 1_000, height: 700)
        fixture.board.setViewport(CanvasViewport(scale: 1, x: -20_000, y: 0))
        let before = fixture.board.viewport
        let response = try await withShortStartWait {
            try await fixture.call("terminal_create", ["agent": "claude"])
        }
        let card = try #require(fixture.board.cards.last)
        #expect(fixture.board.viewport != before)
        #expect(fixture.board.viewport.scale == before.scale)
        let right = (card.rect.x + card.rect.width) * 1 + fixture.board.viewport.x
        #expect(right <= 1_000)
        #expect(response.toolResult?.message?.contains("moved your view") == true)
    }

    @Test("Starting a node while zoomed out zooms in to live content")
    func startZoomsInFromTheSummaryFace() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.board.visibleSize = CGSize(width: 1_000, height: 700)
        fixture.board.setViewport(CanvasViewport(scale: 0.3, x: 0, y: 0))
        _ = try await withShortStartWait {
            try await fixture.call("terminal_create", ["agent": "claude"])
        }
        #expect(CanvasZoomFace(scale: fixture.board.viewport.scale).showsLiveContent)
    }

    @Test("A node that is already running is not revealed or moved by a plain send")
    func sendToRunningNodeLeavesTheView() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.board.visibleSize = CGSize(width: 1_000, height: 700)
        fixture.board.setViewport(CanvasViewport(scale: 1, x: -20_000, y: 0))
        let before = fixture.board.viewport
        let report = try await CanvasTerminalStarter.start(
            card: fixture.cards[0],
            groupID: terminalGroupID(of: fixture.cards[0]), line: nil, board: fixture.board,
            session: fixture.session, onGiveUp: {})
        #expect(report.running)
        #expect(!report.viewMoved)
        #expect(fixture.board.viewport == before)
    }

    @Test("Ask mode returns the same truthful state once approved")
    func askModeReturnsTheState() async throws {
        let fixture = try await CanvasAgentFixture()
        let task = Task {
            try await withShortStartWait {
                try await fixture.call(
                    "terminal_create", ["agent": "claude", "prompt": secretLine])
            }
        }
        let approval = try #require(await fixture.pendingApproval())
        #expect(!approval.summary.joined().contains("types"))
        CanvasAgentCenter.shared.decide(approval.id, .once)
        let response = try await task.value
        #expect(response.toolResult?.state == "stopped")
        #expect(response.toolResult?.message?.contains(secretLine) == false)
        CanvasAgentCenter.shared.forgetGrants(on: fixture.board.id)
    }

    @Test("An unrelated alert during the start wait is not reported as a terminal manager refusal")
    func unrelatedAlertIsNotARefusal() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        #expect(created.toolResult?.state == "stopped")
        let card = try #require(fixture.board.cards.last)
        let session = fixture.session
        // Runs when the start wait first suspends, after it noted the alerts.
        let raised = Task { @MainActor in
            session.openFolderErrorTitle = "Git Error"
            session.openFolderErrorMessage = "A Git command failed."
            session.isOpenFolderErrorPresented = true
        }
        let report = try await withShortStartWait(steps: 3) {
            try await CanvasTerminalStarter.start(
                card: card, groupID: terminalGroupID(of: card), line: nil, board: fixture.board,
                session: session, onGiveUp: {})
        }
        await raised.value
        #expect(session.isOpenFolderErrorPresented)
        #expect(report.hold != .refused)
        let message = CanvasAgentActions.startMessage(
            report, title: card.title, kind: .start, lineBytes: nil)
        #expect(!message.contains("terminal manager refused"))
        session.isOpenFolderErrorPresented = false
    }

    @Test("A Terminal Group alert during the start wait is reported as a refusal")
    func terminalGroupAlertIsARefusal() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        #expect(created.toolResult?.state == "stopped")
        let card = try #require(fixture.board.cards.last)
        let session = fixture.session
        let raised = Task { @MainActor in
            session.openFolderErrorTitle = WorkspaceSession.terminalGroupErrorTitle
            session.openFolderErrorMessage = "The terminal could not start."
            session.isOpenFolderErrorPresented = true
        }
        let report = try await withShortStartWait(steps: 3) {
            try await CanvasTerminalStarter.start(
                card: card, groupID: terminalGroupID(of: card), line: nil, board: fixture.board,
                session: session, onGiveUp: {})
        }
        await raised.value
        #expect(report.hold == .refused)
        let message = CanvasAgentActions.startMessage(
            report, title: card.title, kind: .start, lineBytes: nil)
        #expect(message.contains("terminal manager refused"))
        session.isOpenFolderErrorPresented = false
    }

    @Test("A Terminal Group alert that was already shown is not read as a new refusal")
    func existingTerminalGroupAlertIsNotNew() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        #expect(created.toolResult?.state == "stopped")
        let card = try #require(fixture.board.cards.last)
        let session = fixture.session
        session.openFolderErrorTitle = WorkspaceSession.terminalGroupErrorTitle
        session.isOpenFolderErrorPresented = true
        let report = try await withShortStartWait(steps: 2) {
            try await CanvasTerminalStarter.start(
                card: card, groupID: terminalGroupID(of: card), line: nil, board: fixture.board,
                session: session, onGiveUp: {})
        }
        #expect(report.hold != .refused)
        session.isOpenFolderErrorPresented = false
    }

    @Test("A start on a background board runs the shell and types its queued line with no click")
    func backgroundStartTypesTheQueuedLine() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        fixture.board.setAgentControlMode(.allow)
        let typed = TypedLines()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.lines.append(line)
                return true
            })
        let response = try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
            let response = try await fixture.call(
                "terminal_create", ["agent": "claude", "prompt": "fix \(secretLine) now"])
            // The drain runs in its own task after the reply. Wall-clock bound.
            _ = await waitUntil { typed.lines.isEmpty == false }
            return response
        }
        #expect(response.error == nil)
        let result = try #require(response.toolResult)
        #expect(result.state == "running")
        let message = try #require(result.message)
        #expect(!message.contains(secretLine))
        #expect(!message.contains("terminal_start"))
        #expect(typed.lines.count == 1)
        #expect(typed.lines.first?.contains(secretLine) == true)
        let card = try #require(fixture.board.cards.last)
        #expect(fixture.board.pendingTerminalLines[card.id] == nil)
        // The chat shows the prompt with the agent that wrote it.
        let prompt = try #require(ChatTypedPrompts.shared.messages(for: card.id).first)
        #expect(prompt.text == "fix \(secretLine) now")
        guard case .agent(let writer, _) = prompt.author else {
            Issue.record("The prompt has the wrong author")
            return
        }
        #expect(fixture.board.cards.contains { $0.id.rawValue == writer })
        #expect(fixture.board.terminalStartRequest == nil)
    }

    @Test("A task in a full command has the agent as its author, so it does not address the peer")
    func commandWithATaskHasItsAuthor() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        fixture.board.setAgentControlMode(.allow)
        let typed = TypedLines()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.lines.append(line)
                return true
            })
        try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
            let created = try await fixture.call(
                "terminal_create", ["command": ["claude", "fix the first part"]])
            #expect(created.error == nil)
            _ = await waitUntil { typed.lines.count == 1 }
            let nodeID = try #require(created.toolResult?.nodeID)
            let sent = try await fixture.call(
                "terminal_send",
                ["node_id": nodeID, "command": ["claude", "--continue", "fix the second part"]])
            #expect(sent.error == nil)
            _ = await waitUntil { typed.lines.count == 2 }
        }
        let card = try #require(fixture.board.cards.last)
        let prompts = ChatTypedPrompts.shared.messages(for: card.id)
        #expect(prompts.map(\.text) == ["fix the first part", "fix the second part"])
        for prompt in prompts {
            guard case .agent(let writer, _) = prompt.author else {
                Issue.record("The prompt has the wrong author")
                continue
            }
            #expect(fixture.board.cards.contains { $0.id.rawValue == writer })
        }
    }

    @Test("terminal_create types cline --tui, the same line as the Agents pane")
    func createTypesTheRosterLine() async throws {
        let fixture = try await CanvasAgentFixture(presented: false)
        fixture.board.setAgentControlMode(.allow)
        let typed = TypedLines()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.lines.append(line)
                return true
            })
        let response = try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
            let response = try await fixture.call("terminal_create", ["agent": "cline"])
            // The drain runs in its own task after the reply. Wall-clock bound.
            _ = await waitUntil { typed.lines.isEmpty == false }
            return response
        }
        #expect(response.error == nil)
        #expect(typed.lines == [CanvasAgentStartLine.line(.cline)])
        #expect(typed.lines == ["cline --tui"])
    }

    @Test("terminal_start on a stopped node starts it while the window is hidden")
    func startWorksWhileTheWindowIsHidden() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        #expect(created.toolResult?.state == "stopped")
        let nodeID = try #require(created.toolResult?.nodeID)
        // An occluded window mounts no usable card view.
        fixture.session.canvasResources[fixture.board.id]?.pause()
        let started = try await fixture.call("terminal_start", ["node_id": nodeID])
        #expect(started.error == nil)
        #expect(started.toolResult?.state == "running")
        #expect(fixture.board.terminalStartRequest == nil)
    }

    @Test("A card that takes the start request and does not start it is bypassed")
    func startFallsBackWhenTheCardDropsTheRequest() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let created = try await fixture.call("terminal_create", ["title": "Plain"])
        let card = try #require(fixture.board.cards.last)
        #expect(created.toolResult?.state == "stopped")
        let board = fixture.board
        // What a mounted card does when it cannot take the view: it clears the
        // request and starts nothing.
        let dropper = Task { @MainActor in
            let seen = await waitUntil { board.terminalStartRequest == card.id }
            if seen { board.terminalStartRequest = nil }
        }
        let report = try await withShortStartWait(steps: 3) {
            try await CanvasTerminalStarter.start(
                card: card, groupID: terminalGroupID(of: card), line: nil, board: board,
                session: fixture.session, onGiveUp: {})
        }
        await dropper.value
        #expect(report.running)
        #expect(report.hold == nil)
    }

    @Test("The drain types each queued line once, in order, and clears the queue")
    func drainTypesOnce() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        let typed = TypedLines()
        #expect(fixture.board.queueTerminalLine("cd /tmp", for: lead.id))
        #expect(fixture.board.queueTerminalLine("claude", for: lead.id))
        let first = Task { await drain(fixture, lead, typed) }
        let second = Task { await drain(fixture, lead, typed) }
        _ = await (first.value, second.value)
        #expect(typed.lines == ["cd /tmp", "claude"])
        #expect(fixture.board.pendingTerminalLines[lead.id] == nil)
        let again = await drain(fixture, lead, typed)
        #expect(again)
        #expect(typed.lines.count == 2)
    }

    @Test("A line is not typed while output is still arriving")
    func drainWaitsForQuiet() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        #expect(fixture.board.queueTerminalLine("claude", for: lead.id))
        var answers = [false, false, false, true]
        var lastAnswer = false
        var quietAtSend: [Bool] = []
        let done = await CanvasTerminalStarter.drain(
            card: lead.id, groupID: terminalGroupID(of: lead), board: fixture.board,
            session: fixture.session, settle: 0, isReady: { _ in true },
            isQuiet: { _ in
                lastAnswer = answers.isEmpty ? true : answers.removeFirst()
                return lastAnswer
            },
            send: { _, _ in
                quietAtSend.append(lastAnswer)
                return true
            })
        #expect(done)
        #expect(quietAtSend == [true])
        #expect(answers.isEmpty)
    }

    @Test("The quiet wait of a terminal that printed nothing starts at its first output")
    func drainWaitsForTheFirstOutput() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        #expect(fixture.board.queueTerminalLine("claude", for: lead.id))
        var (checks, quietChecks) = (0, 0)
        var sentAfterChecks: [Int] = []
        let done = await CanvasTerminalStarter.drain(
            card: lead.id, groupID: terminalGroupID(of: lead), board: fixture.board,
            session: fixture.session, settle: 0, quietWait: 2, isReady: { _ in true },
            isQuiet: { _ in
                quietChecks += 1
                return false
            },
            hasPrinted: { _ in
                checks += 1
                return checks > 3
            },
            send: { _, _ in
                sentAfterChecks.append(checks)
                return true
            })
        #expect(done)
        // Its first output comes at step 3, so step 2 types nothing.
        #expect(sentAfterChecks == [4])
        // Steps 0 to 4 ask. Step 5 types without a question.
        #expect(quietChecks == 5)
    }

    @Test("A silent terminal keeps its line in the queue, so the agent is told")
    func silentTerminalKeepsItsLine() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        #expect(fixture.board.queueTerminalLine("claude", for: lead.id))
        var asks = 0
        // The default rules read the real terminal of the fixture: it has no
        // process here and printed nothing.
        let task = Task {
            await CanvasTerminalStarter.drain(
                card: lead.id, groupID: terminalGroupID(of: lead), board: fixture.board,
                session: fixture.session, settle: 0, quietWait: 1,
                isReady: { _ in
                    asks += 1
                    return true
                },
                send: { _, _ in
                    Issue.record("A line went into a silent terminal")
                    return true
                })
        }
        #expect(await waitUntil { asks > 5 })
        task.cancel()
        #expect(await task.value == false)
        #expect(fixture.board.pendingTerminalLineCount(for: lead.id) == 1)
    }

    @Test("A terminal that never goes quiet gets its line after the quiet wait, one line a step")
    func drainTypesAfterTheQuietWait() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        #expect(fixture.board.queueTerminalLine("one", for: lead.id))
        #expect(fixture.board.queueTerminalLine("two", for: lead.id))
        var checks = 0
        var sentAfterChecks: [Int] = []
        let done = await CanvasTerminalStarter.drain(
            card: lead.id, groupID: terminalGroupID(of: lead), board: fixture.board,
            session: fixture.session, settle: 0, quietWait: 2, isReady: { _ in true },
            isQuiet: { _ in
                checks += 1
                return false
            },
            hasPrinted: { _ in true },
            send: { _, _ in
                sentAfterChecks.append(checks)
                return true
            })
        #expect(done)
        // Steps 0 and 1 ask and wait; step 2 types "one", step 3 types "two".
        #expect(sentAfterChecks == [2, 2])
        #expect(fixture.board.pendingTerminalLines[lead.id] == nil)
    }

    @Test("Ensemble terminals have no lease cap: every live terminal keeps its lease")
    func ensembleTerminalsHaveNoLeaseCap() async throws {
        let fixture = try await CanvasAgentFixture()
        let session = fixture.session
        let board = fixture.board
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        var live = [terminalGroupID(of: fixture.cards[0])]
        for _ in 0..<7 {
            let group = try session.terminal.createLiveGroup(
                instantiation: .ordinaryShell(
                    startingDirectory: "/tmp", shell: shell, profile: profile))
            live.append(group.id)
        }
        for id in live { #expect(session.claimCanvasTerminalLease(id, for: board.id)) }
        session.addCanvasStoppedTerminal(board.id)
        let stopped = try #require(board.cards.last)
        #expect(session.claimCanvasTerminalLease(terminalGroupID(of: stopped), for: board.id))
        #expect(session.canvasTerminalOwners.count == live.count + 1)
        // A start is never held for a count of terminals.
        let report = try await withShortStartWait {
            try await CanvasTerminalStarter.start(
                card: stopped, groupID: terminalGroupID(of: stopped), line: nil, board: board,
                session: session, onGiveUp: {})
        }
        #expect(report.hold == nil)
        #expect(board.terminalStartRequest == stopped.id)
    }

    @Test("A refused send keeps the line at the front for the next drain")
    func refusedSendStaysQueued() throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Queue"))
        try board.add(title: "T", content: .note(snapshot: ""))
        let card = try #require(board.cards.first).id
        #expect(board.queueTerminalLine("one", for: card))
        #expect(board.queueTerminalLine("two", for: card))
        #expect(board.drainPendingTerminalLines(for: card) { _ in false } == 0)
        #expect(board.pendingTerminalLines[card]?.map(\.text) == ["one", "two"])
        let typed = TypedLines()
        #expect(
            board.drainPendingTerminalLines(for: card) {
                typed.lines.append($0)
                return true
            }
                == 2)
        #expect(typed.lines == ["one", "two"])
        #expect(board.pendingTerminalLines[card] == nil)
    }

    @Test("The queue is bounded, expires, and goes with its node or board")
    func queueLifecycle() throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Queue"))
        try board.add(title: "A", content: .note(snapshot: ""))
        try board.add(title: "B", content: .note(snapshot: ""))
        let a = board.cards[0].id
        let b = board.cards[1].id
        for index in 0..<CanvasBoardState.pendingTerminalLineLimit {
            #expect(board.queueTerminalLine("line \(index)", for: a))
        }
        #expect(!board.queueTerminalLine("one too many", for: a))
        // Old lines are dropped, not typed long after the request.
        let old = Date(timeIntervalSinceNow: -CanvasBoardState.pendingTerminalLineLifetime - 1)
        #expect(board.queueTerminalLine("stale", for: b, now: old))
        let typed = TypedLines()
        board.drainPendingTerminalLines(for: b) {
            typed.lines.append($0)
            return true
        }
        #expect(typed.lines.isEmpty)
        #expect(board.pendingTerminalLines[b] == nil)
        // Removing the card drops its lines.
        board.select([a])
        try board.removeSelection()
        #expect(board.pendingTerminalLines[a] == nil)
        #expect(board.queueTerminalLine("x", for: b))
        board.discardPendingTerminalLines()
        #expect(board.pendingTerminalLines.isEmpty)
    }

    @Test("A drain for a card that left the board clears its lines and stops")
    func drainStopsWhenTheCardIsGone() async throws {
        let fixture = try await CanvasAgentFixture()
        let lead = fixture.cards[0]
        let typed = TypedLines()
        let ghost = CanvasCardID()
        #expect(fixture.board.queueTerminalLine("x", for: ghost))
        let done = await drain(fixture, lead, typed, card: ghost)
        #expect(!done)
        #expect(typed.lines.isEmpty)
        #expect(fixture.board.pendingTerminalLines[ghost] == nil)
    }

    @Test("A link that cannot be made is reported, and the node stays")
    func linkFailureIsReportedNotThrown() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        // A caller whose node is not on the board: the node is created, the edge
        // from the caller cannot be.
        let stranger = CanvasCard(
            title: "Gone", rect: CanvasRect(x: 0, y: 0, width: 300, height: 200),
            content: .note(snapshot: ""))
        let caller = CanvasAgentCaller(
            session: fixture.session, board: fixture.board, card: stranger,
            controllerID: UUID(), provider: "claude",
            sendMessage: { _, _ in .init() })
        var call = CanvasAgentToolCall(tool: .terminalCreate)
        call.title = "Orphan Peer"
        call.link = true
        let response = await CanvasAgentActions.perform(call, caller: caller)
        #expect(response.error == nil)
        let result = try #require(response.toolResult)
        #expect(fixture.board.cards.count == 3)
        #expect(fixture.board.connections.isEmpty)
        #expect(result.nodeID != nil)
        #expect(result.edgeID == nil)
        #expect(result.mention == "@orphan-peer")
        let message = try #require(result.message)
        #expect(message.contains("link was not made"))
        #expect(message.contains("edge_create"))
        #expect(message.contains("link_set_state"))
    }

    @Test("Start messages name the hold reason and never a line")
    func startMessagesNameTheReason() {
        var report = CanvasTerminalStartReport()
        report.queuedLines = 2
        report.hold = .unavailable
        let limit = CanvasAgentActions.startMessage(
            report, title: "Peer", kind: .create, lineBytes: 120)
        #expect(limit.contains("no saved shell profile"))
        #expect(limit.contains("120-byte"))
        #expect(limit.contains("queued, not typed"))
        #expect(!limit.contains("limit"))
        #expect(!limit.contains("Four"))
        report.hold = nil
        report.running = true
        let live = CanvasAgentActions.startMessage(
            report, title: "Peer", kind: .create, lineBytes: 120)
        #expect(live.contains("running"))
        #expect(live.contains("ensemble_describe"))
        #expect(!live.contains("queued, not typed"))
        #expect(CanvasAgentActions.queueFullMessage("Peer").contains("queued lines"))
    }

    private func drain(
        _ fixture: CanvasAgentFixture, _ lead: CanvasCard, _ typed: TypedLines,
        card: CanvasCardID? = nil
    ) async -> Bool {
        await CanvasTerminalStarter.drain(
            card: card ?? lead.id, groupID: terminalGroupID(of: lead), board: fixture.board,
            session: fixture.session, settle: 0, isReady: { _ in true }, isQuiet: { _ in true },
            send: { _, line in
                typed.lines.append(line)
                return true
            })
    }

    private func terminalGroupID(of card: CanvasCard) -> TerminalGroupID {
        guard case .terminal(let id) = card.content else {
            preconditionFailure("not a terminal card")
        }
        return id
    }
}

@Suite("Full access for Codex in Ensemble terminals")
@MainActor
struct CanvasFullAccessActionTests {
    private let bypass = CanvasAgentFullAccess.codexBypassFlag

    /// Asks for a full-access Codex node with the switch On and approves it once.
    private func createApproved(_ fixture: CanvasAgentFixture) async throws
        -> CanvasBridgeResponse
    {
        try await CanvasFullAccessPreference.$override.withValue(.init(true)) {
            try await withShortStartWait {
                let task = Task {
                    try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
                }
                let approval = try #require(await fixture.pendingApproval())
                #expect(approval.call.grantsFullAccess)
                #expect(!approval.allowsAlways)
                #expect(approval.summary.contains { $0.hasPrefix("Full access:") })
                CanvasAgentCenter.shared.decide(approval.id, .once)
                return try await task.value
            }
        }
    }

    @Test("With the switch Off, a full request is refused with the switch's name and adds no node")
    func switchOffRefuses() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await CanvasFullAccessPreference.$override.withValue(.init(false)) {
            try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
        }
        #expect(response.error == CanvasAgentFullAccess.switchOffMessage)
        #expect(response.error?.contains("Allow Full access agents") == true)
        #expect(fixture.board.cards.count == 2)
        #expect(CanvasAgentCenter.shared.approvals(for: fixture.board.id).isEmpty)
    }

    @Test("Agent control Off still refuses a full request, with the Off message")
    func agentControlOffRefuses() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.off)
        let response = try await CanvasFullAccessPreference.$override.withValue(.init(true)) {
            try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
        }
        #expect(response.error == CanvasAgentPolicy.offMessage)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("A full request asks even in Allow, never offers Always, and marks the node")
    func asksAndMarksTheNode() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await createApproved(fixture)
        #expect(response.error == nil)
        #expect(response.toolResult?.message?.contains("full access") == true)
        let card = try #require(fixture.board.cards.last)
        #expect(card.fullAccess == true)
        #expect(card.startedBy == .agent("Lead", card: fixture.cards[0].id, .codex))
        #expect(CanvasFullAccessBadge.badge(for: card) == .full)
        guard case .terminal(let groupID) = card.content else {
            Issue.record("not a terminal card")
            return
        }
        #expect(CanvasFullAccessTerminals.shared.groupIDs.contains(groupID))
        // The launch line Rafu types carries the flag.
        var typed: [String] = []
        _ = fixture.board.drainPendingTerminalLines(for: card.id, limit: 8) {
            typed.append($0)
            return true
        }
        #expect(typed.count == 1)
        #expect(typed.first?.hasPrefix("codex \(bypass)") == true)
    }

    @Test("A denied full request adds no node")
    func deniedAddsNothing() async throws {
        let fixture = try await CanvasAgentFixture()
        let response = try await CanvasFullAccessPreference.$override.withValue(.init(true)) {
            let task = Task {
                try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
            }
            let approval = try #require(await fixture.pendingApproval())
            CanvasAgentCenter.shared.decide(approval.id, .deny)
            return try await task.value
        }
        #expect(response.error == CanvasAgentActions.deniedMessage)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("A saved board keeps the badge but never starts full access by itself")
    func savedLayoutStaysInert() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        _ = try await createApproved(fixture)
        let saved = try JSONEncoder().encode(fixture.board.snapshot())
        let text = String(decoding: saved, as: UTF8.self)
        #expect(!text.contains(bypass))
        #expect(!text.contains("danger-full-access"))
        let reopened = CanvasBoardState(
            document: try JSONDecoder().decode(CanvasDocument.self, from: saved))
        let card = try #require(reopened.cards.last)
        #expect(card.fullAccess == true)
        #expect(CanvasFullAccessBadge.badge(for: card) != nil)
        #expect(reopened.pendingTerminalLineCount(for: card.id) == 0)
        #expect(reopened.terminalStartRequest == nil)
        // The row badge comes back from the node flag; no grant does.
        guard case .terminal(let groupID) = card.content else {
            Issue.record("not a terminal card")
            return
        }
        CanvasFullAccessTerminals.shared.adopt(reopened.cards)
        #expect(CanvasFullAccessTerminals.shared.groupIDs.contains(groupID))
    }

    @Test("The badge is only for a marked terminal node, and old files decode without it")
    func badgeModel() throws {
        let group = TerminalGroupID()
        var terminal = CanvasCard(title: "Codex", content: .terminal(groupID: group))
        #expect(CanvasFullAccessBadge.badge(for: terminal) == nil)
        terminal.fullAccess = true
        let badge = try #require(CanvasFullAccessBadge.badge(for: terminal))
        #expect(badge.text == "Full access")
        #expect(badge.accessibilityLabel == "Full access, skips approval prompts")
        #expect(!badge.symbol.isEmpty)
        var note = CanvasCard(title: "Plan", content: .note(snapshot: ""))
        note.fullAccess = true
        #expect(CanvasFullAccessBadge.badge(for: note) == nil)
        let legacy = try JSONEncoder().encode(
            CanvasCard(title: "Codex", content: .terminal(groupID: group)))
        #expect(!String(decoding: legacy, as: UTF8.self).contains("fullAccess"))
        #expect(try JSONDecoder().decode(CanvasCard.self, from: legacy).fullAccess == nil)
    }

    @Test("Turning the switch Off while the question waits refuses the approved call")
    func switchOffWhileWaiting() async throws {
        let fixture = try await CanvasAgentFixture()
        let toggle = CanvasFullAccessPreference.TestSwitch(true)
        let response = try await CanvasFullAccessPreference.$override.withValue(toggle) {
            let task = Task {
                try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
            }
            let approval = try #require(await fixture.pendingApproval())
            toggle.isOn = false
            CanvasAgentCenter.shared.decide(approval.id, .once)
            return try await task.value
        }
        #expect(response.error == CanvasAgentFullAccess.switchOffMessage)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("The activity log names the switch, not Agent control, when the switch is Off")
    func logNamesTheSwitch() async throws {
        let fixture = try await CanvasAgentFixture()
        _ = try await CanvasFullAccessPreference.$override.withValue(.init(false)) {
            try await fixture.call("terminal_create", ["agent": "codex", "access": "full"])
        }
        let outcome = CanvasAgentCenter.shared.log(for: fixture.board.id).last?.outcome
        #expect(outcome == "Blocked: Allow Full access agents is off")
    }

    @Test("A prompt that is a flag is refused before any node or question")
    func promptFlagRefused() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        await #expect(throws: CanvasAgentToolError.self) {
            try await fixture.call(
                "terminal_create", ["agent": "codex", "prompt": " " + bypass])
        }
        #expect(fixture.board.cards.count == 2)
    }

    @Test("The launcher's grant is given once, only after an approved full request")
    func launcherGrantIsOneTime() async throws {
        let fixture = try await CanvasAgentFixture()
        fixture.board.setAgentControlMode(.allow)
        let lead = fixture.cards[0].id
        let request = CanvasBridgeRequest(
            token: fixture.token, operation: CanvasAgentFullAccess.grantOperation,
            provider: "codex")
        try await CanvasFullAccessPreference.$override.withValue(.init(true)) {
            // No approved request: no grant, as for a flag the user typed by hand.
            #expect(await fixture.bridge.handle(request).error != nil)
            CanvasFullAccessTerminals.shared.grant(lead)
            #expect(await fixture.bridge.handle(request).error == nil)
            #expect(await fixture.bridge.handle(request).error != nil)
            // A grant is refused, and used up, when Agent control is Off.
            CanvasFullAccessTerminals.shared.grant(lead)
            fixture.board.setAgentControlMode(.off)
            #expect(await fixture.bridge.handle(request).error != nil)
            #expect(!CanvasFullAccessTerminals.shared.hasGrant(lead))
            fixture.board.setAgentControlMode(.allow)
            _ = try await createApproved(fixture)
        }
        let created = try #require(fixture.board.cards.last)
        #expect(CanvasFullAccessTerminals.shared.hasGrant(created.id))
        // With the switch Off, a grant gives nothing.
        CanvasFullAccessTerminals.shared.grant(lead)
        await CanvasFullAccessPreference.$override.withValue(.init(false)) {
            #expect(await fixture.bridge.handle(request).error != nil)
        }
    }

    @Test("A voice Confirm for full access offers no session grant and has its own key")
    func voiceConfirmNeverGrantsForTheSession() throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Voice"))
        let full = VoiceConfirmRequest(
            call: try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "codex", "access": "full"]),
            board: board)
        let plain = VoiceConfirmRequest(
            call: try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "codex"]),
            board: board)
        #expect(!full.offersSessionGrant)
        #expect(plain.offersSessionGrant)
        #expect(full.grantKey != plain.grantKey)
    }

    @Test("Agent rows carry full access to the badge and to VoiceOver")
    func agentRows() {
        let rows = NotchAgentRow.rows(from: [
            NotchTerminalInput(
                id: UUID(), title: "Codex", cli: .codex, status: .bell, fullAccess: true),
            NotchTerminalInput(id: UUID(), title: "Plain", cli: .codex, status: .bell),
        ])
        #expect(rows.map(\.fullAccess) == [true, false])
        #expect(rows[0].accessibilityLabel.hasSuffix("Full access, skips approval prompts"))
        #expect(!rows[1].accessibilityLabel.contains("Full access"))
    }
}
