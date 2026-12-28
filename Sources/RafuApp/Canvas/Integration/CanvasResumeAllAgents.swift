import Foundation
import Observation
import RafuCore

/// Starts the stopped agents of an Ensemble again, one after the other, each
/// with its last conversation. The user's Resume All Agents and the agent tool
/// `agents_resume` both use it. The view and the keyboard stay where they are.
/// It never starts by itself.
@Observable
@MainActor
final class CanvasResumeAllAgents {
    static let shared = CanvasResumeAllAgents()

    /// The wait between two starts. Tests replace the step.
    struct Pace {
        var step: @MainActor () async -> Void = {
            try? await Task.sleep(for: CanvasTerminalStarter.step)
        }
        /// 0.75 s at least, and 3 s for a shell that does not come up.
        var minimumSteps = 8
        var maximumSteps = 30
    }

    private struct Waiting {
        let card: CanvasCardID
        let mayStart: @MainActor () -> Bool
    }

    private var waiting: [CanvasID: [Waiting]] = [:]
    @ObservationIgnored private var runs: Set<CanvasID> = []

    /// Codex keeps the access of a conversation, so only the user, on the card
    /// that shows the badge, brings full access back.
    static func needsUser(_ agent: ChatAgentEntry, on board: CanvasBoardState) -> Bool {
        ChatAgentActions.program(agent) == .codex
            && board.cards.first { $0.id == agent.id }?.fullAccess == true
    }

    /// The agents that a start takes now, from the top left of the board.
    func targets(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry] {
        stopped(on: board, session: session).filter { !Self.needsUser($0, on: board) }
    }

    func isWaiting(_ card: CanvasCardID, on board: CanvasID) -> Bool {
        waiting[board]?.contains { $0.card == card } == true
    }

    /// An agent that waits for its start does not start any more.
    func cancel(_ card: CanvasCardID, on board: CanvasID) {
        waiting[board]?.removeAll { $0.card == card }
    }

    /// The user's command for the full board.
    func startAll(
        on board: CanvasBoardState, session: WorkspaceSession, pace: Pace = Pace()
    ) {
        let held = stopped(on: board, session: session).count { Self.needsUser($0, on: board) }
        enqueue(targets(on: board, session: session), on: board, session: session, pace: pace)
        if held > 0 { board.showNotice(Self.heldNotice(held)) }
    }

    nonisolated static func heldNotice(_ count: Int) -> String {
        count == 1
            ? "1 agent with Full access was not started. Select Resume on its card."
            : "\(count) agents with Full access were not started. Select Resume on their cards."
    }

    /// `mayStart` is asked again right before each start.
    func enqueue(
        _ agents: [ChatAgentEntry], on board: CanvasBoardState, session: WorkspaceSession,
        pace: Pace = Pace(), mayStart: @escaping @MainActor () -> Bool = { true }
    ) {
        let new = agents.filter { !isWaiting($0.id, on: board.id) }
        guard !new.isEmpty else { return }
        waiting[board.id, default: []].append(
            contentsOf: new.map { Waiting(card: $0.id, mayStart: mayStart) })
        guard runs.insert(board.id).inserted else { return }
        Task(name: "Resume agents of an Ensemble") {
            await run(on: board, session: session, pace: pace)
            runs.remove(board.id)
        }
    }

    // MARK: Steps

    private func stopped(on board: CanvasBoardState, session: WorkspaceSession)
        -> [ChatAgentEntry]
    {
        let places = Dictionary(board.cards.map { ($0.id, $0.rect) }) { first, _ in first }
        return ChatBoardAgentDirectory().agents(on: board, session: session)
            .filter { ChatAgentActions.canStart($0) && !isWaiting($0.id, on: board.id) }
            .sorted {
                guard let a = places[$0.id], let b = places[$1.id] else { return false }
                return (a.y, a.x) < (b.y, b.x)
            }
    }

    private func run(on board: CanvasBoardState, session: WorkspaceSession, pace: Pace) async {
        while let next = waiting[board.id]?.first {
            guard session.canvas.boards[board.id] === board else { break }
            waiting[board.id]?.removeFirst()
            guard next.mayStart(),
                let card = board.cards.first(where: { $0.id == next.card }),
                // The user can do something else while it waits.
                let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session),
                !Self.needsUser(agent, on: board),
                ChatAgentActions.start(agent, on: board, session: session, reveals: false)
            else { continue }
            for step in 1...max(1, pace.maximumSteps) {
                await pace.step()
                if step >= pace.minimumSteps, isUp(next.card, on: board, session: session) { break }
            }
        }
        waiting[board.id] = nil
    }

    /// Its shell runs and has the start line.
    private func isUp(
        _ card: CanvasCardID, on board: CanvasBoardState, session: WorkspaceSession
    ) -> Bool {
        guard case .terminal(let group)? = board.cards.first(where: { $0.id == card })?.content
        else { return true }
        return session.terminal.terminalGroup(group)?.panes.first?.status == .live
            && board.pendingTerminalLineCount(for: card) == 0
    }
}
