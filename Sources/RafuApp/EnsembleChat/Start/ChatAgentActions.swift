import Foundation
import RafuCore

/// Start, stop and remove for one agent node. The chat, the board and the menu
/// bar all go through here.
@MainActor
enum ChatAgentActions {
    enum Mode {
        /// Continue the last conversation, or start one when Rafu knows none.
        case resume
        case newConversation
    }

    /// How a resume is checked. Tests replace it.
    struct ResumeCheck {
        var step: @MainActor () async -> Void = {
            try? await Task.sleep(for: CanvasTerminalStarter.step)
        }
        var isInFront: @MainActor (WorkspaceTerminalController, ConductorCLIID) -> Bool = {
            ChatAgentActions.isInFront($0, $1)
        }
    }

    static let unknownProgram = "Rafu does not know which program ran here"
    static let newConversation = "This starts a new conversation."
    static let resumes = "This resumes the last conversation."
    static let startFailed = "Rafu could not start the terminal."
    nonisolated static let newConversationTitle = "Start New Conversation"

    /// The time to see the program after its line was typed.
    static let agentSteps = CanvasAgentConfigureRunner.agentStartSteps
    /// A program that refuses the conversation shows for a moment and quits.
    /// This is longer than the wait of one look at the process in front.
    static let staySteps = 25

    /// The terminal is not running and Rafu can start one. Never true for a
    /// live shell: the program can wait there at a question that Rafu cannot see.
    static func offersStart(_ agent: ChatAgentEntry) -> Bool {
        agent.runState == .stopped || agent.runState == .noTerminal
    }

    /// The start of this agent is not done: Rafu does not see it run yet. The
    /// line about a start goes away when this is false.
    static func isStartOpen(_ agent: ChatAgentEntry) -> Bool {
        offersStart(agent) || agent.isStarting || !agent.isAgentSeen
    }

    static func canStart(_ agent: ChatAgentEntry, records: ChatStartRecords = .shared) -> Bool {
        offersStart(agent) && startLine(agent) != nil && !records.isStarting(agent.id)
    }

    /// Also true for a live shell when Rafu sees the shell itself in front, as
    /// after a resume that did not work.
    static func canStartNew(
        _ agent: ChatAgentEntry, on board: CanvasBoardState, session: WorkspaceSession,
        records: ChatStartRecords = .shared
    ) -> Bool {
        if canStart(agent, records: records) { return true }
        guard agent.runState == .running, startLine(agent) != nil, !records.isStarting(agent.id),
            board.pendingTerminalLineCount(for: agent.id) == 0
        else { return false }
        return ChatSendQueue.controller(of: agent.id, on: board, session: session)?
            .agentIdentity.foreground == .shell
    }

    /// Rafu knows a conversation that a Start continues.
    static func resumesLast(_ agent: ChatAgentEntry, on board: CanvasBoardState) -> Bool {
        CanvasAgentResumes.current.pointer(
            board: board.id, card: agent.id, program: chatProgram(agent)) != nil
    }

    /// Finds the conversation that a Start continues, so that the words of the
    /// start are right before the user selects it. Nothing starts.
    static func prepareStart(_ agent: ChatAgentEntry, on board: CanvasBoardState) async {
        guard offersStart(agent), let program = chatProgram(agent) else { return }
        await CanvasAgentResumes.current.prepare(
            board: board.id, card: agent.id, program: program)
    }

    /// What a start does with the conversation.
    static func startEffect(_ agent: ChatAgentEntry, on board: CanvasBoardState) -> String {
        resumesLast(agent, on: board) ? resumes : newConversation
    }

    static func startHelp(_ agent: ChatAgentEntry, on board: CanvasBoardState) -> String {
        startLine(agent) == nil
            ? unknownProgram : "Start \(agent.name). \(startEffect(agent, on: board))"
    }

    /// Why `start` did nothing.
    static func cannotStart(_ agent: ChatAgentEntry) -> String {
        startLine(agent) == nil ? unknownProgram + "." : startFailed
    }

    static func program(_ agent: ChatAgentEntry) -> ConductorCLIID {
        agent.startedProgram ?? agent.cli
    }

    private static func chatProgram(_ agent: ChatAgentEntry) -> ChatProgram? {
        AgentHookProvider(cli: program(agent)).map(ChatProgram.init)
    }

