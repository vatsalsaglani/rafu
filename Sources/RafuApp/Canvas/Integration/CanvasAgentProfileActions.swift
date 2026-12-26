import Foundation
import RafuCore

extension CanvasAgentProfiles {
    /// Every profile as agent and name, for `ensemble_describe`.
    func profileSummaries() -> [CanvasAgentProfileSummary] {
        profiles.map { CanvasAgentProfileSummary(agent: $0.kind.rawValue, name: $0.name) }
    }

    /// The profile name an agent sees for a node: the account of the kind
    /// that runs there, else the first kind with a profile; `nil` for the
    /// default account.
    func agentNodeProfile(at place: CanvasAgentProfilePlace, runningKind: AgentProfileKind?)
        -> String?
    {
        if let runningKind { return agentName(account(at: place, kind: runningKind)) }
        for kind in AgentProfileKind.allCases {
            let account = account(at: place, kind: kind)
            if !account.isSame(as: .default) { return agentName(account) }
        }
        return nil
    }

    static let pendingResumeMessage =
        "The user changed the agent profile of this node. A resume would move the conversation to another account. Ask the user to select Restart Agent Now or keep the profile."

    /// True when the node's running agent got another account than the one
    /// its next start would get ("A → B at next start").
    func hasPendingChange(
        card: CanvasCard, agent: String, board: CanvasBoardState, session: WorkspaceSession
    ) -> Bool {
        guard let kind = AgentProfileKind(rawValue: agent) else { return false }
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        guard let used = profileInUse(at: place, kind: kind) else { return false }
        return used != resolution(at: place, kind: kind).profileID
    }

    /// The question lines for a start on another account: who starts what
    /// with which profile, which account the caller's node uses, and, when
    /// the status is known, a line for a profile that is signed out. The
    /// email shows only with the Settings switch on.
    func questionLines(_ plan: CanvasAgentProfileCreatePlan, caller: CanvasAgentCaller) async
        -> [String]
    {
        var target = accountWords(plan.target)
        var signedOut: String?
        if case .profile(let id) = plan.target, let profile = profile(id: id),
            let status = await status(profile)
        {
            if AgentProfileEmailPreference.isOn(), let email = status.email {
                target += " (\(email))"
            }
            if status.state == .signedOut || status.state == .expired {
                signedOut =
                    "\(profile.name): \(AgentProfileStatusPresentation.word(status.state)). The new agent will ask you to sign in."
            }
        }
        var lines = [
            "\(caller.agentName) wants to start \(plan.kind.displayName) with \(target).",
            "This node uses \(accountWords(plan.callerAccount)).",
        ]
        if let signedOut { lines.append(signedOut) }
        return lines
    }

    static let fullBoardNotice = "This Ensemble is full. Remove a card, then try again."

    /// The one entry point for a user action (the Agents pane, the Add
    /// palette, the menu bar, the command palette) that adds a terminal node
    /// to `board` and starts Claude Code or Codex (`kind`) with `profile` (`nil`: the default
    /// account). The node gets that choice as its own, so a board default
    /// never changes it. With `center` (board units) the node appears there;
    /// otherwise at the middle of the visible board. A full board shows a
    /// notice and starts nothing. `dropAt` (board units) is a drop instead:
    /// the node lands on the nearest free spot around it, with the set-down
    /// ring. Returns the new node.
    @discardableResult
    func addAgentNode(
        kind: AgentProfileKind, profile: AgentProfile?, board: CanvasBoardState,
        session: WorkspaceSession, center: CGPoint? = nil, dropAt: CGPoint? = nil
    ) -> CanvasCardID? {
        board.creationCenter = center
        guard let card = session.addCanvasStoppedTerminal(board.id, center: dropAt) else {
            board.creationCenter = nil
            board.showNotice(Self.fullBoardNotice)
            return nil
        }
        recordUserStart(kind.cli, card: card, board: board)
        assignments.setNodeChoice(
            profile.map { .profile($0.id) } ?? .default, board: board.id, card: card, kind: kind)
        _ = board.queueTerminalLine(kind.rawValue, for: card)
        session.startCanvasTerminalCard(card, on: board.id)
        return card
    }

