import Foundation
import RafuCore

/// What the feed needs to know about the terminal of an agent card. A change
/// of any value is a reason to look for the session again: the hooks give the
/// turn boundaries, and the output flag gives them without hooks.
nonisolated struct ChatTerminalSignal: Equatable, Sendable {
    var controllerID: UUID
    /// Rises when the terminal starts again.
    var generation = 0
    /// Nil when the terminal does not run.
    var shellProcessID: Int32?
    /// Nil when no agent runs, or when the chat cannot read its sessions.
    var program: ChatProgram?
    /// The session that the terminal shows: Claude Code's from the hooks, or the
    /// thread of the Codex bridge.
    var knownSessionID: String?
    /// Claude Code's session that runs below the shell of this terminal.
    var hookSessionID: String?
    /// The background conversation that Claude Code shows in its place.
    var shownSessionID: String?
    /// The state of the session that the terminal shows. Nil when no hook told it.
    var hookState: AgentSessionState?
    var isProducingOutput = false
    /// Claude Code's hooks are known to be absent.
    var hooksAreMissing = false

    var runsAgent: Bool { shellProcessID != nil && program != nil }

    /// The same agent still runs. When the shell is in front again, the agent
    /// ended: `program` is nil then.
    func isSameRun(as new: ChatTerminalSignal?) -> Bool {
        guard let new else { return false }
        return new.runsAgent && new.program == program && new.controllerID == controllerID
            && new.generation == generation && new.shellProcessID == shellProcessID
    }

    /// The hooks or the output say that the turn of `old` is over.
    func endsTurn(of old: ChatTerminalSignal) -> Bool {
        old.isProducingOutput && !isProducingOutput
            || old.hookState != .finished && hookState == .finished
    }
}

/// Where a card is now.
nonisolated enum ChatCardPlace: Equatable, Sendable {
    /// No open window has this card.
    case absent
    /// The signal is nil when the card has no terminal now.
    case onBoard(ChatTerminalSignal?)

    var signal: ChatTerminalSignal? {
        if case .onBoard(let signal) = self { signal } else { nil }
    }
}

extension ChatCardPlace {
    /// Searches the open windows. Every value it reads is observable, except
    /// the process id, which changes together with the terminal's status.
    @MainActor
    static func find(board: CanvasID, card: CanvasCardID) -> ChatCardPlace {
        for snapshot in WorkspaceWindowRegistry.shared.sessionSnapshots() {
            guard
                let found = snapshot.session.canvas.boards[board]?.cards
                    .first(where: { $0.id == card })
            else { continue }
            guard case .terminal(let groupID) = found.content,
                let sessionID = snapshot.session.terminal.terminalGroup(groupID)?.panes.first?
                    .sessionID,
                let controller = snapshot.session.terminal.terminalController(sessionID: sessionID)
            else { return .onBoard(nil) }
            return .onBoard(ChatTerminalSignal(controller))
        }
        return .absent
    }
}

extension ChatTerminalSignal {
    @MainActor
    init(_ controller: WorkspaceTerminalController) {
        controllerID = controller.id
        generation = controller.generation
        shellProcessID = controller.hasLiveProcess ? controller.shellProcessID : nil
        program = controller.resolvedAgentProvider.flatMap(AgentHookProvider.init(cli:))
            .map(ChatProgram.init)
        isProducingOutput = controller.isProducingOutput
        guard let shellProcessID, let program else { return }

        // Only a session that the process tree puts in this terminal. The store
        // can also match by folder, and that is a guess when two agents share one.
        let store = AgentActivityStore.shared
        let tracked = store.trackedSession(for: controller)
        if let session = store.ownSession(for: controller),
            session.provider == program.hookProvider,
            session.ancestorProcessIDs.contains(shellProcessID)
        {
            hookSessionID = session.sessionID
            hookState = tracked?.state
        }
        switch program {
        case .claudeCode:
            setClaudeSession(
                own: hookSessionID, shown: store.shownSessionID(for: controller),
                stateOf: tracked?.sessionID)
            hooksAreMissing =
                hookSessionID == nil
                && AgentIntegrationStatusStore.shared.pieceState(.activity, for: .claudeCode)
                    == .missing
        case .codex:
            // The thread itself is not observable; the bridge raises this.
            _ = CanvasLiveBridge.shared.revision
            knownSessionID = CanvasLiveBridge.shared.codexThreadID(controllerID: controller.id)
        case .antigravity, .grokBuild: break
        }
    }
}

extension ChatTerminalSignal {
    /// - Parameter stateOf: The session that `hookState` belongs to. The hooks can
    ///   have no row for the shown one, and the state of the start session says
    ///   nothing about it.
    nonisolated mutating func setClaudeSession(own: String?, shown: String?, stateOf: String?) {
        hookSessionID = own
        shownSessionID = own == nil ? nil : shown
        knownSessionID = shownSessionID ?? own
        if knownSessionID != stateOf { hookState = nil }
    }
}

/// Finds the agent's processes in a terminal.
nonisolated enum ChatAgentProcesses {
    /// The processes of `program` at or below the shell, the nearest first.
    @concurrent
    static func find(shellProcessID: Int32, program: ChatProgram) async -> [Int32] {
        let inspector = DarwinTerminalProcessInspector()
        let wanted = TerminalForegroundState.agent(program.hookProvider.cli)
        // Rafu can also start the agent directly, with no shell.
        return ([shellProcessID] + ProcessDescendants.of(shellProcessID)).filter {
            TerminalForegroundClassifier.classify(inspector.describe(processID: $0)) == wanted
        }
    }
}
