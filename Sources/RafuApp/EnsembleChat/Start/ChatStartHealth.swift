import Foundation
import RafuCore

/// What the chat can tell about the last start of an agent. It never reads the
/// output of the terminal.
nonisolated enum ChatStartHealth: Equatable, Sendable {
    /// The agent runs, or the chat did not start it.
    case ok
    case starting
    case notStarted(String)

    static let grace = ChatFeedCoordinator.sessionGrace
    static let notRunning = "The terminal is not running."

    /// - Parameters:
    ///   - isStarting: The start did not return yet.
    ///   - isAgentSeen: Rafu sees the agent, or cannot see this program at all.
    static func resolve(
        record: ChatStartRecord?, runState: ChatAgentRunState, isStarting: Bool,
        isAgentSeen: Bool, hasPendingLines: Bool, now: Date
    ) -> ChatStartHealth {
        guard let record else { return .ok }
        if runState == .running, isAgentSeen { return .ok }
        if let reason = record.giveUpReason { return .notStarted(reason) }
        if isStarting { return .starting }
        guard runState == .running else { return .notStarted(notRunning) }
        guard !hasPendingLines, now >= record.startedAt.addingTimeInterval(grace) else {
            return .starting
        }
        return .notStarted(
            "Rafu does not see \(record.cli.displayName) in this terminal. It can wait for an answer there, or show an error."
        )
    }
}
