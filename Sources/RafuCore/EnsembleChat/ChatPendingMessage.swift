import Foundation

/// A line that Rafu types into an agent's terminal, from the moment of the send.
public struct ChatPendingMessage: Identifiable, Equatable, Sendable {
    /// Who wrote the line.
    public enum Author: Hashable, Sendable {
        case user
        /// An agent asked Rafu to type it. `cardID` is the card of that agent.
        case agent(cardID: UUID, name: String)
    }

    /// Why Rafu did not type the line yet.
    public enum HoldReason: Hashable, Sendable {
        /// The program does not take input yet.
        case starting
        /// The program did not run, so Rafu starts it.
        case stopped
        /// Rafu could not continue the last conversation. The line waits for the
        /// user, who can start a new one.
        case notResumed
        /// The program shows a question. A typed line would answer it.
        case approval
        /// The program asks something at its start, and only the user can answer
        /// it in the terminal.
        case question
        /// The program is ready, and another line of Rafu goes first.
        case otherLine
    }

    public enum State: Hashable, Sendable {
        /// Rafu keeps the line and types it later.
        case held(HoldReason)
        /// Rafu typed the line, and the session file does not have it yet.
        case waiting
        /// The session file has the line.
        case recorded(ChatEvent.ID)
        /// The line did not come in time. It can still come, or the program
        /// never records it. The chat keeps the entry in both cases.
        case unconfirmed
        /// Rafu gave up a held line and typed nothing. The text is the reason,
        /// for the user.
        case notSent(String)
    }

    public let id: UUID
    /// The one line that Rafu types.
    public let text: String
    /// The text as its author wrote it, with its line breaks.
    public let displayText: String
    /// The files that the line names.
    public let attachments: [ChatAttachmentRef]
    /// The quotes that the line has, with their exact text.
    public let quotes: [ChatQuote]
    public let author: Author
    public let sentAt: Date
    /// When Rafu typed a line that it held first.
    public private(set) var typedAt: Date?
    public private(set) var state: State

    public init(
        id: UUID = UUID(), text: String, displayText: String? = nil,
        attachments: [ChatAttachmentRef] = [], quotes: [ChatQuote] = [], author: Author = .user,
        sentAt: Date,
        state: State = .waiting
    ) {
        self.id = id
        self.text = text
        self.displayText = displayText ?? text
        self.attachments = attachments
        self.quotes = quotes
        self.author = author
        self.sentAt = sentAt
        self.state = state
    }

    /// The time from which the session file can have the line.
    public var typingDate: Date { typedAt ?? sentAt }

    public mutating func setState(_ new: State, at date: Date) {
        if case .held = state, new == .waiting { typedAt = date }
        state = new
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
    /// Each user message matches a `waiting` entry with equal normalized text:
    /// the newest one that is not after the line, because an older equal one can
    /// be lost. A line with no time matches the oldest. With no `waiting` entry
    /// it matches an `unconfirmed` one, so that a late line does not show the
    /// message twice. A program records its lines in order, so the entries before
    /// a recorded one do not wait any longer.
    public static func reconcile(
        _ pending: [ChatPendingMessage], with events: [ChatEvent], now: Date,
        confirmationInterval: TimeInterval = confirmationInterval
    ) -> [ChatPendingMessage] {
        var result = pending
        let keys = pending.map { normalized($0.text) }
        var matched: Set<ChatEvent.ID> = []
        for case .recorded(let id) in pending.map(\.state) { matched.insert(id) }
        func isBefore(_ first: Int, _ second: Int) -> Bool {
            (pending[first].typingDate, first) < (pending[second].typingDate, second)
        }
        var newest: Int?

        for event in events {
            guard !matched.contains(event.id) else { continue }
            let key: String
            switch event.kind {
            case .userMessage(let text, _): key = normalized(text)
            // The line of the button "Ask to fix". The event has no text.
            case .viewCheck(let blocks):
                guard
                    let same = result.indices.first(where: {
                        (result[$0].state == .waiting || result[$0].state == .unconfirmed)
                            && ChatViewCheckNote.blocks(in: result[$0].text) == blocks
                    })
                else { continue }
                key = keys[same]
            default: continue
            }
            func entry(_ state: ChatPendingMessage.State) -> Int? {
                let equal = result.indices.filter {
                    result[$0].state == state && keys[$0] == key
                }
                guard let timestamp = event.timestamp else { return equal.min(by: isBefore) }
                return equal.filter { pending[$0].typingDate <= timestamp }.max(by: isBefore)
                    ?? equal.filter {
                        pending[$0].typingDate <= timestamp + timestampTolerance
                    }.min(by: isBefore)
            }
            guard let index = entry(.waiting) ?? entry(.unconfirmed) else { continue }
            result[index].setState(.recorded(event.id), at: now)
            matched.insert(event.id)
            newest = newest.map { isBefore($0, index) ? index : $0 } ?? index
        }

        for index in result.indices where result[index].state == .waiting {
            let isPassed = newest.map { isBefore(index, $0) } ?? false
            let wait = now.timeIntervalSince(result[index].typingDate)
            if isPassed || wait >= confirmationInterval {
                result[index].setState(.unconfirmed, at: now)
            }
        }
        return result
    }

    /// The text with each run of white space as one space, and none at the ends.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
