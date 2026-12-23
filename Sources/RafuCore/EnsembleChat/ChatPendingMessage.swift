import Foundation

/// A message the user sent that the session file does not show yet.
public struct ChatPendingMessage: Identifiable, Equatable, Sendable {
    public enum State: Hashable, Sendable {
        case waiting
        /// The session file has the line.
        case recorded(ChatEvent.ID)
        /// The line did not come in time. It can still come, or the program
        /// never records it. The chat keeps the entry in both cases.
        case unconfirmed
    }

    public let id: UUID
    public let text: String
    public let sentAt: Date
    public var state: State

    public init(id: UUID = UUID(), text: String, sentAt: Date, state: State = .waiting) {
        self.id = id
        self.text = text
        self.sentAt = sentAt
        self.state = state
    }
}

extension ChatPendingMessage: ChatRedactedDescription {
    public var redactedSummary: String { "ChatPendingMessage(\(text.utf8.count) bytes)" }
}

/// Matches sent messages to the user lines of a session file.
public enum ChatPendingReconciler {
    /// How long an entry waits before it is `unconfirmed`, by default. Grok Build recorded
    /// a line about 40 s late, and its file stayed empty for about 50 s.
    public static let confirmationInterval: TimeInterval = 120

    /// A line cannot be older than its message. This allows for rounded times.
    private static let timestampTolerance: TimeInterval = 1

    /// Returns the same entries, in the same order, with new states.
    ///
    /// - Parameters:
    ///   - pending: The entries, oldest first.
    ///   - events: The new events of the session, in `order`.
    ///   - confirmationInterval: How long an entry waits before it is `unconfirmed`.
    ///
    /// Each user message matches the oldest `waiting` entry with equal
    /// normalized text. With none, it matches the oldest `unconfirmed` entry,
    /// so that a late line does not show the message twice.
    public static func reconcile(
        _ pending: [ChatPendingMessage], with events: [ChatEvent], now: Date,
        confirmationInterval: TimeInterval = confirmationInterval
    ) -> [ChatPendingMessage] {
        var result = pending
        let keys = pending.map { normalized($0.text) }
        var matched: Set<ChatEvent.ID> = []
        for case .recorded(let id) in pending.map(\.state) { matched.insert(id) }

        for event in events {
            guard case .userMessage(let text, _) = event.kind, !matched.contains(event.id) else {
                continue
            }
            let key = normalized(text)
            func oldest(_ state: ChatPendingMessage.State) -> Int? {
                result.indices.first { index in
                    guard result[index].state == state, keys[index] == key else { return false }
                    guard let timestamp = event.timestamp else { return true }
                    return timestamp >= result[index].sentAt - timestampTolerance
                }
            }
            guard let index = oldest(.waiting) ?? oldest(.unconfirmed) else { continue }
            result[index].state = .recorded(event.id)
            matched.insert(event.id)
        }

        for index in result.indices
        where result[index].state == .waiting
            && now.timeIntervalSince(result[index].sentAt) >= confirmationInterval
        {
            result[index].state = .unconfirmed
        }
        return result
    }

    /// The text with each run of white space as one space, and none at the ends.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
