import Foundation
import RafuCore

/// Tells whether a terminal can take a line for its agent. When it is not
/// sure, the answer is never `ready`: a typed line ends with Return, which
/// runs it in a shell or answers a question.
@MainActor
final class ChatTerminalReadiness {
    enum State: Equatable {
        case ready
        /// The agent runs, and nothing shows that it takes input yet.
        case starting
        case stopped
        /// The terminal is at a shell prompt, which would run the text as a command.
        case noAgent
        /// The agent shows a question.
        case approval
    }

    /// What Rafu knows about one terminal now.
    struct Facts {
        var isLive = true
        var isShellInFront = false
        var runsAgent = true
        var asks = false
        /// Rafu watches for a start question of this launch.
        var isWatched = false
        /// The program itself told Rafu that it is past its start.
        var hasStartSign = false
        /// The program is one that can give such a sign.
        var canGiveStartSign = true
        /// How long ago the chat first saw the agent.
        var secondsSeen: TimeInterval = 0
    }

    static let shared = ChatTerminalReadiness()
    /// How long a program that gives no sign gets for its start.
    nonisolated static let fallbackInterval: TimeInterval = 30

    private var firstSeen: [UUID: Date] = [:]

    func state(of controller: WorkspaceTerminalController) -> State {
        Self.state(for: facts(controller))
    }

    static func state(for facts: Facts) -> State {
        guard facts.isLive else { return .stopped }
        guard facts.runsAgent, !facts.isShellInFront else { return .noAgent }
        if facts.isWatched { return .starting }
        if facts.asks { return .approval }
        if facts.hasStartSign { return .ready }
        // The programs that can give a sign also ask at the start whether they
        // may use the folder, so time alone proves nothing for them.
        return !facts.canGiveStartSign && facts.secondsSeen >= fallbackInterval
            ? .ready : .starting
    }

    private func facts(_ controller: WorkspaceTerminalController) -> Facts {
        let store = AgentActivityStore.shared
        let provider = controller.resolvedAgentProvider
        let isConnected =
            CanvasLiveBridge.shared.connectedProvider(controllerID: controller.id) != nil
        // The bridge itself does not make its connections observable.
        _ = CanvasLiveBridge.shared.revision
        var facts = Facts()
        facts.isLive = controller.hasLiveProcess
        facts.isShellInFront = controller.agentIdentity.foreground == .shell
        facts.runsAgent = provider != nil || isConnected
        guard facts.isLive, facts.runsAgent, !facts.isShellInFront else {
            // The next agent in this terminal has its own start.
            firstSeen[controller.id] = nil
            return facts
        }
        let now = Date()
        let seen = firstSeen[controller.id] ?? now
        firstSeen[controller.id] = seen
        facts.secondsSeen = now.timeIntervalSince(seen)
        facts.isWatched = CanvasChannelPromptConfirmer.shared.isWatching(controller.id)
        facts.canGiveStartSign = isConnected || provider.flatMap(AgentHookProvider.init) != nil

        let session = store.trackedSession(for: controller)
        let status = controller.antigravityStatus
        facts.asks =
            AgentRequestStore.shared.current(for: controller.id) != nil
            || status?.status.state == .blocked
            || session.map { Self.asks($0, lastKey: controller.lastUserKeyDate, now: store.now) }
                == true
        // A session that only shares the folder can be the one of another agent.
        // A background conversation is not below the shell, but the session that
        // shows it is.
        let ownSession = store.ownSession(for: controller)
        let hasOwnSession =
            controller.shellProcessID.map {
                ownSession?.ancestorProcessIDs.contains($0) == true
            } ?? false
        facts.hasStartSign = isConnected || hasOwnSession || status.map(Self.hadTurn) == true
        return facts
    }

    /// True while a question can be on the screen. After "No" in the terminal
    /// Claude Code sends no event, so an old question ends only when the user
    /// also pressed a key there since.
    static func asks(_ session: TrackedAgentSession, lastKey: Date?, now: Date) -> Bool {
        // After a failed turn the program is at its prompt.
        guard session.needsAttention, session.lastEventName != "StopFailure" else { return false }
        guard session.isAttentionStale(at: now), let lastKey else { return true }
        return lastKey <= session.updatedAt
    }

    /// At its start Antigravity reports a sign-in check and one `idle`. What it
    /// reports at its folder question is not verified, so only a turn counts.
    static func hadTurn(_ snapshot: AntigravityStatusSnapshot) -> Bool {
        switch snapshot.status.state {
        case .working, .done: true
        case .idle: snapshot.sequence > 2
        case .blocked: false
        }
    }
}
