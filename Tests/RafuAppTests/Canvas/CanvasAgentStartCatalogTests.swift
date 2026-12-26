import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Agent start catalogue")
struct CanvasAgentStartCatalogTests {
    private static let personal = AgentProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, kind: .claude,
        name: "personal-test", configDirectory: "/tmp/rafu-fixture/claude-personal")
    private static let api = AgentProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, kind: .claude,
        name: "api", configDirectory: "/tmp/rafu-fixture/claude-api")
    private static let work = AgentProfile(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, kind: .codex,
        name: "work", configDirectory: "/tmp/rafu-fixture/codex-work")

    private static func entries(
        ready: Set<AgentProfileKind> = [.claude, .codex],
        statuses: [String: AgentProfileStatus.State] = [:]
    ) -> [CanvasAgentStartCatalog.Entry] {
        CanvasAgentStartCatalog.entries(
            readyKinds: ready, profiles: [work, personal, api], statuses: statuses)
    }

    @Test("Each ready kind, then Default, then its profiles in store order")
    func order() {
        let entries = Self.entries()
        #expect(
            entries.map(\.title) == [
                "Claude Code · Default", "Claude Code · personal-test", "Claude Code · api",
                "Codex · Default", "Codex · work",
            ])
        #expect(entries[0].id == "agent.claude.default")
        #expect(entries[1].id == "agent.claude.00000000-0000-0000-0000-000000000001")
        #expect(entries[0].profile == nil)
        #expect(entries.allSatisfy { $0.isEnabled })
    }

    @Test("A kind that is not ready has no entries")
    func notReady() {
        let entries = Self.entries(ready: [.codex])
        #expect(entries.map(\.title) == ["Codex · Default", "Codex · work"])
        #expect(Self.entries(ready: []).isEmpty)
    }

    @Test("Signed out or expired is disabled with the status word; unknown allows a start")
    func disabled() {
        let entries = Self.entries(statuses: [
            "profile:00000000-0000-0000-0000-000000000001": .signedOut,
            "profile:00000000-0000-0000-0000-000000000002": .expired,
            "default:codex": .couldNotCheck,
            "default:claude": .signedIn,
        ])
        #expect(entries[0].disabledReason == nil)
        #expect(entries[1].disabledReason == "Signed out")
        #expect(entries[2].disabledReason == "Sign-in expired")
        #expect(entries[3].isEnabled)
        #expect(entries[4].isEnabled)
    }

    @Test("The status key is the checker's cache key")
    func statusKey() {
        #expect(
            CanvasAgentStartCatalog.statusKey(kind: .claude, profile: Self.personal)
                == AgentProfileChecker.Target.profile(Self.personal).id)
        #expect(
            CanvasAgentStartCatalog.statusKey(kind: .codex, profile: nil)
                == AgentProfileChecker.Target.default(.codex).id)
    }

    @Test("Type-ahead matches agent and profile names, case-insensitive")
    func matches() {
        let entries = Self.entries()
        #expect(
            CanvasAgentStartCatalog.matches("PERS", in: entries).map(\.title) == [
                "Claude Code · personal-test"
            ])
        #expect(CanvasAgentStartCatalog.matches("codex", in: entries).count == 2)
        #expect(CanvasAgentStartCatalog.matches("default", in: entries).count == 2)
        #expect(CanvasAgentStartCatalog.matches(" ", in: entries) == entries)
        #expect(CanvasAgentStartCatalog.matches("zzz", in: entries).isEmpty)
    }

    @Test("Each ready agent with no accounts follows the accounts, by name and in order")
    @MainActor
    func readyAgents() {
        let entries = CanvasAgentStartCatalog.entries(
            readyKinds: [.claude], profiles: [Self.personal], statuses: [:],
            readyAgents: [.antigravity, .openCode, .claudeCode])
        #expect(
            entries.map(\.title) == [
                "Claude Code · Default", "Claude Code · personal-test", "Antigravity", "OpenCode",
            ])
        #expect(entries[0].id == "agent.claude.default")
        #expect(entries[2].id == "agent.antigravity")
        #expect(entries[3].id == "agent.openCode")
        #expect(entries[2].cli == .antigravity)
        #expect(entries[2].kind == nil)
        #expect(entries[2].profile == nil)
        #expect(entries[2].isEnabled)
        #expect(!entries[2].hasAccounts)
        #expect(entries[0].cli == .claudeCode)
        #expect(entries[0].hasAccounts)
        #expect(
            CanvasAgentStartCatalog.matches("anti", in: entries).map(\.id) == ["agent.antigravity"])
        // "Default" names an account, never an agent with no accounts.
        #expect(CanvasAgentStartCatalog.matches("default", in: entries).count == 1)
        #expect(
            CanvasAddPaletteAgentRow.helpText(entries[2]) == "Add Antigravity and start it")
        #expect(CanvasAddPaletteAgentRow.accessibilityLabel(entries[2]) == "Add Antigravity")
        #expect(
            CanvasAddPaletteAgentRow.accessibilityLabel(entries[1])
                == "Add Claude Code, personal-test")
    }

    @Test("The Add palette puts agent rows between the tiles and the shell chips")
    @MainActor
    func paletteEntries() {
        let zsh = TerminalShell(
            path: "/opt/rafu-fixture-shells/zsh", name: "zsh", isDefault: true)
        let fish = TerminalShell(
            path: "/opt/rafu-fixture-shells/fish", name: "fish", isDefault: false)
        let agents = Self.entries()
        let all = CanvasAddPaletteEntry.entries(matching: "", shells: [zsh, fish], agents: agents)
        #expect(
            all
                == CanvasAddKind.allCases.map { .item(.kind($0)) } + [.serviceIcon]
                + agents.map(CanvasAddPaletteEntry.agent)
                + [.item(.terminalShell(zsh)), .item(.terminalShell(fish))])
        #expect(all.filter(\.isAgent).count == agents.count)
        let filtered = CanvasAddPaletteEntry.entries(matching: "pers", shells: [], agents: agents)
        #expect(filtered == [.agent(agents[1])])
        #expect(
            CanvasAddPaletteAgentRow.helpText(agents[1])
                == "Add Claude Code with personal-test and start it")
    }

    @Test("Arrow keys walk tiles, then one column of agent rows, then chips")
    func navigation() {
        typealias Nav = CanvasAddPaletteNavigation
        // 7 tiles (0-2, 3-5, 6), 3 agent rows (7, 8, 9), 3 chips (10-11, 12).
        func move(_ index: Int, _ direction: Nav.Direction) -> Int {
            Nav.move(index, direction, tileCount: 7, agentCount: 3, chipCount: 3)
        }
        #expect(move(6, .down) == 7)  // last tile row → first agent row
        #expect(move(4, .down) == 6)  // short last row still catches Down
        #expect(move(7, .down) == 8)
        #expect(move(9, .down) == 10)  // last agent row → first chip
        #expect(move(10, .up) == 9)  // first chip row → last agent row
        #expect(move(11, .up) == 9)
        #expect(move(12, .up) == 10)
        #expect(move(8, .up) == 7)
        #expect(move(7, .up) == 6)  // first agent row → last tile row
        #expect(move(6, .right) == 7)
        #expect(move(7, .left) == 6)
        // No chips: the last agent row stays.
        #expect(Nav.move(9, .down, tileCount: 7, agentCount: 3, chipCount: 0) == 9)
        // No tiles (a query that matches only agents).
        #expect(Nav.move(0, .up, tileCount: 0, agentCount: 2, chipCount: 0) == 0)
        #expect(Nav.move(0, .down, tileCount: 0, agentCount: 2, chipCount: 0) == 1)
        // No agent rows: unchanged tile → chip rule.
        #expect(Nav.move(6, .down, tileCount: 7, agentCount: 0, chipCount: 3) == 7)
    }
}

