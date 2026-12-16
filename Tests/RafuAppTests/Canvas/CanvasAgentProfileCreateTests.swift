import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Agent profiles in terminal_create, describe and links")
@MainActor
struct CanvasAgentProfileCreateTests {
    private static let personalClaude = AgentProfile(
        kind: .claude, name: "Personal", configDirectory: "/Users/u/.claude-personal")
    private static let otherClaude = AgentProfile(
        kind: .claude, name: "Work gateway", configDirectory: "/Users/u/.claude-work")

    private func call(
        _ fixture: CanvasAgentProfileBoard, _ arguments: [String: Any]
    ) async throws -> CanvasBridgeResponse {
        let call = try CanvasAgentToolCall.parse(tool: "terminal_create", arguments: arguments)
        return await fixture.bridge.handle(
            CanvasBridgeRequest(
                token: fixture.token, operation: "tool", clientID: fixture.client,
                provider: "claude", agentCall: call))
    }

    private func createdCard(_ fixture: CanvasAgentProfileBoard) throws -> CanvasCard {
        try #require(fixture.board.cards.last { $0.id != fixture.lead.id })
    }

    @Test("No profile and a caller with a profile: the new node gets it, with no question in Allow")
    func createInheritsCallersProfile() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        await fixture.register("claude")
        fixture.board.setAgentControlMode(.allow)
        world.model.assignments.setNodeChoice(
            .profile(Self.personalClaude.id), board: fixture.board.id, card: fixture.lead.id,
            kind: .claude)
        let response = try await CanvasAgentProfiles.$override.withValue(world.model) {
            try await call(fixture, ["agent": "claude"])
        }
        #expect(response.error == nil)
        #expect(response.toolResult?.status == .ok)
        let card = try createdCard(fixture)
        #expect(
            world.model.assignments.nodeChoice(
                board: fixture.board.id, card: card.id, kind: .claude)
                == .profile(Self.personalClaude.id))
    }

    @Test("A named different profile in Allow asks once, and the question names it")
    func createWithOtherProfileAsks() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        world.statusBox.value = AgentProfileStatus(state: .signedOut)
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        await fixture.register("claude")
        fixture.board.setAgentControlMode(.allow)
        let boardID = fixture.board.id
        try await CanvasAgentProfiles.$override.withValue(world.model) {
            let task = Task {
                try await call(fixture, ["agent": "claude", "profile": "personal"])
            }
            _ = await waitUntil { !CanvasAgentCenter.shared.approvals(for: boardID).isEmpty }
            let approval = try #require(CanvasAgentCenter.shared.approvals(for: boardID).first)
            #expect(!approval.allowsAlways)
            #expect(
                approval.summary.contains {
                    $0.hasSuffix("wants to start Claude Code with the profile Personal.")
                })
            #expect(approval.summary.contains("This node uses the default account."))
            #expect(
                approval.summary.contains(
                    "Personal: Signed out. The new agent will ask you to sign in."))
            CanvasAgentCenter.shared.decide(approval.id, .once)
            let response = try await task.value
            #expect(response.error == nil)
        }
        let card = try createdCard(fixture)
        #expect(
            world.model.assignments.nodeChoice(board: boardID, card: card.id, kind: .claude)
                == .profile(Self.personalClaude.id))
    }

    @Test("A cross-account start with no question is refused at the start, with no node")
    func performRefusesCrossAccountWithoutQuestion() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        fixture.board.setAgentControlMode(.allow)
        let caller = CanvasAgentCaller.voice(
            session: fixture.session, board: fixture.board, callerID: UUID())
        let unasked = try CanvasAgentToolCall.parse(
            tool: "terminal_create", arguments: ["agent": "claude", "profile": "Personal"])
        var asked = unasked
        asked.profileLines = ["Rafu (voice) wants to start Claude Code with the profile Personal."]
        let (refused, allowed) = await CanvasAgentProfiles.$override.withValue(world.model) {
            await CanvasTerminalStarter.$confirmSteps.withValue(1) {
                let refused = await CanvasAgentActions.perform(unasked, caller: caller)
                let cardsAfterRefusal = fixture.board.cards.count
                let allowed = await CanvasAgentActions.perform(asked, caller: caller)
                return ((refused, cardsAfterRefusal), allowed)
            }
        }
        #expect(refused.0.error?.contains(CanvasAgentActions.accountChangedReason) == true)
        #expect(refused.1 == 1)
        #expect(allowed.error == nil)
        #expect(fixture.board.cards.count == 2)
    }

    @Test("Removing a node and then Undo keeps its profile; opening a board prunes the rest")
    func undoOfRemovalKeepsSelection() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        let boardID = fixture.board.id
        let leadID = fixture.lead.id
        world.model.assignments.setNodeChoice(
            .profile(Self.personalClaude.id), board: boardID, card: leadID, kind: .claude)
        fixture.board.select([leadID])
        CanvasAgentProfiles.$override.withValue(world.model) {
            fixture.session.removeCanvasCards(boardID)
        }
        #expect(fixture.board.cards.isEmpty)
        // The in-memory record is gone; the stored selection stays.
        #expect(
            world.model.assignments.nodeChoice(board: boardID, card: leadID, kind: .claude)
                == .profile(Self.personalClaude.id))
        fixture.board.performUndo()
        #expect(fixture.board.cards.contains { $0.id == leadID })
        #expect(
            world.model.assignments.nodeChoice(board: boardID, card: leadID, kind: .claude)
                == .profile(Self.personalClaude.id))
        #expect(
            world.model.resolution(at: fixture.place, kind: .claude).profileID
                == Self.personalClaude.id)
        // Opening a board drops the stored choices of cards it no longer has.
        let gone = CanvasCardID()
        world.model.assignments.setNodeChoice(
            .default, board: boardID, card: gone, kind: .claude)
        world.model.prune(fixture.board)
        #expect(
            world.model.assignments.nodeChoice(board: boardID, card: gone, kind: .claude) == nil)
        #expect(
            world.model.assignments.nodeChoice(board: boardID, card: leadID, kind: .claude)
                == .profile(Self.personalClaude.id))
    }

    @Test("Agent control Off refuses a cross-account start")
    func createOffRefuses() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        await fixture.register("claude")
        fixture.board.setAgentControlMode(.off)
        let response = try await CanvasAgentProfiles.$override.withValue(world.model) {
            try await call(fixture, ["agent": "claude", "profile": "Personal"])
        }
        #expect(response.error == CanvasAgentPolicy.offMessage)
        #expect(fixture.board.cards.count == 1)
    }

    @Test("An unknown name, or a profile whose folder is missing, is refused with no node")
    func createUnknownOrMissing() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await fixture.register("claude")
        fixture.board.setAgentControlMode(.allow)
        world.folders = []
        await world.syncFolders()
        let (unknown, missing) = try await CanvasAgentProfiles.$override.withValue(world.model) {
            (
                try await call(fixture, ["agent": "claude", "profile": "Nobody"]),
                try await call(fixture, ["agent": "claude", "profile": "Personal"])
            )
        }
        #expect(unknown.error?.contains(CanvasAgentProfiles.unknownProfileReason) == true)
        #expect(
            missing.error?.contains(CanvasAgentProfiles.unavailableReason("Personal")) == true)
        #expect(fixture.board.cards.count == 1)
    }

    @Test("A Codex peer from a Claude caller with no profile gets no node choice")
    func createOtherKindGetsDefaults() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await world.syncFolders()
        await fixture.register("claude")
        fixture.board.setAgentControlMode(.allow)
        world.model.assignments.setNodeChoice(
            .profile(Self.personalClaude.id), board: fixture.board.id, card: fixture.lead.id,
            kind: .claude)
        let response = try await CanvasAgentProfiles.$override.withValue(world.model) {
            try await call(fixture, ["agent": "codex"])
        }
        #expect(response.error == nil)
        let card = try createdCard(fixture)
        for kind in AgentProfileKind.allCases {
            #expect(
                world.model.assignments.nodeChoice(
                    board: fixture.board.id, card: card.id, kind: kind) == nil)
        }
    }

    @Test("ensemble_describe gives profile names, never a path or an email")
    func describeNamesOnly() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude, Self.otherClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await fixture.register("claude")
        world.model.assignments.setNodeChoice(
            .profile(Self.personalClaude.id), board: fixture.board.id, card: fixture.lead.id,
            kind: .claude)
        let call = try CanvasAgentToolCall.parse(tool: "ensemble_describe", arguments: [:])
        let response = await CanvasAgentProfiles.$override.withValue(world.model) {
            await fixture.bridge.handle(
                CanvasBridgeRequest(
                    token: fixture.token, operation: "tool", clientID: fixture.client,
                    provider: "claude", agentCall: call))
        }
        let result = try #require(response.toolResult)
        #expect(result.profiles?.map(\.name).sorted() == ["Personal", "Work gateway"])
        #expect(result.callerProfile == "Personal")
        #expect(result.nodes?.first?.profile == "Personal")
        let values =
            (result.profiles ?? []).flatMap { [$0.agent, $0.name] }
            + [result.callerProfile].compactMap { $0 }
            + (result.nodes ?? []).compactMap(\.profile)
        for value in values {
            #expect(!value.hasPrefix("/"))
            #expect(!value.hasPrefix("~"))
            #expect(!value.contains("@"))
        }
        let json = String(decoding: try #require(result.agentJSON()), as: UTF8.self)
        #expect(!json.contains("claude-personal"))
    }

    @Test("A Live link between two accounts of one kind pauses with a notice; two kinds do not")
    func linksAcrossAccountsPause() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personalClaude])
        let fixture = try await CanvasAgentProfileBoard()
        await fixture.register("claude")
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let launch = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        let group = try fixture.session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(startingDirectory: "/tmp", shell: shell, profile: launch))
        try fixture.board.add(title: "Reviewer", content: .terminal(groupID: group.id))
        let peer = try #require(fixture.board.cards.last)
        CanvasAgentCenter.shared.noteCreatedTerminal(peer.id, caller: UUID(), agent: "claude")
        try fixture.board.addConnection(from: fixture.lead.id, to: peer.id, behavior: .session)
        let edge = try #require(fixture.board.connections.first)
        fixture.bridge.resume(edge.id, in: fixture.board, cause: .userResume)
        #expect(fixture.bridge.isEnabled(edge.id, in: fixture.board))
        world.model.assignments.setNodeChoice(
            .profile(Self.personalClaude.id), board: fixture.board.id, card: peer.id,
            kind: .claude)
        world.model.pauseLinksAcrossAccounts(
            in: fixture.board, session: fixture.session, bridge: fixture.bridge)
        #expect(!fixture.bridge.isEnabled(edge.id, in: fixture.board))
        #expect(world.model.hasDifferentAccounts(edge.id, in: fixture.board.id))
        #expect(
            fixture.board.notice?.message
                == "Link paused: Lead and Reviewer use different accounts.")
        // Resume is one click; the words stay while the accounts differ.
        fixture.board.notice?.action?.perform()
        #expect(fixture.bridge.isEnabled(edge.id, in: fixture.board))
        #expect(world.model.hasDifferentAccounts(edge.id, in: fixture.board.id))
        // A Codex peer is another kind: no difference.
        CanvasAgentCenter.shared.noteCreatedTerminal(peer.id, caller: UUID(), agent: "codex")
        world.model.refreshLinks(
            in: fixture.board, session: fixture.session, bridge: fixture.bridge)
        #expect(!world.model.hasDifferentAccounts(edge.id, in: fixture.board.id))
    }
}
