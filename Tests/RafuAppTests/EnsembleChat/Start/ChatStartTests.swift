import Foundation
import RafuCore
import Testing

@testable import RafuApp

@MainActor
private final class ProgramList {
    var programs: [ChatStartProgram]
    init(_ programs: [ChatStartProgram]) { self.programs = programs }
}

@Suite("Start an agent from the chat")
@MainActor
struct ChatStartTests {
    private static let personal = AgentProfile(
        kind: .claude, name: "Personal", configDirectory: "/tmp/rafu-fixture/claude-personal")

    private static func programs(
        ready: Set<AgentProfileKind> = [.claude, .codex],
        statuses: [String: AgentProfileStatus.State] = [:],
        agents: [ConductorCLIID] = [.antigravity, .grokBuild],
        availability: [ConductorCLIID: AgentTerminalAvailability] = [:], isChecking: Bool = false
    ) -> [ChatStartProgram] {
        ChatStartProgram.programs(
            entries: CanvasAgentStartCatalog.entries(
                readyKinds: ready, profiles: [personal], statuses: statuses, readyAgents: agents),
            isChecking: isChecking, availability: { availability[$0] })
    }

    private func form(_ cli: ConductorCLIID, _ instruction: String = "") -> ChatStartForm {
        var form = ChatStartForm()
        form.select(cli)
        form.instruction = instruction
        return form
    }

    // MARK: Programs

