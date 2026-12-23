import Foundation
import RafuCore

nonisolated enum ChatSendResult: Equatable, Sendable {
    /// Rafu typed the line. Give the message to
    /// `ChatConversationViewing.addPending(_:)`.
    case sent(ChatPendingMessage)
    /// Nothing was typed. The text is the reason, for the user.
    case refused(String)
}

/// Types a message of the user into an agent's visible terminal.
@MainActor
protocol ChatMessageSending {
    func send(
        _ text: String, attachments: [ChatAttachmentRef], to card: CanvasCardID,
        on board: CanvasBoardState, session: WorkspaceSession
    ) -> ChatSendResult
}

/// One message between two agents, as one of them sees it. In memory only:
/// never saved and never logged.
nonisolated struct ChatPeerLogEntry: Identifiable, Equatable, Sendable {
    /// Stays the same when a held message is delivered.
    let id: UUID
    let date: Date
    /// The card of the other agent.
    let peerCardID: CanvasCardID
    let message: ChatPeerMessage
}

@MainActor
protocol ChatPeerLogProviding {
    /// Rises with each change of any log. An implementation makes it observable.
    var revision: UInt64 { get }
    /// The messages of one agent's terminal, oldest first.
    func entries(controllerID: UUID) -> [ChatPeerLogEntry]
}
