import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Start, stop and remove an agent from the chat")
@MainActor
struct ChatAgentActionsTests {
    private let fixture: CanvasAgentProfileBoard
    private let records = ChatStartRecords()
    private let choices = ChatAgentSettingsStore()

    init() async throws {
        fixture = try await CanvasAgentProfileBoard()
        // Chat shows no cards, so no card takes a start request.
        fixture.session.canvasResources[fixture.board.id]?.present(
            owner: UUID(), as: .chatPanel)
    }

    /// Adds an agent node whose terminal is stopped, or is not there.
    private func addAgent(
        _ title: String, hasTerminal: Bool, cli: ConductorCLIID = .antigravity
    ) throws -> CanvasCardID {
        let board = fixture.board
        let card: CanvasCardID
        if hasTerminal {
            card = try #require(fixture.session.addCanvasStoppedTerminal(board.id))
        } else {
            card = try board.add(title: title, content: .terminal(groupID: TerminalGroupID()))
        }
        board.refreshResources { document in
            for index in document.cards.indices where document.cards[index].id == card {
                document.cards[index].title = title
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

    private func groupID(_ card: CanvasCardID) throws -> TerminalGroupID {
        guard case .terminal(let id)? = fixture.board.cards.first(where: { $0.id == card })?.content
        else { throw CancellationError() }
        return id
    }

    /// No shell runs, so the queued line stays where the test can read it.
    private func withoutShell(_ body: nonisolated(nonsending) () async throws -> Void)
        async throws
    {
        try await CanvasTerminalStarter.$drainSeams.withValue(
            .init(isReady: { _ in false }, send: { _, _ in false })
        ) {
            try await CanvasTerminalStarter.$confirmSteps.withValue(1) { try await body() }
        }
    }

    @Test("Start on a stopped agent uses the same node and types its program, one time")
    func startStopped() async throws {
        let board = fixture.board
        let card = try addAgent("Terminal", hasTerminal: true)
        let stopped = try agent(card)
        #expect(stopped.runState == .stopped)
        #expect(stopped.name == "Antigravity")
        #expect(stopped.mention == "@terminal")
        let count = board.cards.count
        try await withoutShell { () async throws in
            #expect(
                ChatAgentActions.start(
                    stopped, on: board, session: fixture.session, records: records))
            // A second press before the start returns does nothing.
            #expect(
                !ChatAgentActions.start(
                    stopped, on: board, session: fixture.session, records: records))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(board.pendingTerminalLines[card]?.map(\.text) == ["agy"])
            #expect(board.pendingTerminalLines[card]?.first?.startsAntigravity == true)
            #expect(try agent(card).runState == .running)
            #expect(board.cards.count == count)
            #expect(records[card]?.cli == .antigravity)
            // The old entry says "stopped". The live shell gets no line.
            #expect(
                !ChatAgentActions.start(
                    stopped, on: board, session: fixture.session, records: records))
            board.pendingTerminalLines[card] = nil
        }
    }

