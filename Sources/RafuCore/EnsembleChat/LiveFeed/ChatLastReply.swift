import Foundation

/// The last reply of the agent in one session file. It reads the end of the file
/// one time, and it follows nothing.
public struct ChatLastReply: Equatable, Sendable {
    public enum Lookup: Equatable, Sendable {
        case found(ChatLastReply)
        /// The end of the file has no reply.
        case none
        case unreadable
    }

    public let text: String
    /// Nil when the program records no time (Grok Build).
    public let timestamp: Date?

    /// How much of the end it reads: first a little, then more. A long result of
    /// a tool can stand after the last reply.
    static let windows = [1 << 20, 8 << 20]

    @concurrent
    public static func read(_ session: ChatSessionRef) async -> Lookup {
        read(session, windows: windows)
    }

    static func read(_ session: ChatSessionRef, windows: [Int]) -> Lookup {
        let path = session.fileURL.path(percentEncoded: false)
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return .unreadable }
        let file = ChatFileWatch(descriptor: descriptor, signal: nil)
        guard let status = file.status(), status.isRegularFile else { return .unreadable }
        for window in windows {
            let start = max(0, status.size - Int64(window))
            guard var data = file.read(count: Int(status.size - start), at: start) else {
                return .unreadable
            }
            if start > 0 {
                // The first line is not complete.
                let newline = data.firstIndex(of: AgentHistoryFileReader.newline)
                data = newline.map { data[data.index(after: $0)...] } ?? Data()
            }
            if let reply = last(in: data, of: session) { return .found(reply) }
            if start == 0 { break }
        }
        return .none
    }

    private static func last(in data: Data, of session: ChatSessionRef) -> ChatLastReply? {
        var reader = session.program.makeLineReader()
        // Only what decides the last reply: most of the time that one event.
        var recent: [ChatEvent] = []
        for (number, line) in data.split(separator: AgentHistoryFileReader.newline).enumerated() {
            withAutoreleasePool {
                guard let entry = AgentHistoryJSON.object(Data(line)) else { return }
                var events = ChatLineEvents(sessionID: session.sessionID, line: UInt64(number))
                reader.read(entry, into: &events)
                for event in events.events {
                    switch event.kind {
                    case .agentReply:
                        if case .viewCheck = recent.last?.kind {} else { recent.removeAll() }
                        recent.append(event)
                    case .viewCheck: recent.append(event)
                    // The next reply is an answer to it, and no corrected view.
                    case .userMessage, .peerMessage, .sessionBoundary:
                        guard case .viewCheck = recent.last?.kind else { continue }
                        recent.append(event)
                    default: continue
                    }
                }
            }
        }
        for event in ChatViewCorrection.applied(to: recent).reversed() {
            guard case .agentReply(let text) = event.kind else { continue }
            return ChatLastReply(text: text, timestamp: event.timestamp)
        }
        return nil
    }
}
