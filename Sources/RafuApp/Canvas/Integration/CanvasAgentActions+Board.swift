import AppKit
import Foundation
import RafuCore

/// Why a call cannot run, in the words that the agent gets.
nonisolated struct CanvasAgentRefusal: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The tools that act on the whole Ensemble: `agents_stop`, `ensemble_edit`,
/// `ensemble_show`, `link_set_state` with `all`, and `node_remove`.
extension CanvasAgentActions {
    // MARK: Before the question

    /// Checks the call, and fills the names and the ids for the question, so that
    /// a late answer changes only what the question named. True when there is
    /// nothing to do: then Rafu does not ask. It does nothing for another tool.
    static func prepareBoardChange(_ call: inout CanvasAgentToolCall, caller: CanvasAgentCaller)
        throws -> Bool
    {
        let board = caller.board
        switch call.tool {
        case .agentsStop:
            let items = try stopItems(call, caller: caller).filter(\.canStop)
            call.namedIDs = items.map(\.card.id.rawValue.uuidString)
            call.nameLines = nameLines(items.map(\.name), prefix: "Agents: ")
            return items.isEmpty
        case .nodeRemove:
            let cards = try removedCards(call, caller: caller)
            call.namedIDs = cards.map(\.id.rawValue.uuidString)
            call.nameLines = nameLines(
                cards.map {
                    "\(CanvasAgentText.singleLine($0.title, limit: 36)) (\(CanvasAgentKinds.kind(of: $0.content)))"
                }, prefix: cards.count == 1 ? "Node: " : "Nodes: ")
            return false
        case .linkSetState where call.all == true:
            let links = board.connections.filter(\.isMessageLink)
            guard !links.isEmpty else {
                throw CanvasAgentRefusal(message: "This Ensemble has no message link.")
            }
            let wanted: CanvasLinkState.Kind = call.state == "live" ? .live : .paused
            let changed = links.filter {
                CanvasLiveBridge.shared.linkState(of: $0, in: board).kind != wanted
            }
            call.namedIDs = changed.map(\.id.uuidString)
            let titles = Dictionary(board.cards.map { ($0.id, $0.title) }) { first, _ in first }
            var names = changed.prefix(16).map { link in
                [link.from, link.to].map {
                    CanvasAgentText.singleLine(titles[$0] ?? "?", limit: 24)
                }.joined(separator: " – ")
            }
            if changed.count > names.count { names.append("\(changed.count - names.count) more") }
            call.nameLines = nameLines(names, prefix: "Links: ")
            return changed.isEmpty
        case .edgeCreate where call.linksAndSends:
            // The message goes from the caller, so the link does too.
            guard call.from == caller.card.id.rawValue.uuidString, call.kind == "message" else {
                throw CanvasAgentToolError.invalidArgument("from")
            }
            let to = try findCard(call.to, in: board)
            call.nameLines = nameLines(
                [caller.agentName, caller.bridge.agentName(of: to, in: caller.session)],
                prefix: "Agents: ")
            return false
        case .ensembleEdit:
            guard call.action == CanvasAgentEnsembleAction.undo.rawValue else { return false }
            let last = try ownLastChange(caller)
            call.namedIDs = [last.author.callID.uuidString]
            call.nameLines = ["Undo: \(last.author.action)"]
            return false
        case .agentRead:
            let card = try findCard(call.nodeID, in: board)
            guard card.id != caller.card.id else {
                throw CanvasAgentRefusal(message: ownReplyMessage)
            }
            call.nameLines = ["Agent: \(CanvasAgentText.singleLine(card.title, limit: 60))"]
            return false
        case .nodeCreate where call.kind == "web":
            guard let url = call.url,
                let outside = try CanvasAgentWebAddress.outside(url)
            else { return false }
            call.url = outside.address
            call.outsideAddress = outside.address
            return false
        default: return false
        }
    }

    /// Four names on a line: "Agents: Mahjong (Codex), Docs (Grok Build)".
    static func nameLines(_ names: [String], prefix: String) -> [String] {
        stride(from: 0, to: names.count, by: 4).map {
            ($0 == 0 ? prefix : "")
                + names[$0..<min($0 + 4, names.count)].joined(separator: ", ")
        }
    }

    // MARK: agents_stop