    @Test("The form always lists the four programs and says why one cannot start")
    func programStates() {
        let programs = Self.programs(
            ready: [.claude], statuses: ["default:claude": .signedOut],
            agents: [], availability: [.antigravity: .notAuthenticated("run `agy` to sign in")])
        #expect(programs.map(\.cli) == [.claudeCode, .codex, .antigravity, .grokBuild])
        // One account that can start is enough.
        #expect(
            programs.map(\.word) == ["Ready", "Not installed", "Sign in first", "Not installed"])
        #expect(Self.programs(isChecking: true).allSatisfy { $0.state == .checking })
    }

    @Test("When no account can start, the program shows the reason of the catalogue")
    func signedOutEverywhere() {
        let programs = Self.programs(statuses: [
            "default:claude": .signedOut,
            "profile:\(Self.personal.id.uuidString)": .expired,
        ])
        #expect(programs[0].word == "Signed out")
        #expect(!programs[0].isReady)
    }

    // MARK: Validation

    @Test("The line of each program, with the instruction as one quoted argument")
    func lines() throws {
        let programs = Self.programs()
        #expect(try form(.claudeCode).launch(in: programs).line == "claude")
        #expect(
            try form(.claudeCode, "  Don't stop;\nrm -rf /  ").launch(in: programs).line
                == "claude 'Don'\\''t stop; rm -rf /'")
        #expect(
            try form(.antigravity, "Review it").launch(in: programs).line
                == "agy -i 'Review it'")
        #expect(
            try form(.grokBuild, "Review it").launch(in: programs).line == "grok 'Review it'")
        var codex = form(.codex, "Review it")
        codex.model = "gpt-5.5"
        codex.effort = "high"
        let line = try codex.launch(in: programs).line
        #expect(line.hasPrefix("codex -m gpt-5.5 -c "))
        #expect(line.hasSuffix(" 'Review it'"))
    }

    @Test("One word cannot be read as a command of the program")
    func oneWord() throws {
        let programs = Self.programs()
        #expect(try form(.claudeCode, "update").launch(in: programs).line.hasSuffix("'update '"))
        #expect(!(try form(.antigravity, "update").launch(in: programs).line.contains("update ")))
    }

    @Test("Text that a program can read as an option or a command is refused")
    func refusals() {
        let programs = Self.programs()
        #expect(throws: ChatStartForm.Refusal.startsWithHyphen) {
            try form(.codex, "--yolo now").launch(in: programs)
        }
        #expect(throws: ChatStartForm.Refusal.tooLong) {
            try form(.claudeCode, String(repeating: "word ", count: 300)).launch(in: programs)
        }
        #expect(throws: ChatStartForm.Refusal.notAccepted) {
            var bad = form(.claudeCode)
            bad.model = "a b"
            _ = try bad.launch(in: programs)
        }
    }

    @Test("A new program clears the values of the old one and keeps the instruction")
    func selectClears() {
        var form = form(.claudeCode, "Review it")
        form.model = "opus"
        form.effort = "max"
        form.entryID = "agent.claude.default"
        form.select(.codex)
        #expect(form.model == nil && form.effort == nil && form.entryID == nil)
        #expect(form.instruction == "Review it")
        #expect(!ChatStartForm.efforts(for: .codex).contains("auto"))
    }

    // MARK: Start

    /// No shell runs, so the queued line stays where the test can read it.
    private func withoutShell<T>(
        _ world: CanvasAgentProfileWorld, _ body: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        try await CanvasAgentProfiles.$override.withValue(world.model) {
            try await CanvasTerminalStarter.$drainSeams.withValue(
                .init(isReady: { _ in false }, send: { _, _ in false })
            ) { try await body() }
        }
    }

    @Test("A start adds one node to the board, with its account and the whole line")
    func startAddsNode() async throws {
        let world = CanvasAgentProfileWorld(profiles: [Self.personal])
        let fixture = try await CanvasAgentProfileBoard()
        let model = ChatStartModel(programs: { Self.programs() }, refresh: {})
        model.form.entryID = "agent.claude.\(Self.personal.id.uuidString)"
        model.form.instruction = "Review it"
        try await withoutShell(world) {
            #expect(model.start(on: fixture.board, session: fixture.session))
            let card = try #require(model.startedCard)
            #expect(fixture.board.cards.count == 2)
            #expect(
                fixture.board.pendingTerminalLines[card]?.map(\.text) == ["claude 'Review it'"])
            #expect(
                fixture.board.pendingTerminalLines[card]?.first?.chatPrompt
                    == ChatTypedPrompt(author: .user, text: "Review it"))
            #expect(
                world.model.assignments.nodeChoice(
                    board: fixture.board.id, card: card, kind: .claude)
                    == .profile(Self.personal.id))
            #expect(fixture.board.cards.last?.title == "Claude Code")
            #expect(ChatStartRecords.shared[card]?.instruction == "Review it")
            // The chat shows no card that could type the line.
            #expect(await waitUntil { fixture.board.terminalLineDrains.contains(card) })
            // A second press does not add a second agent.
            #expect(!model.start(on: fixture.board, session: fixture.session))
            #expect(fixture.board.cards.count == 2)
            fixture.board.pendingTerminalLines[card] = nil
        }
    }

    @Test("The start of Antigravity keeps its launch mark")
    func antigravityMark() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let model = ChatStartModel(programs: { Self.programs() }, refresh: {})
        model.form = form(.antigravity, "Review it")
        try await withoutShell(world) {
            #expect(model.start(on: fixture.board, session: fixture.session))
            let card = try #require(model.startedCard)
            let line = try #require(fixture.board.pendingTerminalLines[card]?.first)
            #expect(line.text == "agy -i 'Review it'")
            #expect(line.startsAntigravity)
            fixture.board.pendingTerminalLines[card] = nil
        }
    }

    @Test("A program that is no longer ready at the press does not start")
    func disabledCannotStart() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let list = ProgramList(Self.programs())
        let model = ChatStartModel(programs: { list.programs }, refresh: {})
        #expect(model.programs[0].isReady)
        list.programs = Self.programs(ready: [], agents: [])
        await withoutShell(world) {
            #expect(!model.start(on: fixture.board, session: fixture.session))
            #expect(model.problem?.contains("not installed") == true)
            #expect(await !model.startDefault(on: fixture.board, session: fixture.session))
        }
        #expect(fixture.board.cards.count == 1)
    }

    @Test("The quick start uses the first program that is ready, with no instruction")
    func quickStart() async throws {
        let world = CanvasAgentProfileWorld()
        let fixture = try await CanvasAgentProfileBoard()
        let model = ChatStartModel(programs: { Self.programs(ready: [.codex]) }, refresh: {})
        model.form.instruction = "Text the user still writes"
        try await withoutShell(world) {
            #expect(await model.startDefault(on: fixture.board, session: fixture.session))
            let card = try #require(model.startedCard)
            #expect(fixture.board.pendingTerminalLines[card]?.map(\.text) == ["codex"])
            fixture.board.pendingTerminalLines[card] = nil
        }
        #expect(model.form.instruction == "Text the user still writes")
    }
}
