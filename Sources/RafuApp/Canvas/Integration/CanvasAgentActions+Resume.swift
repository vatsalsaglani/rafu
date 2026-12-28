import Foundation
import RafuCore

/// `agents_resume`, `terminal_start` for a node that had an agent, and the
/// sentence that a tool gives when an agent is stopped. A caller gives node ids
/// and words from a fixed list; the line that Rafu types comes from
/// `ChatAgentActions`.
extension CanvasAgentActions {
    static let fullAccessResumeReason =
        "This conversation has Full access. Only the user can resume it: ask the user to select Resume on its card."
    static let shellOnlyReason =
        "Its terminal is open and no agent runs in it. If the user wants a new conversation there, call terminal_start with start new_conversation."
    static let noAgentReason =
        "Rafu knows no agent in this node. For its shell call terminal_start."

    struct ResumeItem {
        let card: CanvasCard
        /// Nil for a node that never had an agent.
        let agent: ChatAgentEntry?
        let state: CanvasAgentResumeRow.State
        var reason: String?
        /// This call starts it. False for one that starts already.
        var starts = false
    }

    // MARK: agents_resume

    /// Fills the names for the question and keeps the call to these agents, so
    /// that a late answer starts nothing that the question did not name. True
    /// when there is nothing to start and no link to change: then Rafu does not
    /// ask. It does nothing for another tool.
    static func prepareResume(_ call: inout CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> Bool
    {
        guard call.tool == .agentsResume else { return false }
        call.agentLines = nil
        call.startIDs = nil
        for id in call.nodeIDs ?? [] { _ = try findCard(id, in: caller.board) }
        let items = await resumeItems(call, caller: caller)
        let starts = items.filter(\.starts)
        call.nodeIDs = items.map(\.card.id.rawValue.uuidString)
        call.startIDs = starts.map(\.card.id.rawValue.uuidString)
        call.agentLines = agentLines(starts)
        return starts.isEmpty
            && !items.contains { item in
                resumeLinks(of: item, call: call, caller: caller).contains {
                    CanvasLiveBridge.shared.linkState(of: $0, in: caller.board).kind != .live
                }
            }
    }

    /// Four agents on a line: "Agents: Mahjong (Codex), Docs (Grok Build)".
    private static func agentLines(_ items: [ResumeItem]) -> [String] {
        let names = items.compactMap { item in
            item.agent.map {
                "\(CanvasAgentText.singleLine(item.card.title, limit: 36)) (\(ChatAgentActions.program($0).displayName)\(item.state == .newConversation ? ", new conversation" : ""))"
            }
        }
        return stride(from: 0, to: names.count, by: 4).map {
            ($0 == 0 ? "Agents: " : "")
                + names[$0..<min($0 + 4, names.count)].joined(separator: ", ")
        }
    }

    static func agentsResume(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async
        -> CanvasBridgeResponse
    {
        let (board, session) = (caller.board, caller.session)
        // Nil only for a call that did not go through `prepareResume`.
        let allowed = call.startIDs.map(Set.init)
        let items = await resumeItems(call, caller: caller).filter {
            !$0.starts || allowed?.contains($0.card.id.rawValue.uuidString) != false
        }
        CanvasResumeAllAgents.shared.enqueue(
            items.filter(\.starts).compactMap(\.agent), on: board, session: session,
            pace: resumePace, mayStart: { [weak board] in board?.agentControlMode != .off })

        var result = CanvasAgentToolResult()
        result.agents = items.map { item in
            for edge in resumeLinks(of: item, call: call, caller: caller)
            where CanvasLiveBridge.shared.linkState(of: edge, in: board).kind != .live {
                CanvasLiveBridge.shared.resume(edge.id, in: board, cause: .agentTool)
            }
            return CanvasAgentResumeRow(
                nodeID: item.card.id.rawValue.uuidString,
                title: CanvasAgentText.singleLine(item.card.title, limit: 120),
                agent: item.agent.map {
                    CanvasAgentStartLine.agentName(ChatAgentActions.program($0))
                },
                state: item.state, reason: item.reason, link: linkWord(item, caller: caller))
        }
        result.message = resumeMessage(items)
        return .init(toolResult: result.bounded(maximumBytes: resultBytes))
    }

    /// The step between two starts of a tool call. A test makes it short.
    @TaskLocal static var resumeStep: (@MainActor @Sendable () async -> Void)?

    private static var resumePace: CanvasResumeAllAgents.Pace {
        resumeStep.map { CanvasResumeAllAgents.Pace(step: $0) } ?? .init()
    }

    static func resumeMessage(_ items: [ResumeItem]) -> String {
        let starting = items.count { $0.state == .resuming || $0.state == .newConversation }
        let skipped = items.count { $0.state == .skipped }
        guard !items.isEmpty else { return "This Ensemble has no other agent." }
        var text: String
        if starting > 0 {
            text =
                "Rafu is starting \(starting) \(starting == 1 ? "agent" : "agents"), one after the other. An agent needs some seconds to connect. End your turn or continue with other work, then read list_connections; do not sleep or poll. A link with live_when_connected turns Live by itself. If a resume fails, the card of the agent shows the reason."
        } else {
            text = "No agent was started."
        }
        if skipped > 0 {
            text +=
                " \(skipped) \(skipped == 1 ? "node was" : "nodes were") skipped: read the reason in the row."
        }
        return text
    }

    private static func resumeItems(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async
        -> [ResumeItem]
    {
        let (board, session) = (caller.board, caller.session)
        let directory = ChatBoardAgentDirectory()
        let named = call.nodeIDs.map { Set($0.map { $0.uppercased() }) }
        let cards = board.cards.filter { card in
            if let named { return named.contains(card.id.rawValue.uuidString) }
            return card.id != caller.card.id
                && directory.agent(card, on: board, session: session) != nil
        }
        .sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }
        var items: [ResumeItem] = []
        for card in cards {
            // Which conversation the start continues.
            if let agent = directory.agent(card, on: board, session: session) {
                await ChatAgentActions.prepareStart(agent, on: board)
            }
            // The board can change during the look.
            guard let card = board.cards.first(where: { $0.id == card.id }) else { continue }
            items.append(
                resumeItem(
                    card, directory.agent(card, on: board, session: session), on: board))
        }
        return items
    }

    private static func resumeItem(
        _ card: CanvasCard, _ agent: ChatAgentEntry?, on board: CanvasBoardState
    ) -> ResumeItem {
        func item(
            _ state: CanvasAgentResumeRow.State, _ reason: String? = nil, starts: Bool = false
        ) -> ResumeItem {
            ResumeItem(card: card, agent: agent, state: state, reason: reason, starts: starts)
        }
        guard let agent else { return item(.skipped, noAgentReason) }
        let isResume = ChatAgentActions.resumesLast(agent, on: board)
        if ChatStartRecords.shared.isStarting(card.id) || agent.isStarting
            || CanvasResumeAllAgents.shared.isWaiting(card.id, on: board.id)
        {
            return item(isResume ? .resuming : .newConversation)
        }
        if agent.runState == .running {
            return agent.isAgentSeen ? item(.running) : item(.skipped, shellOnlyReason)
        }
        guard ChatAgentActions.canStart(agent) else {
            return item(.skipped, ChatAgentActions.cannotStart(agent))
        }
        if CanvasResumeAllAgents.needsUser(agent, on: board) {
            return item(.skipped, fullAccessResumeReason)
        }
        return item(isResume ? .resuming : .newConversation, starts: true)
    }

    // MARK: Links

    /// The message links of the caller to an agent that runs or starts. Voice
    /// has no node, so it has no links.
    private static func resumeLinks(
        of item: ResumeItem, call: CanvasAgentToolCall, caller: CanvasAgentCaller
    ) -> [CanvasConnection] {
        guard call.links != false, item.state != .skipped else { return [] }
        return messageLinks(caller.card.id, item.card.id, on: caller.board)
    }

    private static func messageLinks(
        _ a: CanvasCardID, _ b: CanvasCardID, on board: CanvasBoardState
    ) -> [CanvasConnection] {
        board.connections.filter {
            $0.isMessageLink && (($0.from == a && $0.to == b) || ($0.from == b && $0.to == a))
        }
    }

    private static func linkWord(_ item: ResumeItem, caller: CanvasAgentCaller) -> String {
        guard
            let edge = messageLinks(caller.card.id, item.card.id, on: caller.board).first
        else { return "none" }
        let state = CanvasLiveBridge.shared.linkState(of: edge, in: caller.board)
        if case .disconnected = state,
            item.state == .resuming || item.state == .newConversation
        {
            return "live_when_connected"
        }
        return state.word.lowercased()
    }

    // MARK: terminal_start

    /// Starts the agent of the node. Nil when the call is only for a shell:
    /// `start` says so, the node had no agent, its terminal runs, or lines wait
    /// for the shell.
    static func startAgent(
        _ card: CanvasCard, _ choice: CanvasAgentTerminalStart, caller: CanvasAgentCaller
    ) async -> CanvasBridgeResponse? {
        let (board, session) = (caller.board, caller.session)
        func agent() -> ChatAgentEntry? {
            ChatBoardAgentDirectory().agent(card, on: board, session: session)
        }
        guard choice != .shell, let known = agent(),
            board.pendingTerminalLineCount(for: card.id) == 0,
            ChatAgentActions.offersStart(known)
                || choice == .newConversation
                    && ChatAgentActions.canStartNew(known, on: board, session: session)
        else { return nil }
        if choice == .resume, CanvasResumeAllAgents.needsUser(known, on: board) {
            return .init(
                error: fullAccessResumeReason
                    + " Or call terminal_start with start new_conversation, if the user wants that."
            )
        }
        await ChatAgentActions.prepareStart(known, on: board)
        guard let agent = agent() else { return .init(error: ChatAgentActions.startFailed) }
        let resumes = choice == .resume && ChatAgentActions.resumesLast(agent, on: board)
        let isStarting =
            ChatStartRecords.shared.isStarting(card.id)
            || CanvasResumeAllAgents.shared.isWaiting(card.id, on: board.id)
        guard
            isStarting
                || ChatAgentActions.start(
                    agent, on: board, session: session,
                    mode: choice == .newConversation ? .newConversation : .resume)
        else { return .init(error: ChatAgentActions.cannotStart(agent)) }
        var result = CanvasAgentToolResult(
            message: agentStartMessage(
                ChatAgentActions.program(agent).displayName, title: card.title, choice: choice,
                resumes: resumes))
        result.nodeID = card.id.rawValue.uuidString
        result.state = "starting"
        return .init(toolResult: result)
    }

    static func agentStartMessage(
        _ program: String, title: String, choice: CanvasAgentTerminalStart, resumes: Bool
    ) -> String {
        let how =
            resumes
            ? "resuming \(program) in \"\(title)\" with its last conversation"
            : "starting \(program) in \"\(title)\" with a new conversation"
                + (choice == .resume ? " (Rafu knows no earlier one)" : "")
        return
            "Rafu is \(how). The agent needs a few seconds to connect: wait until list_connections shows it connected, then call send_message."
            + (resumes ? " If the resume fails, the card shows the reason." : "")
    }

    /// A new shell in a node whose terminal is gone, as after Rafu restarts.
    /// The card keeps its title.
    static func openShell(_ card: CanvasCard, caller: CanvasAgentCaller) throws -> CanvasCard {
        guard case .terminal(let group) = card.content,
            caller.session.terminal.terminalGroup(group) == nil
        else { return card }
        caller.session.startTerminalHere(card.id, on: caller.board.id)
        ChatAgentStarter.setTitle(card.title, of: card.id, on: caller.board)
        return try findCard(card.id.rawValue.uuidString, in: caller.board)
    }

    // MARK: The next call for a stopped agent

    /// One sentence for each of these terminals that does not run, with the
    /// call that starts it. Empty when all run. `own` is the node of the caller:
    /// then `agents_resume` also sets the link Live.
    static func startHint(
        _ cards: [CanvasCard], on board: CanvasBoardState, session: WorkspaceSession,
        own: CanvasCardID? = nil, agentsOnly: Bool = false
    ) -> String {
        cards.compactMap { card in
            guard case .terminal(let group) = card.content,
                session.terminal.terminalGroup(group)?.panes.first?.status != .live
            else { return nil }
            let id = card.id.rawValue.uuidString
            let title = CanvasAgentText.singleLine(card.title, limit: 40)
            guard
                let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session)
            else {
                guard !agentsOnly else { return nil }
                return
                    " \"\(title)\" (node_id \(id)) is not running. Call terminal_start with that node_id."
            }
            if CanvasResumeAllAgents.needsUser(agent, on: board) {
                return " \"\(title)\" is stopped. \(fullAccessResumeReason)"
            }
            let link =
                own.map { !messageLinks($0, card.id, on: board).isEmpty } == true
                ? "it starts the agent again and sets your link to it live"
                : "a live link works by itself when the two agents are connected"
            return
                " The agent of \"\(title)\" is stopped. Call agents_resume with node_ids [\"\(id)\"]; \(link)."
        }
        .joined()
    }

    /// The short form for a row of `list_connections`. Nil when nothing is to do.
    static func nextCall(
        for card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession
    ) -> String? {
        guard let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session),
            ChatAgentActions.offersStart(agent)
        else { return nil }
        return CanvasResumeAllAgents.needsUser(agent, on: board)
            ? "Its agent is stopped. Only the user can resume it on its card (Full access)."
            : "Its agent is stopped. Call agents_resume with node_ids [\"\(card.id.rawValue.uuidString)\"]."
    }

    static func startHint(
        for edge: CanvasConnection, on board: CanvasBoardState, session: WorkspaceSession,
        own: CanvasCardID?
    ) -> String {
        startHint(
            board.cards.filter { $0.id == edge.from || $0.id == edge.to }, on: board,
            session: session, own: own)
    }
}