    private static func startLine(_ agent: ChatAgentEntry) -> String? {
        CanvasAgentStartLine.line(program(agent))
    }

    /// The start line with the model, the effort and the speed that the user chose, or
    /// `plain` when the program cannot start with them.
    private static func startLine(
        _ cli: ConductorCLIID, _ request: CanvasAgentConfigureRequest, plain: String
    ) -> String {
        guard !request.isEmpty else { return plain }
        return CanvasAgentStartLine.argv(
            agent: CanvasAgentStartLine.agentName(cli), prompt: nil, model: request.model,
            effort: request.effort, speed: request.speed
        ).flatMap(CanvasAgentShell.commandLine) ?? plain
    }

    /// Starts the program again in the same node. The state is read again here,
    /// because `agent` can be old. A resume that does not work types nothing
    /// more, and it never becomes a new conversation. `reveals` false starts it
    /// in the background: the view of the board does not move.
    @discardableResult
    static func start(
        _ agent: ChatAgentEntry, on board: CanvasBoardState, session: WorkspaceSession,
        mode: Mode = .resume, records: ChatStartRecords = .shared,
        choices: ChatAgentSettingsStore = .shared, check: ResumeCheck = .init(),
        reveals: Bool = true
    ) -> Bool {
        let isAllowed =
            mode == .resume
            ? canStart(agent, records: records)
            : canStartNew(agent, on: board, session: session, records: records)
        guard isAllowed, let plain = startLine(agent),
            let card = board.cards.first(where: { $0.id == agent.id }),
            case .terminal(let groupID) = card.content
        else { return false }
        let state = runState(groupID, session)
        guard state != .cannotStart, state != .running || mode == .newConversation else {
            return false
        }
        let cli = program(agent)
        let program = chatProgram(agent)
        let agentResumes = CanvasAgentResumes.current
        let choice = choices.nextStart(for: card.id, cli: cli)
        let request = ChatAgentSettingsActions.startable(choice ?? .init(), for: cli)
        let line = startLine(cli, request, plain: plain)
        let last = records[card.id]
        records.begin(
            card.id, on: board.id, cli: cli, instruction: last?.instruction,
            chosenLine: line == plain ? nil : line)
        dropStaleLines(
            [plain, last?.chosenLine].compactMap(\.self), program: program, card: card.id,
            board: board)

        let start = Start(
            card: card.id, cli: cli, board: board, session: session, records: records,
            plain: plain, line: line, request: request, reveals: reveals,
            choiceIsUsed: { if let choice { choices.endNextStart(choice, for: card.id) } })
        // A start with an instruction that still waits is the start that was asked for.
        if mode == .resume, let program,
            agentResumes.mayResume(board: board.id, card: card.id, program: program),
            !isQueued(plain, for: card.id, on: board)
        {
            records.setStarting(card.id, true)
            Task(name: "Resume agent in Ensemble terminal") {
                defer { records.setStarting(card.id, false) }
                await resume(start, program: program, check: check)
            }
            return true
        }
        let queued = {
            if mode == .newConversation {
                agentResumes.forget(board: board.id, card: card.id, program: program)
            }
        }
        if state == .noTerminal {
            if startInNewTerminal(start, line: line) { queued() }
            return true
        }
        records.setStarting(card.id, true)
        Task(name: "Start agent again in Ensemble terminal") {
            defer { records.setStarting(card.id, false) }
            guard runState(groupID, session) == state else { return }
            if await startInOldTerminal(start, line: line) { queued() }
        }
        return true
    }

    /// Closes the terminal, after the usual confirmation. The node stays.
    static func stop(
        _ agent: ChatAgentEntry, on board: CanvasBoardState, session: WorkspaceSession
    ) {
        guard
            case .terminal(let groupID)? = board.cards.first(where: { $0.id == agent.id })?.content,
            session.terminal.terminalGroup(groupID) != nil
        else { return }
        session.requestTerminalGroupClose(groupID)
    }

    /// Asks with the same popup as the board. Undo gives the node back.
    static func requestRemoval(
        _ agent: ChatAgentEntry, on board: CanvasBoardState, session: WorkspaceSession
    ) {
        guard board.cards.contains(where: { $0.id == agent.id }) else { return }
        board.select([agent.id])
        session.requestCanvasCardRemoval(board.id)
    }