@Suite("Adding an agent node")
@MainActor
struct CanvasAgentAddNodeTests {
    @Test("The node lands at the given centre and keeps the chosen profile as its own")
    func centreAndChoice() async throws {
        let profile = AgentProfile(
            kind: .claude, name: "personal-test",
            configDirectory: "/tmp/rafu-fixture/claude-personal")
        let world = CanvasAgentProfileWorld(profiles: [profile])
        let fixture = try await CanvasAgentProfileBoard()
        let entry = CanvasAgentStartCatalog.Entry(
            kind: .claude, profile: profile, disabledReason: nil)
        let card = try #require(
            world.model.addAgentNode(
                entry, board: fixture.board, session: fixture.session,
                center: CGPoint(x: 900, y: 700)))
        let rect = try #require(fixture.board.cards.first { $0.id == card }?.rect)
        #expect(abs(rect.x + rect.width / 2 - 900) < 1)
        #expect(abs(rect.y + rect.height / 2 - 700) < 1)
        #expect(
            world.model.assignments.nodeChoice(board: fixture.board.id, card: card, kind: .claude)
                == .profile(profile.id))
        #expect(fixture.board.creationCenter == nil)
    }

    @Test("A disabled entry starts nothing")
    func disabledEntry() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let before = fixture.board.cards.count
        let entry = CanvasAgentStartCatalog.Entry(
            kind: .codex, profile: nil, disabledReason: "Signed out")
        #expect(
            world.model.addAgentNode(entry, board: fixture.board, session: fixture.session) == nil)
        #expect(fixture.board.cards.count == before)
    }

    @Test("A dropped row with a removed profile shows a notice and never falls back to Default")
    func dropUnknownProfile() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let before = fixture.board.cards.count
        let card = world.model.dropAgentStart(
            kind: .claude, profileID: UUID(), board: fixture.board, session: fixture.session,
            at: CGPoint(x: 900, y: 700))
        #expect(card == nil)
        #expect(fixture.board.cards.count == before)
        #expect(fixture.board.notice?.message == CanvasAgentProfiles.removedProfileNotice)
    }

    @Test("A dropped profile of another kind is refused the same way")
    func dropWrongKind() async throws {
        let codex = AgentProfile(
            kind: .codex, name: "work", configDirectory: "/tmp/rafu-fixture/codex-work")
        let world = CanvasAgentProfileWorld(profiles: [codex])
        let fixture = try await CanvasAgentProfileBoard()
        #expect(
            world.model.dropAgentStart(
                kind: .claude, profileID: codex.id, board: fixture.board,
                session: fixture.session, at: .zero) == nil)
        #expect(fixture.board.notice?.message == CanvasAgentProfiles.removedProfileNotice)
    }

    @Test("A dropped row lands on the nearest free spot with its profile and the set-down ring")
    func dropLandsFree() async throws {
        let profile = AgentProfile(
            kind: .claude, name: "personal-test",
            configDirectory: "/tmp/rafu-fixture/claude-personal")
        let world = CanvasAgentProfileWorld(profiles: [profile])
        let fixture = try await CanvasAgentProfileBoard()
        let lead = fixture.lead.rect
        let point = CGPoint(x: lead.x + lead.width / 2, y: lead.y + lead.height / 2)
        let card = try #require(
            world.model.dropAgentStart(
                kind: .claude, profileID: profile.id, board: fixture.board,
                session: fixture.session, at: point))
        let rect = try #require(fixture.board.cards.first { $0.id == card }?.rect)
        let expected = CanvasBoardDropGeometry.freeRect(
            for: .terminal(groupID: TerminalGroupID()), centeredAt: point,
            avoiding: CanvasBoardDropGeometry.obstacles(in: [fixture.lead]))
        #expect(rect == expected)
        #expect(fixture.board.landing?.ids == [card])
        #expect(
            world.model.assignments.nodeChoice(board: fixture.board.id, card: card, kind: .claude)
                == .profile(profile.id))
    }

    @Test("A full board shows a notice and starts nothing")
    func fullBoard() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        while fixture.board.cards.count < CanvasLimits.cards {
            try fixture.board.add(title: "Note", content: .note(snapshot: ""), animated: false)
        }
        let card = world.model.addAgentNode(
            kind: .claude, profile: nil, board: fixture.board, session: fixture.session,
            center: CGPoint(x: 10, y: 10))
        #expect(card == nil)
        #expect(fixture.board.notice?.message == CanvasAgentProfiles.fullBoardNotice)
        #expect(fixture.board.creationCenter == nil)
    }

    @Test("An agent with no accounts gets a node, its line and no account choice")
    func rosterAgentNode() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let before = fixture.board.cards.count
        let card = try #require(
            world.model.addAgentNode(
                cli: .antigravity, board: fixture.board, session: fixture.session))
        #expect(fixture.board.cards.count == before + 1)
        let content = try #require(fixture.board.cards.first { $0.id == card }?.content)
        guard case .terminal = content else {
            Issue.record("The new node is not a terminal node")
            return
        }
        let lines = try #require(fixture.board.pendingTerminalLines[card])
        #expect(lines.map(\.text) == ["agy"])
        #expect(
            fixture.board.cards.first { $0.id == card }?.startedBy == .user(.antigravity))
        // The pane start is the launch record for the `agy` folder-trust watch.
        #expect(lines.first?.startsAntigravity == true)
        for kind in AgentProfileKind.allCases {
            #expect(
                world.model.assignments.nodeChoice(board: fixture.board.id, card: card, kind: kind)
                    == nil)
        }
    }

    @Test("Cline starts with --tui and does not arm the agy watch")
    func clineNode() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let card = try #require(
            world.model.addAgentNode(cli: .cline, board: fixture.board, session: fixture.session))
        // The name of the program, so that its `@name` is not `@terminal`.
        #expect(fixture.board.cards.last?.title == ConductorCLIID.cline.displayName)
        let lines = try #require(fixture.board.pendingTerminalLines[card])
        #expect(lines.map(\.text) == ["cline --tui"])
        #expect(lines.first?.startsAntigravity == false)
    }

    @Test("Claude Code by roster id is the Default account start")
    func claudeByRoster() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let card = try #require(
            world.model.addAgentNode(
                cli: .claudeCode, board: fixture.board, session: fixture.session))
        #expect(fixture.board.pendingTerminalLines[card]?.map(\.text) == ["claude"])
        #expect(fixture.board.cards.first { $0.id == card }?.startedBy == .user(.claudeCode))
        #expect(
            world.model.assignments.nodeChoice(board: fixture.board.id, card: card, kind: .claude)
                == .default)
    }

    @Test("An agent with no accounts on a full board shows the notice and adds nothing")
    func rosterAgentFullBoard() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        while fixture.board.cards.count < CanvasLimits.cards {
            try fixture.board.add(title: "Note", content: .note(snapshot: ""), animated: false)
        }
        let before = fixture.board.cards.count
        let card = world.model.addAgentNode(
            cli: .openCode, board: fixture.board, session: fixture.session,
            center: CGPoint(x: 10, y: 10))
        #expect(card == nil)
        #expect(fixture.board.cards.count == before)
        #expect(fixture.board.notice?.message == CanvasAgentProfiles.fullBoardNotice)
        #expect(fixture.board.creationCenter == nil)
    }

    @Test("A catalogue entry of an agent with no accounts queues the agent's line")
    func rosterEntryStart() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let card = try #require(
            world.model.addAgentNode(
                CanvasAgentStartCatalog.Entry(cli: .geminiCLI), board: fixture.board,
                session: fixture.session, center: CGPoint(x: 900, y: 700)))
        #expect(fixture.board.pendingTerminalLines[card]?.map(\.text) == ["gemini"])
        let rect = try #require(fixture.board.cards.first { $0.id == card }?.rect)
        #expect(abs(rect.x + rect.width / 2 - 900) < 1)
        #expect(fixture.board.creationCenter == nil)
    }

    @Test("A dropped agent with no accounts lands on the nearest free spot with the ring")
    func rosterAgentDropLandsFree() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let lead = fixture.lead.rect
        let point = CGPoint(x: lead.x + lead.width / 2, y: lead.y + lead.height / 2)
        let card = try #require(
            world.model.addAgentNode(
                cli: .antigravity, board: fixture.board, session: fixture.session, dropAt: point))
        let rect = try #require(fixture.board.cards.first { $0.id == card }?.rect)
        let expected = CanvasBoardDropGeometry.freeRect(
            for: .terminal(groupID: TerminalGroupID()), centeredAt: point,
            avoiding: CanvasBoardDropGeometry.obstacles(in: [fixture.lead]))
        #expect(rect == expected)
        #expect(fixture.board.landing?.ids == [card])
        #expect(fixture.board.pendingTerminalLines[card]?.map(\.text) == ["agy"])
    }
}