    /// The entry point for a user action that starts a roster agent with no
    /// account choice (Antigravity, OpenCode, Cline and the others) on
    /// `board`: the same steps as `addAgentNode(kind:profile:...)` without a
    /// node account, and the line from `CanvasAgentStartLine`. Claude Code
    /// and Codex go to `addAgentNode(kind:profile: nil, ...)`, so they keep
    /// one rule. An `agy` line arms the `agy` folder-trust watch when it is
    /// typed, the same as an Agent Terminal start. Returns the new node.
    @discardableResult
    func addAgentNode(
        cli: ConductorCLIID, board: CanvasBoardState, session: WorkspaceSession,
        center: CGPoint? = nil, dropAt: CGPoint? = nil
    ) -> CanvasCardID? {
        if let kind = AgentsPanelModel.profileKind(for: cli) {
            return addAgentNode(
                kind: kind, profile: nil, board: board, session: session, center: center,
                dropAt: dropAt)
        }
        guard let line = CanvasAgentStartLine.line(cli) else { return nil }
        board.creationCenter = center
        guard let card = session.addCanvasStoppedTerminal(board.id, center: dropAt) else {
            board.creationCenter = nil
            board.showNotice(Self.fullBoardNotice)
            return nil
        }
        recordUserStart(cli, card: card, board: board)
        _ = board.queueTerminalLine(
            line, for: card, startsAntigravity: CanvasAgentStartLine.startsAntigravity(cli))
        session.startCanvasTerminalCard(card, on: board.id)
        return card
    }

    /// Records the user as the one who added the node, and gives the node the
    /// name of its program, so that its `@name` is not `@terminal`. Part of the
    /// add, so it makes no undo step of its own.
    private func recordUserStart(
        _ cli: ConductorCLIID, card: CanvasCardID, board: CanvasBoardState
    ) {
        board.refreshResources { document in
            guard let index = document.cards.firstIndex(where: { $0.id == card }) else { return }
            document.cards[index].startedBy = .user(cli)
            document.cards[index].title = cli.displayName
        }
        board.requestSave?()
    }

    /// Starts one catalogue entry; a disabled entry starts nothing.
    @discardableResult
    func addAgentNode(
        _ entry: CanvasAgentStartCatalog.Entry, board: CanvasBoardState,
        session: WorkspaceSession, center: CGPoint? = nil
    ) -> CanvasCardID? {
        guard entry.isEnabled else { return nil }
        guard let kind = entry.kind else {
            return addAgentNode(cli: entry.cli, board: board, session: session, center: center)
        }
        return addAgentNode(
            kind: kind, profile: entry.profile, board: board, session: session, center: center)
    }

    static let removedProfileNotice =
        "That profile is not in the list any more. Nothing started."

    /// A dropped Agents-pane row: the profile id must name a profile of
    /// `kind` in the list now. An unknown id shows a notice and starts
    /// nothing; it never falls back to the Default account.
    @discardableResult
    func dropAgentStart(
        kind: AgentProfileKind, profileID: UUID?, board: CanvasBoardState,
        session: WorkspaceSession, at boardPoint: CGPoint
    ) -> CanvasCardID? {
        var profile: AgentProfile?
        if let profileID {
            guard let found = self.profile(id: profileID), found.kind == kind else {
                board.showNotice(Self.removedProfileNotice)
                return nil
            }
            profile = found
        }
        return addAgentNode(
            kind: kind, profile: profile, board: board, session: session, dropAt: boardPoint)
    }
}

extension WorkspaceSession {
    /// An Agents-pane row dropped on a board at `point` (board view space).
    func dropAgentStartOnCanvas(
        kind: AgentProfileKind, profile: UUID?, boardID: CanvasID, at point: CGPoint
    ) -> Bool {
        guard let board = canvas.boards[boardID] else { return false }
        board.clearDropPreview()
        CanvasAgentProfiles.current.dropAgentStart(
            kind: kind, profileID: profile, board: board, session: self,
            at: CanvasBoardDropGeometry.boardPoint(point, viewport: board.viewport))
        return true
    }

    /// An Agents-pane row of an agent with no accounts dropped on a board at
    /// `point` (board view space).
    func dropAgentStartOnCanvas(cli: ConductorCLIID, boardID: CanvasID, at point: CGPoint)
        -> Bool
    {
        guard let board = canvas.boards[boardID] else { return false }
        board.clearDropPreview()
        CanvasAgentProfiles.current.addAgentNode(
            cli: cli, board: board, session: self,
            dropAt: CanvasBoardDropGeometry.boardPoint(point, viewport: board.viewport))
        return true
    }
}