    // MARK: Steps

    private static func runState(_ groupID: TerminalGroupID, _ session: WorkspaceSession)
        -> ChatAgentRunState
    {
        ChatBoardAgentDirectory.runState(
            of: session.terminal.terminalGroup(groupID)?.panes.first)
    }

    /// One start, and how it tells the user that it did not work.
    private struct Start {
        let card: CanvasCardID
        let cli: ConductorCLIID
        let board: CanvasBoardState
        let session: WorkspaceSession
        let records: ChatStartRecords
        /// The start line with no option. A line that waits is compared with it.
        let plain: String
        /// The line of a new conversation, with the choice of the user.
        let line: String
        let request: CanvasAgentConfigureRequest
        let reveals: Bool
        /// Call it when the terminal has a line with the choice. A start that
        /// types nothing keeps the choice for the next one.
        let choiceIsUsed: @MainActor () -> Void
        /// It continues a conversation, so a failure is a resume failure.
        var isResume = false

        var node: CanvasCard? { board.cards.first { $0.id == card } }

        var groupID: TerminalGroupID? {
            guard case .terminal(let id)? = node?.content else { return nil }
            return id
        }

        func fail(_ reason: String) {
            records.giveUp(card, reason: reason, isResumeFailure: isResume)
            board.showNotice(reason)
        }
    }

    /// Continues the last conversation with one typed line, or starts a new one
    /// when Rafu knows none.
    private static func resume(
        _ start: Start, program: ChatProgram, check: ResumeCheck
    ) async {
        var start = start
        let agentResumes = CanvasAgentResumes.current
        let session = start.session
        let plan = await agentResumes.plan(
            at: CanvasAgentProfilePlace(board: start.board, card: start.card, session: session),
            program: program, request: start.request,
            folderIsUsable: { session.workspaceTerminalFolder($0) != nil },
            startFolder: { [start] pointer in
                guard let groupID = start.groupID else { return nil }
                // A new terminal starts in the folder of the conversation.
                return session.terminal.terminalGroup(groupID) == nil
                    ? pointer.folder : session.nextTerminalStartFolder(groupID)
            })
        let line: String
        var folder = TerminalWorkspaceRelativePath.root
        var pointer: ChatResumePointer?
        switch plan {
        case .blocked(let reason):
            start.isResume = true
            return start.fail(reason.text)
        case .newConversation: line = start.line
        case .resume(let last, let resumeLine):
            line = resumeLine
            folder = session.workspaceTerminalFolder(last.folder) ?? .root
            pointer = last
            start.isResume = true
        }
        defer { if let pointer { agentResumes.release(pointer) } }

        // The user can do something else during the checks.
        guard let groupID = start.groupID else { return }
        let isTyped: Bool
        switch runState(groupID, session) {
        case .running, .cannotStart: return
        case .noTerminal: isTyped = startInNewTerminal(start, line: line, folder: folder)
        case .stopped: isTyped = await startInOldTerminal(start, line: line)
        }
        guard isTyped, pointer != nil else { return }
        // A Codex conversation keeps its access, so the new terminal row must
        // show it too. The bypass option never goes on a resume line.
        if start.cli == .codex, start.node?.fullAccess == true, let groupID = start.groupID {
            CanvasFullAccessTerminals.shared.insert(groupID)
        }
        guard await !staysInFront(start, line: line, check: check) else { return }
        // Never typed later, when the user does something else in this shell.
        start.board.pendingTerminalLines[start.card]?.removeAll { $0.text == line }
        if start.board.pendingTerminalLines[start.card]?.isEmpty == true {
            start.board.pendingTerminalLines[start.card] = nil
        }
        start.fail(CanvasAgentResumePlan.failed)
    }

    /// Waits for the typed line, then for the program, then looks that it stays.
    /// True also when the node is gone: then there is nothing to tell.
    private static func staysInFront(_ start: Start, line: String, check: ResumeCheck) async
        -> Bool
    {
        func controller() -> WorkspaceTerminalController? {
            ChatSendQueue.controller(of: start.card, on: start.board, session: start.session)
        }
        var typing = CanvasTerminalStarter.drainSteps
        while typing > 0,
            start.board.pendingTerminalLines[start.card]?.contains(where: { $0.text == line })
                == true
        {
            typing -= 1
            await check.step()
        }
        var stays = 0
        for _ in 0..<(agentSteps + staySteps) {
            guard start.node != nil, start.session.canvas.boards[start.board.id] != nil else {
                return true
            }
            // Somebody stopped the terminal during the start.
            if start.groupID.map({ start.session.terminal.terminalGroup($0) == nil }) == true {
                return true
            }
            stays = controller().map { check.isInFront($0, start.cli) } == true ? stays + 1 : 0
            if stays >= staySteps { return true }
            await check.step()
        }
        return false
    }

