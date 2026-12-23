import Foundation
import RafuCore

/// The live conversation of one agent. An implementation is `@Observable`, so
/// that a view which reads these values updates.
@MainActor
protocol ChatConversationViewing: AnyObject {
    /// Oldest first, with a hard limit.
    var events: [ChatEvent] { get }
    /// The sent messages, with the state of each.
    var pending: [ChatPendingMessage] { get }
    var problem: ChatSourceProblem? { get }
    /// How many older events the limit removed.
    var droppedCount: Int { get }
    /// Nil when no session is known yet.
    var capabilities: ChatCapabilities? { get }
    var unreadCount: Int { get }

    func markRead()
    func addPending(_ message: ChatPendingMessage)
}

@MainActor
protocol ChatConversationProviding {
    /// The same card gives the same conversation while it is live.
    func conversation(board: CanvasID, card: CanvasCardID) -> any ChatConversationViewing
}
