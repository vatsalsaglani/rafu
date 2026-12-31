import Foundation
import RafuCore

nonisolated enum ChatSendResult: Equatable, Sendable {
    /// Rafu typed the line. Give the message to
    /// `ChatConversationViewing.addPending(_:)`.
    case sent(ChatPendingMessage)
    /// Rafu types the line when the agent can take it. Give the message to
    /// `addPending(_:)` too. The state tells why it is held; `.stopped` means that
    /// Rafu starts the agent now.
    case held(ChatPendingMessage)
    /// Nothing was typed. The text is the reason, for the user.
    case refused(String)
}

/// Types a message of the user into an agent's visible terminal.
@MainActor
protocol ChatMessageSending {
    /// - Parameters:
    ///   - quotes: The quotes with a tag in `text`. The line has each one in the place
    ///     of its tag (`ChatQuoteLine`).
    ///   - frame: The frame that `text` is about. The line then ends with its node ID
    ///     (`ChatFrameLine`).
    func send(
        _ text: String, attachments: [ChatAttachmentRef], quotes: [ChatQuote],
        frame: CanvasCardID?, to card: CanvasCardID, on board: CanvasBoardState,
        session: WorkspaceSession
    ) -> ChatSendResult
}

extension ChatMessageSending {
    func send(
        _ text: String, attachments: [ChatAttachmentRef], frame: CanvasCardID? = nil,
        to card: CanvasCardID, on board: CanvasBoardState, session: WorkspaceSession
    ) -> ChatSendResult {
        send(
            text, attachments: attachments, quotes: [], frame: frame, to: card, on: board,
            session: session)
    }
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
