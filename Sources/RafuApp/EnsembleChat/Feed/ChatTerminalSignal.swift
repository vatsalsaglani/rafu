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
    /// Claude Code's session from the hooks, or the thread of the Codex bridge.
    var knownSessionID: String?
    var hookSessionID: String?
    var hookState: AgentSessionState?
    var isProducingOutput = false
    /// Claude Code's hooks are known to be absent.
    var hooksAreMissing = false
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
        if let session = AgentActivityStore.shared.trackedSession(for: controller),
            session.provider == program.hookProvider,
            session.ancestorProcessIDs.contains(shellProcessID)
        {
            hookSessionID = session.sessionID
            hookState = session.state
        }
        switch program {
        case .claudeCode:
            knownSessionID = hookSessionID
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