    @Test("A start line that still waits is not typed a second time")
    func startWithQueuedLine() async throws {
        let board = fixture.board
        let card = try addAgent("Neon", hasTerminal: true)
        _ = board.queueTerminalLine("agy -i 'Review it'", for: card)
        try await withoutShell { () async throws in
            #expect(
                ChatAgentActions.start(
                    try agent(card), on: board, session: fixture.session, records: records))
            #expect(await waitUntil { !records.isStarting(card) })
            #expect(board.pendingTerminalLines[card]?.map(\.text) == ["agy -i 'Review it'"])
            board.pendingTerminalLines[card] = nil
        }
    }

    @Test("Start with no terminal makes one in the same node and keeps the title")
    func startWithoutTerminal() async throws {
        let board = fixture.board
        let card = try addAgent("Neon", hasTerminal: false)
        let old = try groupID(card)
        let count = board.cards.count
        try await withoutShell { () async throws in
            #expect(
                ChatAgentActions.start(
                    try agent(card), on: board, session: fixture.session, records: records))
            #expect(try groupID(card) != old)
            #expect(try agent(card).name == "Neon")
            #expect(try agent(card).runState == .running)
            #expect(board.pendingTerminalLines[card]?.map(\.text) == ["agy"])
            #expect(board.cards.count == count)
            board.pendingTerminalLines[card] = nil
        }
    }

    private func startWithChoice(_ card: CanvasCardID) async throws -> [String] {
        #expect(
            ChatAgentActions.start(
                try agent(card), on: fixture.board, session: fixture.session, records: records,
                choices: choices))
        #expect(await waitUntil { !records.isStarting(card) })
        return fixture.board.pendingTerminalLines[card]?.map(\.text) ?? []
    }

    @Test("A start types the chosen model one time", arguments: [true, false])
    func startWithModel(hasTerminal: Bool) async throws {
        let board = fixture.board
        let card = try addAgent("Neon", hasTerminal: hasTerminal, cli: .claudeCode)
        choices.setNextStart(
            .init(model: "opus", effort: "high"), for: card, on: board.id, cli: .claudeCode)
        try await withoutShell { () async throws in
            #expect(try await startWithChoice(card) == ["claude --model opus --effort high"])
            #expect(choices.nextStart(for: card, cli: .claudeCode) == nil)
            board.pendingTerminalLines[card] = nil
        }
    }

    @Test("A start drops the line of an earlier choice that still waits")
    func startWithOldChoice() async throws {
        let board = fixture.board
        let card = try addAgent("Neon", hasTerminal: true, cli: .claudeCode)
        let old = "claude --model opus"
        records.begin(card, on: board.id, cli: .claudeCode, instruction: nil, chosenLine: old)
        _ = board.queueTerminalLine(old, for: card)
        choices.setNextStart(.init(model: "sonnet"), for: card, on: board.id, cli: .claudeCode)
        try await withoutShell { () async throws in
            #expect(try await startWithChoice(card) == ["claude --model sonnet"])
            board.pendingTerminalLines[card] = nil
        }
    }

    @Test("A start with an instruction that waits is typed alone, and the choice stays")
    func startWithChoiceAndInstruction() async throws {
        let board = fixture.board
        let card = try addAgent("Neon", hasTerminal: true, cli: .claudeCode)
        _ = board.queueTerminalLine("claude 'Review it'", for: card)
        choices.setNextStart(.init(model: "opus"), for: card, on: board.id, cli: .claudeCode)
        try await withoutShell { () async throws in
            #expect(try await startWithChoice(card) == ["claude 'Review it'"])
            #expect(choices.nextStart(for: card, cli: .claudeCode) == .init(model: "opus"))
            board.pendingTerminalLines[card] = nil
        }
    }

    @Test("A choice that the program cannot take gives a plain start")
    func startWithUnusableChoice() async throws {
        let board = fixture.board
        for (cli, request, line) in [
            (ConductorCLIID.antigravity, .init(model: "not-a-listed-model"), "agy"),
            (.claudeCode, .init(effort: "auto"), "claude"),
        ] as [(ConductorCLIID, CanvasAgentConfigureRequest, String)] {
            let card = try addAgent("Neon", hasTerminal: true, cli: cli)
            choices.setNextStart(request, for: card, on: board.id, cli: cli)
            try await withoutShell { () async throws in
                #expect(try await startWithChoice(card) == [line])
                #expect(choices.nextStart(for: card, cli: cli) == nil)
                board.pendingTerminalLines[card] = nil
            }
        }
    }

    /// The fixture has no real process, so there is no question before the stop.
    @Test("Stop closes the terminal and keeps the node, which can start again")
    func stop() throws {
        let card = fixture.lead.id
        fixture.board.refreshResources { $0.cards[0].startedBy = .user(.codex) }
        #expect(try agent(card).runState == .running)
        ChatAgentActions.stop(try agent(card), on: fixture.board, session: fixture.session)
        #expect(try agent(card).runState == .noTerminal)
        #expect(ChatAgentActions.canStart(try agent(card), records: records))
    }

    @Test("Remove selects the node and asks with the popup of the board")
    func remove() throws {
        let card = try addAgent("Neon", hasTerminal: false)
        let count = fixture.board.cards.count
        ChatAgentActions.requestRemoval(
            try agent(card), on: fixture.board, session: fixture.session)
        #expect(fixture.board.selection == [card])
        #expect(fixture.session.pendingCanvasRemoval == fixture.board.id)
        #expect(fixture.board.cards.count == count)
    }

    @Test("Only a stopped agent offers a start")
    func offersStart() {
        func offers(_ state: ChatAgentRunState) -> Bool {
            ChatAgentActions.canStart(
                ChatFixtures.agent("A", cli: .codex, program: .codex, runState: state),
                records: records)
        }
        #expect(offers(.stopped) && offers(.noTerminal))
        #expect(!offers(.running) && !offers(.cannotStart))
    }
}