    static let ownStopMessage =
        "You cannot stop your own terminal. The user can select Stop Agent in the menu of this agent."

    private struct StopItem {
        enum State { case running, waiting, starting, stopped }

        let card: CanvasCard
        let group: TerminalGroupID
        /// Nil for a plain terminal.
        let agent: ChatAgentEntry?
        let state: State
        /// Only the user can resume this conversation.
        let needsUser: Bool

        var canStop: Bool { state == .running || state == .waiting }
        var title: String { "\"\(CanvasAgentText.singleLine(card.title, limit: 40))\"" }
        var name: String {
            let kind = agent.map { ChatAgentActions.program($0).displayName } ?? "terminal"
            let access = needsUser ? ", Full access: only you can resume it" : ""
            return "\(CanvasAgentText.singleLine(card.title, limit: 36)) (\(kind)\(access))"
        }
    }

    private static func stopItems(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> [StopItem]
    {
        let (board, session) = (caller.board, caller.session)
        var cards = board.cards.filter { $0.id != caller.card.id }
        if let ids = call.nodeIDs {
            let named = try ids.map { try findCard($0, in: board) }
            guard !named.contains(where: { $0.id == caller.card.id }) else {
                throw CanvasAgentRefusal(message: ownStopMessage)
            }
            guard named.allSatisfy({ if case .terminal = $0.content { true } else { false } })
            else {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: "node_ids", reason: "each one must be a terminal node")
            }
            cards = cards.filter { card in named.contains { $0.id == card.id } }
        }
        return cards.compactMap { card in
            guard case .terminal(let group) = card.content else { return nil }
            let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session)
            let pane = session.terminal.terminalGroup(group)?.panes.first
            let state: StopItem.State =
                if CanvasResumeAllAgents.shared.isWaiting(card.id, on: board.id) {
                    .waiting
                } else if pane?.status == .live {
                    .running
                } else if ChatStartRecords.shared.isStarting(card.id) {
                    .starting
                } else {
                    .stopped
                }
            let item = StopItem(
                card: card, group: group, agent: agent, state: state,
                needsUser: agent.map { CanvasResumeAllAgents.needsUser($0, on: board) } ?? false)
            guard call.nodeIDs == nil else { return item }
            // `all` is each agent that runs, and no plain shell of the user.
            let runs =
                state != .running || agent?.isAgentSeen == true || agent?.isStarting == true
                || pane?.sessionID.flatMap {
                    CanvasLiveBridge.shared.connectedProvider(controllerID: $0)
                } != nil
            return agent != nil && runs && state != .stopped ? item : nil
        }
    }

    static func agentsStop(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async throws
        -> CanvasBridgeResponse
    {
        let (board, session) = (caller.board, caller.session)
        // Nil only for a call that did not go through `prepareBoardChange`.
        let allowed = Set(call.namedIDs ?? [])
        var stopped: [StopItem] = []
        var failed: [StopItem] = []
        let items = try stopItems(call, caller: caller)
        for item in items
        where item.canStop && allowed.contains(item.card.id.rawValue.uuidString) {
            // So that a resume finds the conversation of an agent that just started.
            await CanvasAgentResumes.current.rememberNow(item.card, on: board, session: session)
            CanvasResumeAllAgents.shared.cancel(item.card.id, on: board.id)
            board.pendingTerminalLines[item.card.id] = nil
            do {
                try session.closeTerminalGroupWithoutConfirmation(item.group)
            } catch {
                failed.append(item)
                continue
            }
            if session.terminal.terminalGroup(item.group) == nil {
                stopped.append(item)
            } else {
                failed.append(item)
            }
        }
        return ok(
            stopMessage(
                stopped: stopped, failed: failed,
                starting: items.filter { $0.state == .starting },
                idle: call.nodeIDs == nil ? [] : items.filter { $0.state == .stopped },
                isAll: call.all == true && caller.provider != CanvasAgentCaller.voiceProvider))
    }

    private static func stopMessage(
        stopped: [StopItem], failed: [StopItem], starting: [StopItem], idle: [StopItem],
        isAll: Bool
    ) -> String {
        func titles(_ items: [StopItem]) -> String {
            items.map(\.title).joined(separator: ", ")
        }
        var parts: [String] = []
        if stopped.isEmpty {
            parts.append("No agent was stopped.")
        } else {
            let isAgents = stopped.allSatisfy { $0.agent != nil }
            let noun = isAgents ? "agent" : "terminal"
            parts.append(
                "Stopped \(stopped.count) \(noun)\(stopped.count == 1 ? "" : "s"): \(titles(stopped))."
            )
            parts.append("The nodes and their conversations stay.")
            if stopped.contains(where: { $0.agent != nil && !$0.needsUser }) {
                parts.append(
                    "To continue, call agents_resume with their node_ids; for a new conversation, terminal_start with start new_conversation."
                )
            }
        }
        let held = stopped.filter(\.needsUser)
        if !held.isEmpty {
            parts.append("Only the user can resume \(titles(held)) (Full access).")
        }
        if !starting.isEmpty {
            parts.append(
                "\(titles(starting)) is still starting. Call agents_stop again in a few seconds.")
        }
        if !idle.isEmpty {
            parts.append("\(titles(idle)) is not running. Nothing was stopped there.")
        }
        if !failed.isEmpty {
            parts.append("Rafu could not stop \(titles(failed)). Call agents_stop again.")
        }
        if isAll { parts.append("Your own terminal was not stopped.") }
        return parts.joined(separator: " ")
    }

    // MARK: node_remove

    static let ownRemoveMessage = "You cannot remove your own node."

    private static func removedCards(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> [CanvasCard]
    {
        let ids = Set((call.nodeIDs ?? [call.nodeID].compactMap(\.self)).map { $0.uppercased() })
        let cards = try ids.map { try findCard($0, in: caller.board) }
        guard !cards.contains(where: { $0.id == caller.card.id }) else {
            throw CanvasAgentRefusal(message: ownRemoveMessage)
        }
        // The order of the board.
        return caller.board.cards.filter { card in cards.contains { $0.id == card.id } }
    }

    static func nodeRemove(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        let cards = try removedCards(call, caller: caller)
        // Agent control (Allow, or the user's approval) already covered this
        // call, so a running process stops with no second question.
        try caller.session.removeCanvasCardsForAgent(board.id, cardIDs: Set(cards.map(\.id)))
        let hadTerminal = cards.contains { if case .terminal = $0.content { true } else { false } }
        let names = cards.map { "\"\(CanvasAgentText.singleLine($0.title, limit: 40))\"" }
        let lead =
            cards.count == 1
            ? "\(hadTerminal ? "Stopped and removed" : "Removed") \(names[0]) and its links."
            : "Removed \(cards.count) nodes and their links: \(names.joined(separator: ", "))."
        return ok(
            lead + " \(undoAdvice)"
                + (hadTerminal ? " The process of a terminal does not come back." : ""),
            node: cards.count == 1 ? cards[0].id : nil)
    }

    static let undoAdvice = "To restore, call ensemble_edit with action undo now."

    // MARK: link_set_state for all

    static func setAllLinks(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        -> CanvasBridgeResponse
    {
        let (board, bridge) = (caller.board, CanvasLiveBridge.shared)
        let allowed = Set(call.namedIDs ?? [])
        for link in board.connections
        where link.isMessageLink && allowed.contains(link.id.uuidString) {
            if call.state == "live" {
                bridge.resume(link.id, in: board, cause: .agentTool)
            } else {
                bridge.pause(link.id, in: board, cause: .agentTool)
            }
        }
        let links = board.connections.filter(\.isMessageLink)
        let states = bridge.linkStates(in: board)
        func count(_ kind: CanvasLinkState.Kind) -> Int {
            links.count { (states[$0.id]?.kind ?? .paused) == kind }
        }
        let parts: [(Int, String)] = [
            (count(.live), "live"), (count(.paused), "paused"),
            (count(.disconnected), "disconnected"), (count(.failed), "failed"),
        ]
        var message = parts.filter { $0.0 > 0 }.map {
            "\($0.0) \($0.0 == 1 ? "link is" : "links are") \($0.1)."
        }.joined(separator: " ")
        if call.state == "live" {
            let ends = Set(
                links.filter { states[$0.id]?.kind == .disconnected }.flatMap { [$0.from, $0.to] })
            message += startHint(
                board.cards.filter { ends.contains($0.id) && $0.id != caller.card.id }, on: board,
                session: caller.session, own: caller.card.id, agentsOnly: true)
        }
        return ok(message)
    }

    // MARK: ensemble_edit

    static let notYourChangeMessage =
        "The last change on this Ensemble is not yours. Rafu did not undo it. Reverse your own change with node_update, note_write or node_remove."

    private static func ownLastChange(_ caller: CanvasAgentCaller) throws
        -> (author: CanvasEditAuthor, note: CanvasAgentNoteChange?)
    {
        guard let last = caller.board.lastAgentChange,
            last.author.controllerID == caller.controllerID
        else { throw CanvasAgentRefusal(message: notYourChangeMessage) }
        return last
    }

    static func ensembleEdit(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        switch call.action.flatMap(CanvasAgentEnsembleAction.init(rawValue:)) {
        case .tidyUp:
            let before = board.cards
            // A new zoom could take the keyboard from a card where the user types.
            try board.arrange(fits: !board.contentIsActive)
            if let typing = keyboardCard(board), !isInView(typing, board) {
                board.revealCard(typing)
            }
            return ok(
                board.cards == before
                    ? "The Ensemble is tidy. Nothing moved."
                    : "Tidied the Ensemble. This is one Undo step.")
        case .rename:
            guard let title = call.title else {
                throw CanvasAgentToolError.missingArgument("title")
            }
            try board.edit { $0.title = title }
            return ok("The Ensemble is now \"\(title)\".")
        case .undo:
            return try undoOwnChange(call, caller: caller)
        case nil:
            throw CanvasAgentToolError.missingArgument("action")
        }
    }

    private static func undoOwnChange(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        let last = try ownLastChange(caller)
        // A late answer takes back only the change that the question named.
        guard call.namedIDs == [last.author.callID.uuidString] else {
            throw CanvasAgentRefusal(message: notYourChangeMessage)
        }
        func buffer(_ id: CanvasCardID) -> CanvasNoteBuffer? {
            board.cards.first { $0.id == id }.flatMap {
                caller.session.canvasResources[board.id]?.note(for: $0)
            }
        }
        func userChanged(_ id: CanvasCardID) -> CanvasAgentRefusal {
            let title = board.cards.first { $0.id == id }?.title ?? "the note"
            return CanvasAgentRefusal(
                message:
                    "The user changed \"\(CanvasAgentText.singleLine(title, limit: 40))\" after you. Rafu did not undo it."
            )
        }
        let noteChanges = last.note.flatMap { buffer($0.card)?.agentChanges }
        if let note = last.note {
            guard let mark = noteChanges?.mark, mark.id == note.mark, mark.canUndo else {
                throw userChanged(note.card)
            }
        }
        switch board.undoAgentChange(last.author) {
        case .notTheirs: throw CanvasAgentRefusal(message: notYourChangeMessage)
        case .userChanged(let id): throw userChanged(id)
        case .startedTerminal(let id):
            throw CanvasAgentRefusal(
                message:
                    "Your last change started a terminal, and undo would lose it. Call agents_stop or node_remove with node_ids [\"\(id.rawValue.uuidString)\"]."
            )
        case .done(let texts):
            if last.note != nil {
                noteChanges?.undoMark()
                board.forgetAgentText()
            }
            for (id, text) in texts {
                guard let buffer = buffer(id) else { continue }
                _ = buffer.agentChanges.write(text, by: noteAgent(caller))
                buffer.agentChanges.clearMark()
            }
            return ok("Took back your last change: \(last.author.action).")
        }
    }

    // MARK: ensemble_show

    /// Tests give a store that is not the one of the app.
    @TaskLocal static var viewModesOverride: CanvasViewModeStore?
    static var viewModes: CanvasViewModeStore { viewModesOverride ?? .ensemble }

    static let hiddenTabMessage =
        "The Ensemble is not the selected tab, so Rafu did not change the user's view. Tell the user to select its tab."

    static func ensembleShow(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let (board, session) = (caller.board, caller.session)
        guard session.editorGroupShowingCanvas(board.id) != nil else { return ok(hiddenTabMessage) }
        let state = EnsembleChatViewStates.shared.state(for: board)
        let isChat = EnsembleViewSwitching.mode(for: board.id, in: viewModes) == .chat
        let place = call.place.flatMap(CanvasAgentShowPlace.init(rawValue:))
        let card = place == .panelClosed ? nil : try findCard(call.nodeID, in: board)
        let title = "\"\(CanvasAgentText.singleLine(card?.title ?? "", limit: 40))\""
        /// The other view replaces this one, and a field in it goes away.
        func change(to mode: CanvasViewMode, else advice: String) throws {
            guard (mode == .chat) != isChat else { return }
            guard !userTypes(on: board, session: session) else {
                throw CanvasAgentRefusal(
                    message:
                        "The user is typing, so Rafu did not change the view. \(advice)")
            }
            EnsembleViewSwitching.set(mode, for: board, in: viewModes)
        }
        switch (place, card) {
        case (.board, let card?):
            let wasChat = isChat
            try change(to: .board, else: "Use place panel, or tell the user where it is.")
            board.select([card.id])
            if wasChat {
                state.pendingReveal = card.id
            } else if let typing = keyboardCard(board) {
                // The zoom stays, and the card with the keyboard stays in view:
                // the board removes the view of a card that is outside.
                let viewport = board.viewport
                if typing != card.id { board.revealCard(card.id) }
                guard isInView(typing, board) else {
                    board.setViewport(viewport)
                    throw CanvasAgentRefusal(
                        message:
                            "The user is typing in another node, so Rafu did not move the board. \(title) is selected now. Tell the user where it is."
                    )
                }
            } else {
                board.zoomToCard(card.id)
            }
            return ok("Rafu shows \(title) on the board.", node: card.id)
        case (.chat, let card?):
            guard ChatBoardAgentDirectory().agent(card, on: board, session: session) != nil else {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: "node_id", reason: "it is not an agent; use place panel or board")
            }
            let screen = state.screen
            let agents = ChatBoardAgentDirectory().agents(on: board, session: session)
            guard screen.openAgent(in: agents)?.id != card.id else {
                try change(to: .chat, else: "Use place board.")
                state.panel.isFullSize = false
                return ok("Rafu shows \(title) in the chat.", node: card.id)
            }
            // The words would go to another agent.
            guard screen.isDraftEmpty, screen.attachments.isEmpty else {
                throw CanvasAgentRefusal(
                    message:
                        "The user has an unsent message in the chat, so Rafu did not open another agent. Use place panel or board."
                )
            }
            try change(to: .chat, else: "Use place board.")
            state.panel.isFullSize = false
            screen.open(card.id)
            return ok("Rafu shows \(title) in the chat.", node: card.id)
        case (.panel, let card?):
            let item = ChatPanelTabs.normalized(.card(card.id), cards: board.cards)
            guard ChatPanelFace.resolve(item, card: card) != .boardOnly else {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: "place", reason: "this node shows only on the board; use board")
            }
            try change(to: .chat, else: "Use place board.")
            if state.panel.item != item {
                try requireFreePanel(state, isChat: isChat, board: board)
                state.panel.isFullSize = false
                state.panel.item = item
            }
            return ok(
                "Rafu shows \(title) in the side panel of the chat.\(pageAdvice(card, session, board))",
                node: card.id)
        case (.panelClosed, _):
            guard state.panel.item != nil else { return ok("The side panel is closed.") }
            try requireFreePanel(state, isChat: isChat, board: board)
            state.panel.isFullSize = false
            state.panel.item = nil
            return ok("Rafu closed the side panel.")
        default: throw CanvasAgentToolError.missingArgument("node_id")
        }
    }

    /// A page loads only when the user asks for it.
    static func pageAdvice(
        _ card: CanvasCard, _ session: WorkspaceSession, _ board: CanvasBoardState
    ) -> String {
        guard case .web = card.content,
            session.canvasResources[board.id]?.web(for: card)?.phase ?? .unloaded == .unloaded
        else { return "" }
        return " \(pageLoadAdvice)"
    }

    static let pageLoadAdvice =
        "Tell the user to select Load on the page: Rafu loads a page only for the user."

    /// The card in the panel has the keyboard.
    private static func requireFreePanel(
        _ state: EnsembleChatViewState, isChat: Bool, board: CanvasBoardState
    ) throws {
        guard isChat, let shown = state.panel.item?.cardID, board.contentIsActive,
            board.focusedCardID == shown
        else { return }
        throw CanvasAgentRefusal(
            message:
                "The user is typing in the side panel, so Rafu did not change it. Try again later.")
    }

    /// True while a text field, a note or a terminal of this window has the
    /// keyboard. Tests replace the look at the window.
    private static func userTypes(on board: CanvasBoardState, session: WorkspaceSession) -> Bool {
        if board.contentIsActive || board.renamingCardID != nil || board.isFindPresented {
            return true
        }
        if let textHasKeysOverride { return textHasKeysOverride }
        return !CanvasEdgeDeleteKeyMonitor.Host.responderAllowsEdgeDelete(
            WorkspaceWindowRegistry.shared.firstResponder(of: session))
    }

    @TaskLocal static var textHasKeysOverride: Bool?

    private static func keyboardCard(_ board: CanvasBoardState) -> CanvasCardID? {
        board.renamingCardID ?? (board.contentIsActive ? board.focusedCardID : nil)
    }

    private static func isInView(_ id: CanvasCardID, _ board: CanvasBoardState) -> Bool {
        guard let card = board.cards.first(where: { $0.id == id }) else { return true }
        return CGRect(origin: .zero, size: board.visibleSize).intersects(
            CanvasConnectionDrag.screenRect(of: card, viewport: board.viewport))
    }

    // MARK: ensemble_describe

    /// What the user sees, and the nodes with the words of `query`.
    static func addView(
        to result: inout CanvasAgentToolResult, call: CanvasAgentToolCall?,
        caller: CanvasAgentCaller
    ) {
        let (board, session) = (caller.board, caller.session)
        if session.editorGroupShowingCanvas(board.id) == nil {
            result.view = "hidden"
        } else {
            let mode = EnsembleViewSwitching.mode(for: board.id, in: viewModes)
            result.view = mode.rawValue
            if mode == .chat {
                let state = EnsembleChatViewStates.shared.state(for: board)
                result.openAgent =
                    state.screen.openAgent(
                        in: ChatBoardAgentDirectory().agents(on: board, session: session))?
                    .id.rawValue.uuidString
                result.panel = state.panel.item.map { $0.cardID?.rawValue.uuidString ?? "links" }
            }
        }
        let words = (call?.query ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return }
        var matches: [String: String?] = [:]
        for card in board.cards {
            let texts = searchTexts(of: card, on: board)
            let all = texts.joined(separator: "\n")
            guard words.allSatisfy({ all.localizedStandardContains($0) }) else { continue }
            matches.updateValue(
                texts.dropFirst().lazy.compactMap { hit(words, in: $0) }.first,
                forKey: card.id.rawValue.uuidString)
        }
        result.nodes = result.nodes?.compactMap { node in
            guard let match = matches[node.id] else { return nil }
            var node = node
            node.match = match
            return node
        }
        result.edges = result.edges?.filter { matches[$0.from] != nil || matches[$0.to] != nil }
        let count = matches.count
        result.message =
            count == 0
            ? "No node has these words. Call ensemble_describe without query to see each node."
            : "\(count) of \(board.cards.count) nodes have these words."
    }

    /// The title is first. Only text that agents can read with other tools.
    private static func searchTexts(of card: CanvasCard, on board: CanvasBoardState) -> [String] {
        var texts = [card.title]
        switch card.content {
        case .note: texts.append((try? noteText(card, board: board)) ?? "")
        case .mermaid(let source): texts.append(source)
        case .file(let path), .image(let path): texts.append(path)
        case .web(let destination): texts.append(destination.sharedAddress)
        case .generatedView(let view): texts.append(view.specJSON)
        case .shape(let shape): texts.append(shape.label ?? "")
        case .text(let text): texts.append(text.text)
        case .serviceIcon(let icon): texts.append(icon.label)
        case .terminal, .stroke, .frame: break
        }
        return texts
    }

    private static func hit(_ words: [String], in text: String) -> String? {
        guard let range = words.lazy.compactMap({ text.localizedStandardRange(of: $0) }).first
        else { return nil }
        let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex)
        let end = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex)
        return CanvasAgentText.singleLine(
            String(text[(start ?? text.startIndex)..<(end ?? text.endIndex)]), limit: 160)
    }
}
