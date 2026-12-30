import Foundation
import RafuCore

/// The live conversation of one agent. An implementation is `@Observable`, so
/// that a view which reads these values updates.
@MainActor
protocol ChatConversationViewing: AnyObject {
    /// Oldest first, with a hard limit.
    var events: [ChatEvent] { get }
    /// The lines that Rafu typed or holds, with the state of each.
    var pending: [ChatPendingMessage] { get }
    var problem: ChatSourceProblem? { get }
    /// The file is read now, so `events` can miss lines.
    var isCatchingUp: Bool { get }
    /// How many older events the limit removed.
    var droppedCount: Int { get }
    /// Nil when no session is known yet.
    var capabilities: ChatCapabilities? { get }
    var unreadCount: Int { get }
    /// The model in this session. Nil when it is not known.
    var settings: ChatAgentSettings? { get }
    /// The title of the conversation: one clean line. Nil when it has none.
    var title: String? { get }
    /// The tokens, for a program that does not write them in the conversation. Nil
    /// for the others: their figures are `.usage` events.
    var sessionUsage: ChatUsage? { get }

    /// The subagents, commands and monitors of the agent that run now.
    var runningWork: AgentBackgroundWork { get }
    /// The events of `events` about such work, also the work that ended.
    var workEvents: [ChatEvent] { get }

    /// The steps of a subagent. Nil when its file is not read, or not there.
    func subagentActivity(_ key: ChatSubagentKey) -> ChatSubagentActivity?
    /// One view that shows the conversation, and the subagent rows that are open
    /// in it. Nil when the view goes. Only then are the files of subagents read.
    func followSubagents(open: Set<ChatSubagentKey>?, viewer: UUID)

    func markRead()
    func addPending(_ message: ChatPendingMessage)
    /// Does nothing when the conversation does not have the message.
    func updatePending(id: ChatPendingMessage.ID, state: ChatPendingMessage.State)
    /// The user took the message back. A line that the agent records later still
    /// shows, as an event.
    func removePending(id: ChatPendingMessage.ID)
}

@MainActor
protocol ChatConversationProviding {
    /// The same card gives the same conversation while it is live.
    func conversation(board: CanvasID, card: CanvasCardID) -> any ChatConversationViewing
    /// The user looks at this agent. If it does not run, its last conversation
    /// comes from its session file, one time.
    func loadHistory(board: CanvasID, card: CanvasCardID)
    /// The session that the agent of this card has now. Nil when Rafu does not
    /// know it, also when only an old conversation shows. It starts no feed.
    func liveSessionID(board: CanvasID, card: CanvasCardID) -> String?
}

extension ChatConversationViewing {
    var isCatchingUp: Bool { false }
}

extension ChatConversationProviding {
    func liveSessionID(board: CanvasID, card: CanvasCardID) -> String? { nil }
}
