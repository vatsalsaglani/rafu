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
        /// The link is paused, so the message waits.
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

    public init(
        direction: Direction, peerName: String, text: String, state: State, form: Form
    ) {
        self.direction = direction
        self.peerName = peerName
        self.text = text
        self.state = state
        self.form = form
    }

    var textByteCount: Int { peerName.utf8.count + text.utf8.count }
}

extension ChatPeerMessage: ChatRedactedDescription {
    public var redactedSummary: String { "ChatPeerMessage(\(textByteCount) bytes)" }
}
