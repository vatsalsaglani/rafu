import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The story of the user: Rafu starts again, the agents of the board are
/// stopped and their links are paused, and Claude Code gets "resume all your
/// links".
@Suite("Agents that come back after a restart of Rafu")
@MainActor
struct CanvasResumeAllAgentsTests {
    @MainActor private final class Typed { var all: [String] = [] }

    private let fixture: CanvasAgentFixture
    private let store = MemoryResumeStore()
    private let resumes: CanvasAgentResumes
    private let lead: CanvasCardID
    private var board: CanvasBoardState { fixture.board }
    private var session: WorkspaceSession { fixture.session }

    init() async throws {
        let fixture = try await CanvasAgentFixture()
        self.fixture = fixture
        lead = fixture.cards[0].id
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { _, _ in nil }
        parts.hasFile = { _, _, _ in true }
        parts.terminals = { [] }
        let root = try #require(fixture.session.rootURL)
        parts.folder = { _ in root.path }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: root, codexHomeDirectory: root)
        resumes = CanvasAgentResumes(store: store, parts: parts)
    }

    private struct Team {
        let cards: [CanvasCardID]
        let edges: [CanvasConnection]
    }

    /// As after a restart: no terminal group, a paused message link from the
    /// lead, and the last conversation in the store.
    private func addStoppedTeam(fullAccess: Bool = false) async throws -> Team {
        let programs: [(ConductorCLIID, ChatProgram, String)] = [
            (.antigravity, .antigravity, "agy-1"), (.codex, .codex, "codex-1"),
            (.grokBuild, .grokBuild, "grok-1"),
        ]
        var cards: [CanvasCardID] = []
        for (cli, program, id) in programs {
            let card = try board.add(
                title: "\(program)", content: .terminal(groupID: TerminalGroupID()))
            cards.append(card)
            await store.save(
                ChatResumePointer(
                    boardID: board.id.rawValue, cardID: card.rawValue, program: program,
                    sessionID: id, folder: session.rootURL?.path ?? "",
                    account: ChatResumePointer.defaultAccount, savedAt: Date()))
            let index = cards.count
            board.refreshResources { document in
                guard let at = document.cards.firstIndex(where: { $0.id == card }) else { return }
                document.cards[at].startedBy = .user(cli)
                document.cards[at].fullAccess = fullAccess && cli == .codex ? true : nil
                document.cards[at].rect.y = Double(index) * 1_000
            }
        }
        let edges = cards.map { CanvasConnection(from: lead, to: $0, behavior: .session) }
        try board.edit { $0.connections += edges }
        return Team(cards: cards, edges: edges)
    }

    /// No shell runs. `typed` keeps each line that Rafu would type.
    private func run(_ body: @MainActor (_ typed: Typed) async throws -> Void) async throws {
        let typed = Typed()
        let seams = CanvasTerminalStarter.DrainSeams(
            isReady: { _ in true },
            send: { _, line in
                typed.all.append(line)
                return true
            })
        try await CanvasAgentResumes.$override.withValue(resumes) {
            try await CanvasAgentActions.$resumeStep.withValue({ await Task.yield() }) {
                try await CanvasTerminalStarter.$confirmSteps.withValue(1) {
                    try await CanvasTerminalStarter.$drainSeams.withValue(seams) {
                        try await body(typed)
                    }
                }
            }
        }
    }

    private static let lines = [
        "agy --conversation=agy-1", "codex resume codex-1", "grok --resume grok-1",
    ]

    private func isEnabled(_ edge: CanvasConnection) -> Bool {
        CanvasLiveBridge.shared.isEnabled(edge.id, in: board)
    }

    @Test("Allow: one call resumes the three agents in order and sets the three links live")
    func storyInAllow() async throws {
        let team = try await addStoppedTeam()
        board.setAgentControlMode(.allow)
        let viewport = board.viewport
        try await run { typed async throws in
            let response = try await fixture.call("agents_resume")
            #expect(response.error == nil)
            let result = try #require(response.toolResult)
            let rows = try #require(result.agents)
            #expect(rows.map(\.nodeID) == team.cards.map(\.rawValue.uuidString))
            #expect(rows.allSatisfy { $0.state == .resuming })
            #expect(rows.allSatisfy { $0.link == "live_when_connected" })
            #expect(rows.map(\.agent) == ["agy", "codex", "grok"])
            #expect(result.message?.contains("list_connections") == true)
            #expect(result.message?.contains("do not sleep") == true)
            #expect(team.edges.allSatisfy(isEnabled))
            // The same call again starts nothing more.
            let again = try await fixture.call("agents_resume")
            #expect(again.toolResult?.agents?.allSatisfy { $0.state == .resuming } == true)
            #expect(await waitUntil { typed.all.count >= 3 })
            #expect(typed.all == Self.lines)
        }
        #expect(CanvasAgentCenter.shared.approvals(for: board.id).isEmpty)
        // The view and the keyboard stay where the user has them.
        #expect(board.viewport == viewport)
        #expect(!board.contentIsActive)
    }

    @Test("Ask: one approval names the three agents, and only then they start")
    func storyInAsk() async throws {
        let team = try await addStoppedTeam()
        try await run { typed async throws in
            let task = Task { try await fixture.call("agents_resume") }
            let approval = try #require(await fixture.pendingApproval())
            #expect(CanvasAgentCenter.shared.approvals(for: board.id).count == 1)
            let text = approval.summary.joined(separator: "\n")
            for name in ["Antigravity", "Codex", "Grok Build"] { #expect(text.contains(name)) }
            #expect(text.contains("Links:"))
            #expect(!approval.allowsAlways)
            #expect(typed.all.isEmpty && !team.edges.contains(where: isEnabled))
            // An agent that comes later is not in the question.
            let late = try board.add(title: "Late", content: .terminal(groupID: TerminalGroupID()))
            board.refreshResources { document in
                for index in document.cards.indices where document.cards[index].id == late {
                    document.cards[index].startedBy = .user(.claudeCode)
                }
            }
            CanvasAgentCenter.shared.decide(approval.id, .once)
            #expect(try await task.value.error == nil)
            #expect(await waitUntil { typed.all.count >= 3 })
            #expect(typed.all == Self.lines)
            #expect(team.edges.allSatisfy(isEnabled))
        }
    }

    @Test("Off and Deny: nothing starts and no link changes")
    func storyInOffAndDeny() async throws {
        let team = try await addStoppedTeam()
        try await run { typed async throws in
            let task = Task { try await fixture.call("agents_resume") }
            let approval = try #require(await fixture.pendingApproval())
            CanvasAgentCenter.shared.decide(approval.id, .deny)
            #expect(try await task.value.error != nil)
            board.setAgentControlMode(.off)
            #expect(try await fixture.call("agents_resume").error != nil)
            #expect(CanvasAgentCenter.shared.approvals(for: board.id).isEmpty)
            #expect(typed.all.isEmpty && !team.edges.contains(where: isEnabled))
            #expect(!CanvasResumeAllAgents.shared.isWaiting(team.cards[0], on: board.id))
        }
    }

    @Test("Full access never comes back by a tool, and the link of a skipped agent stays")
    func fullAccess() async throws {
        let team = try await addStoppedTeam(fullAccess: true)
        board.setAgentControlMode(.allow)
        let codex = team.cards[1].rawValue.uuidString
        try await run { typed async throws in
            let rows = try #require(try await fixture.call("agents_resume").toolResult?.agents)
            #expect(rows.map(\.state) == [.resuming, .skipped, .resuming])
            #expect(rows[1].reason == CanvasAgentActions.fullAccessResumeReason)
            #expect(team.edges.map(isEnabled) == [true, false, true])
            let start = try await fixture.call("terminal_start", ["node_id": codex])
            #expect(start.error?.contains("Full access") == true)
            #expect(await waitUntil { typed.all.count >= 2 })
            #expect(typed.all == [Self.lines[0], Self.lines[2]])
        }
    }

    @Test("One named agent, and links false")
    func oneAgent() async throws {
        let team = try await addStoppedTeam()
        board.setAgentControlMode(.allow)
        try await run { typed async throws in
            let response = try await fixture.call(
                "agents_resume",
                ["node_ids": [team.cards[2].rawValue.uuidString], "links": false])
            #expect(response.toolResult?.agents?.map(\.link) == ["paused"])
            #expect(await waitUntil { !typed.all.isEmpty })
            #expect(typed.all == [Self.lines[2]])
            #expect(!team.edges.contains(where: isEnabled))
            #expect(
                try await fixture.call("agents_resume", ["node_ids": [UUID().uuidString]]).error
                    != nil)
        }
    }

    @Test("A note and a plain shell are skipped with a reason, and Rafu asks nothing")
    func nothingToStart() async throws {
        let shell = try board.add(title: "Shell", content: .terminal(groupID: TerminalGroupID()))
        try await run { typed async throws in
            let ids = [fixture.cards[1].id, shell].map(\.rawValue.uuidString)
            let rows = try #require(
                try await fixture.call("agents_resume", ["node_ids": ids]).toolResult?.agents)
            #expect(rows.map(\.state) == [.skipped, .skipped])
            #expect(rows.allSatisfy { $0.reason == CanvasAgentActions.noAgentReason })
            let all = try await fixture.call("agents_resume")
            #expect(all.toolResult?.message == "This Ensemble has no other agent.")
            #expect(typed.all.isEmpty)
        }
    }

    @Test("terminal_start brings the agent back in its node, or starts the shell only")
    func terminalStart() async throws {
        let team = try await addStoppedTeam()
        board.setAgentControlMode(.allow)
        let ids = team.cards.map(\.rawValue.uuidString)
        try await run { typed async throws in
            let resumed = try await fixture.call("terminal_start", ["node_id": ids[0]])
            #expect(resumed.toolResult?.state == "starting")
            #expect(resumed.toolResult?.message?.contains("with its last conversation") == true)
            #expect(await waitUntil { typed.all == [Self.lines[0]] })
            let new = try await fixture.call(
                "terminal_start", ["node_id": ids[1], "start": "new_conversation"])
            #expect(new.toolResult?.message?.contains("a new conversation.") == true)
            #expect(await waitUntil { typed.all == [Self.lines[0], "codex"] })
            _ = try await fixture.call("terminal_start", ["node_id": ids[2], "start": "shell"])
            #expect(typed.all.count == 2)
            let card = try #require(board.cards.first { $0.id == team.cards[2] })
            guard case .terminal(let group) = card.content else { return }
            #expect(session.terminal.terminalGroup(group) != nil)
            #expect(card.title == "grokBuild")
        }
    }

    @Test("Each tool that finds a stopped agent names agents_resume and its node")
    func hints() async throws {
        let team = try await addStoppedTeam()
        board.setAgentControlMode(.allow)
        let codex = team.cards[1].rawValue.uuidString
        let next = "agents_resume with node_ids [\"\(codex)\"]"
        try await run { typed async throws in
            await resumes.waitForRows(of: board.id)
            let link = try await fixture.call(
                "link_set_state", ["edge_id": team.edges[1].id.uuidString, "state": "live"])
            #expect(link.toolResult?.message?.contains(next) == true)
            for arguments: [String: Any] in [
                ["node_id": codex, "text": "hello"], ["node_id": codex, "command": ["codex"]],
            ] {
                let send = try await fixture.call("terminal_send", arguments)
                #expect(send.error?.contains(next) == true)
            }
            let message = await fixture.bridge.handle(
                CanvasBridgeRequest(
                    token: fixture.token, operation: "send", clientID: fixture.client,
                    provider: "claude", destination: codex, text: "hello"))
            #expect(message.error?.contains(next) == true)
            let list = await fixture.bridge.handle(
                CanvasBridgeRequest(
                    token: fixture.token, operation: "list", clientID: fixture.client,
                    provider: "claude"))
            #expect(list.peers.first { $0.id == codex }?.next?.contains(next) == true)
            let describe = try await fixture.call("ensemble_describe")
            #expect(describe.toolResult?.message?.hasPrefix("3 agents are stopped.") == true)
            #expect(describe.toolResult?.nodes?.first { $0.id == codex }?.agent == "codex")
            #expect(typed.all.isEmpty)
        }
    }

    @Test("Resume All Agents starts all but the Full access one, and says so. Links stay paused")
    func resumeAllCommand() async throws {
        let team = try await addStoppedTeam(fullAccess: true)
        let all = CanvasResumeAllAgents()
        try await run { typed async throws in
            #expect(
                all.targets(on: board, session: session).map(\.id) == [
                    team.cards[0], team.cards[2],
                ])
            all.startAll(on: board, session: session, pace: .init(step: { await Task.yield() }))
            #expect(board.notice?.message == CanvasResumeAllAgents.heldNotice(1))
            #expect(await waitUntil { typed.all.count >= 2 })
            #expect(typed.all == [Self.lines[0], Self.lines[2]])
            #expect(!team.edges.contains(where: isEnabled))
            #expect(await waitUntil { all.targets(on: board, session: session).isEmpty })
        }
    }

    @Test("A stopped agent with no terminal is Stopped on its card, and a plain shell is not")
    func status() async throws {
        let team = try await addStoppedTeam()
        let shell = try board.add(title: "Shell", content: .terminal(groupID: TerminalGroupID()))
        func status(_ id: CanvasCardID) throws -> AgentCardStatus? {
            CanvasCardCommands(
                card: try #require(board.cards.first { $0.id == id }), board: board,
                session: session
            ).agentCardStatus
        }
        #expect(try status(team.cards[0]) == .stopped)
        #expect(try status(shell) == nil)
    }
}
