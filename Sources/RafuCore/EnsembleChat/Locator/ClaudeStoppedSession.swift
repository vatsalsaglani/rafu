import Darwin
import Foundation

/// Which conversation a stopped Claude Code session leads to: the rule for
/// Resume.
///
/// `ClaudeShownSession` decides where the text of a live chat goes, so there
/// each line that it does not know ends the link. For a stopped session that is
/// too strict: Claude Code writes bookkeeping lines (`last-prompt`, `mode` and
/// others) after the `/resume` record. Here only a real message ends it.
public enum ClaudeStoppedSession {
    public enum Conversation: Equatable, Sendable {
        /// The session has a message of its own at its end.
        case own
        /// The session only opened this conversation with `/resume`.
        case other(ChatSessionRef)
        /// The session has no message, and it opened no known conversation.
        case empty
    }

    /// The end of one session file.
    enum Ending: Equatable, Sendable {
        case ownMessages
        /// The last thing in it is a `/resume` into this conversation. The flag
        /// is false when the session surely has no message before that.
        case door(shortID: String, hasOlderMessages: Bool)
        case empty
    }

    /// A session can lead to one that leads to another one.
    private static let maximumSteps = 8

    /// Nil when the file does not tell it surely: it cannot be read, or its last
    /// part has no message and an older part was not read.
    @concurrent
    public static func conversation(file: URL, sessionID: String) async -> Conversation? {
        guard let first = ending(file: file, sessionID: sessionID) else { return nil }
        guard case .door(var shortID, let hasOlderMessages) = first else {
            return first == .empty ? .empty : .own
        }
        let fallback = hasOlderMessages ? Conversation.own : .empty
        var from = file
        var seen: Set<String> = [sessionID]
        for _ in 0..<maximumSteps {
            guard let next = ClaudeShownSession.session(shortID: shortID, beside: from),
                seen.insert(next.sessionID).inserted
            else { return fallback }
            switch ending(file: next.fileURL, sessionID: next.sessionID) {
            // The record names it, also when its file does not tell more.
            case .ownMessages, nil: return .other(next)
            case .empty: return fallback
            case .door(let another, _):
                shortID = another
                from = next.fileURL
            }
        }
        return fallback
    }

    /// How much of the end it reads: first a little, then more. A long result of
    /// a tool, or a picture, can stand at the end.
    static let windows = [1 << 18, 4 << 20]

    static func ending(file: URL, sessionID: String, windows: [Int] = windows) -> Ending? {
        let path = file.path(percentEncoded: false)
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let opened = ChatFileWatch(descriptor: descriptor, signal: nil)
        guard let status = opened.status(), status.isRegularFile else { return nil }
        guard status.size > 0 else { return .empty }
        for window in windows {
            let start = max(0, status.size - Int64(window))
            guard var data = opened.read(count: Int(status.size - start), at: start) else {
                return nil
            }
            if start > 0 {
                // The first line is not complete.
                let newline = data.firstIndex(of: AgentHistoryFileReader.newline)
                data = newline.map { data[data.index(after: $0)...] } ?? Data()
            }
            var hasUnreadableLine = false
            var door: String?
            for line in data.split(separator: AgentHistoryFileReader.newline).reversed() {
                switch reading(Data(line), sessionID: sessionID) {
                case .message:
                    return door.map { .door(shortID: $0, hasOlderMessages: true) } ?? .ownMessages
                case .opening(let shortID):
                    // A line that is not complete can be a message.
                    if door == nil, hasUnreadableLine { return nil }
                    door = door ?? shortID
                case .bookkeeping: continue
                case .unreadable: hasUnreadableLine = true
                }
            }
            if let door {
                return .door(shortID: door, hasOlderMessages: start > 0 || hasUnreadableLine)
            }
            if start == 0 { return hasUnreadableLine ? nil : .empty }
        }
        return nil
    }

    private enum Reading {
        case message, bookkeeping, unreadable
        case opening(String)
    }

    private static func reading(_ line: Data, sessionID: String) -> Reading {
        withAutoreleasePool {
            guard let entry = AgentHistoryJSON.object(line) else { return .unreadable }
            if let shortID = ClaudeShownSession.openedShortID(entry, startSessionID: sessionID) {
                return .opening(shortID)
            }
            return isMessage(entry) ? .message : .bookkeeping
        }
    }

    /// A line of the user or of the model. Claude Code also writes lines of
    /// both kinds by itself.
    static func isMessage(_ entry: [String: Any]) -> Bool {
        guard !AgentHistoryJSON.bool(entry["isSidechain"]) else { return false }
        switch AgentHistoryJSON.string(entry["type"]) {
        case "user": return !AgentHistoryJSON.bool(entry["isMeta"])
        case "assistant":
            let message = AgentHistoryJSON.dictionary(entry["message"])
            return AgentHistoryJSON.string(message?["model"]) != "<synthetic>"
        default: return false
        }
    }
}
