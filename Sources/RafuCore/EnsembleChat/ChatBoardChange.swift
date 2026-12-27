import Foundation

/// A diagram that an agent asked for with `diagram_build`, from what Rafu did
/// and not from the transcript of the agent. Counts, names and IDs only.
public struct ChatBoardChange: Identifiable, Equatable, Sendable {
    public enum Place: Hashable, Sendable {
        /// The first diagram in a frame that was there.
        case filledFrame
        /// More nodes in a frame that had a diagram.
        case changedFrame
        case newFrame
        /// On the board, with no frame.
        case board
    }

    public enum Outcome: Equatable, Sendable {
        /// The IDs of the new nodes, and how many links joined them.
        case built(nodeIDs: [UUID], links: Int)
        case denied
        /// Nobody answered the question in time.
        case expired
        /// Agent control is Off.
        case blocked
        /// The text is one of Rafu's own reasons, never text of the agent.
        case failed(reason: String)
    }

    public let id: UUID
    public let place: Place
    /// The card of the frame. Nil when the diagram has no frame.
    public let frameID: UUID?
    /// The title of the frame at that time.
    public let title: String?
    public let outcome: Outcome
    /// The user took it back from the chat.
    public var isUndone: Bool

    public init(
        id: UUID = UUID(), place: Place, frameID: UUID?, title: String?, outcome: Outcome,
        isUndone: Bool = false
    ) {
        self.id = id
        self.place = place
        self.frameID = frameID
        self.title = title
        self.outcome = outcome
        self.isUndone = isUndone
    }

    public var textByteCount: Int {
        var count = title?.utf8.count ?? 0
        if case .failed(let reason) = outcome { count += reason.utf8.count }
        return count
    }
}

extension ChatBoardChange: ChatRedactedDescription {
    public var redactedSummary: String { "ChatBoardChange(\(textByteCount) bytes)" }
}