@Suite("Start records and start health")
@MainActor
struct ChatStartHealthTests {
    private static let start = Date(timeIntervalSince1970: 1_000)
    private static let late = start.addingTimeInterval(ChatStartHealth.grace)

    private func health(
        _ runState: ChatAgentRunState, seen: Bool = false, starting: Bool = false,
        pending: Bool = false, giveUp: String? = nil, now: Date = late
    ) -> ChatStartHealth {
        ChatStartHealth.resolve(
            record: ChatStartRecord(
                board: CanvasID(), cli: .codex, instruction: nil, startedAt: Self.start,
                giveUpReason: giveUp),
            runState: runState, isStarting: starting, isAgentSeen: seen, hasPendingLines: pending,
            now: now)
    }

    @Test("The health of a start")
    func table() {
        #expect(
            ChatStartHealth.resolve(
                record: nil, runState: .noTerminal, isStarting: false, isAgentSeen: false,
                hasPendingLines: false, now: Self.late) == .ok)
        #expect(health(.running, seen: true, giveUp: "Late") == .ok)
        #expect(health(.running, giveUp: "Late") == .notStarted("Late"))
        for state in [ChatAgentRunState.stopped, .cannotStart, .noTerminal] {
            #expect(health(state) == .notStarted(ChatStartHealth.notRunning))
        }
        #expect(health(.stopped, starting: true) == .starting)
        #expect(health(.running, now: Self.late.addingTimeInterval(-1)) == .starting)
        #expect(health(.running, pending: true) == .starting)
        guard case .notStarted(let message) = health(.running) else {
            Issue.record("A late start with no agent has no message")
            return
        }
        #expect(message.contains("does not see Codex"))
    }

    @Test("The records keep the newest 16, a short instruction, and no removed card")
    func records() throws {
        let records = ChatStartRecords()
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        let kept = try board.add(title: "A", content: .note(snapshot: ""))
        let ids = [kept] + (0..<16).map { _ in CanvasCardID() }
        for (index, id) in ids.enumerated().reversed() {
            records.begin(
                id, on: board.id, cli: .codex, instruction: String(repeating: "x", count: 600),
                now: Self.start.addingTimeInterval(-Double(index)))
        }
        #expect(records[ids[16]] == nil)
        #expect(ids.dropLast().allSatisfy { records[$0] != nil })
        #expect(records[kept]?.instruction?.count == ChatStartRecords.instructionLimit)
        let other = CanvasCardID()
        records.begin(other, on: CanvasID(), cli: .codex, instruction: "  ")
        #expect(records[other]?.instruction == nil)
        records.prune(board)
        #expect(records[kept] != nil && records[ids[1]] == nil && records[other] != nil)
    }
}
