import Foundation

/// A message between two agents of an Ensemble. It is never a
/// `ChatEvent.Kind.userMessage`, although two programs record it as a user line.
public struct ChatPeerMessage: Equatable, Sendable {
    public enum Direction: Hashable, Sendable {
        case sent
        case received
    }

    public enum State: Hashable, Sendable {
        case delivered
        /// The link is paused or the other agent starts, so the message waits.
        case held
    }

    /// Where Rafu found the message.
    public enum Form: Hashable, CaseIterable, Sendable {
        /// Claude Code: a user line marked `isMeta` from the channel `rafu`.
        case channelUserLine
        /// Codex: a user line that starts with "Ensemble message from".
        case prefixedUserLine
        /// Antigravity and Grok Build: a result of the `receive_messages` tool.
        case receiveToolResult
        /// Rafu's own message bridge, not a session file.
        case bridgeLog
    }

    public let direction: Direction
    /// The other agent.
    public let peerName: String
    public let text: String
    public let state: State
    public let form: Form
    /// The card of the other agent, when Rafu knows it. A name can be the name
    /// of more than one agent.
    public let peerCardID: UUID?

    public init(
        direction: Direction, peerName: String, text: String, state: State, form: Form,
        peerCardID: UUID? = nil
    ) {
        self.direction = direction
        self.peerName = peerName
        self.text = text
        self.state = state
        self.form = form
        self.peerCardID = peerCardID
    }

    /// The same message with the card of the other agent.
    public func with(peerCardID: UUID) -> ChatPeerMessage {
        ChatPeerMessage(
            direction: direction, peerName: peerName, text: text, state: state, form: form,
            peerCardID: peerCardID)
    }

    var textByteCount: Int { peerName.utf8.count + text.utf8.count }
}

extension ChatPeerMessage: ChatRedactedDescription {
    public var redactedSummary: String { "ChatPeerMessage(\(textByteCount) bytes)" }
}