    private static func isInFront(_ controller: WorkspaceTerminalController, _ cli: ConductorCLIID)
        -> Bool
    {
        guard controller.hasLiveProcess, controller.agentIdentity.foreground != .shell else {
            return false
        }
        if controller.observedAgentProvider == cli { return true }
        // Codex runs behind Rafu's launcher, which is then the process in front.
        if cli == .codex, controller.agentIdentity.foreground == .other { return true }
        return CanvasLiveBridge.shared.connectedProvider(controllerID: controller.id)
            .flatMap(CanvasAgentStartLine.cli(forAgent:)) == cli
    }

    /// A start of this program that still waits from an earlier try, without an
    /// instruction. A second line would be typed into the running agent.
    private static func dropStaleLines(
        _ stale: [String], program: ChatProgram?, card: CanvasCardID, board: CanvasBoardState
    ) {
        board.dropExpiredTerminalLines(now: Date())
        let kept = board.pendingTerminalLines[card]?.filter { line in
            !stale.contains(line.text)
                && program.map { CanvasAgentResumePlan.isResumeLine(line.text, of: $0) } != true
        }
        board.pendingTerminalLines[card] = kept?.isEmpty == false ? kept : nil
    }

    /// True when a start of this program with an instruction waits.
    private static func isQueued(
        _ line: String, for card: CanvasCardID, on board: CanvasBoardState
    ) -> Bool {
        board.pendingTerminalLines[card]?.contains { $0.text.hasPrefix(line + " ") } ?? false
    }

    /// True when a start with an instruction waits, so `line` is not needed.
    /// It has its own model, so the choice of the user stays for the next start.
    private static func isReplaced(_ line: String, _ start: Start) -> Bool {
        isQueued(start.isResume ? line : start.plain, for: start.card, on: start.board)
    }

    /// True when the terminal has the line.
    private static func startInOldTerminal(_ start: Start, line: String) async -> Bool {
        guard let card = start.node, let groupID = start.groupID else { return false }
        let isReplaced = isReplaced(line, start)
        do {
            let report = try await CanvasTerminalStarter.start(
                card: card, groupID: groupID,
                line: isReplaced ? nil : line,
                board: start.board, session: start.session,
                lineStartsAntigravity: CanvasAgentStartLine.startsAntigravity(start.cli),
                reveals: start.reveals,
                onGiveUp: { start.fail(ChatAgentStarter.giveUpReason) })
            if report.running, !report.queueFull {
                if !isReplaced { start.choiceIsUsed() }
                return true
            }
        } catch {}
        start.fail(startFailed)
        return false
    }

    /// True when the new terminal has the line.
    private static func startInNewTerminal(
        _ start: Start, line: String, folder: TerminalWorkspaceRelativePath = .root
    ) -> Bool {
        let (board, session) = (start.board, start.session)
        guard let card = start.node, let oldGroupID = start.groupID else { return false }
        session.startTerminalHere(
            card.id, on: board.id, startingIn: folder, reveals: start.reveals)
        guard let groupID = start.groupID, groupID != oldGroupID else {
            start.fail(startFailed)
            return false
        }
        // The new terminal gave the card its own title.
        ChatAgentStarter.setTitle(card.title, of: card.id, on: board)
        let isReplaced = isReplaced(line, start)
        guard
            isReplaced
                || board.queueTerminalLine(
                    line, for: card.id,
                    startsAntigravity: CanvasAgentStartLine.startsAntigravity(start.cli))
        else {
            start.fail(startFailed)
            return false
        }
        if !isReplaced { start.choiceIsUsed() }
        CanvasTerminalStarter.startDrain(card.id, groupID, board, session) {
            start.fail(ChatAgentStarter.giveUpReason)
        }
        return true
    }
}
