import Foundation

/// The newest model and effort in a session file, for a place that shows no
/// conversation. It reads the end of the file one time and watches nothing.
public enum ChatSessionSettings {
    /// The model is in most turns, so the first part is nearly always enough.
    static let tailBytes = [256 << 10, 4 << 20]

    @concurrent
    public static func newest(in session: ChatSessionRef) async -> ChatAgentSettings? {
        read(session)
    }

    static func read(_ session: ChatSessionRef) -> ChatAgentSettings? {
        let path = session.fileURL.path(percentEncoded: false)
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        // It owns the descriptor and closes it.
        let file = ChatFileWatch(descriptor: descriptor, signal: nil)
        guard let status = file.status(), status.isRegularFile else { return nil }
        for bytes in tailBytes {
            guard !Task.isCancelled else { return nil }
            let start = max(0, status.size - Int64(bytes))
            guard let data = file.read(count: Int(status.size - start), at: start) else {
                return nil
            }
            if let settings = newest(in: data, startsAtLine: start == 0, of: session) {
                return settings
            }
            if start == 0 { return nil }
        }
        return nil
    }

    private static func newest(in data: Data, startsAtLine: Bool, of session: ChatSessionRef)
        -> ChatAgentSettings?
    {
        var lines = data.split(separator: AgentHistoryFileReader.newline)
        // The first part can be the end of a line.
        if !startsAtLine, !lines.isEmpty { lines.removeFirst() }
        var reader = reader(session.program)
        var newest: ChatAgentSettings?
        for line in lines {
            withAutoreleasePool {
                guard let entry = AgentHistoryJSON.object(Data(line)) else { return }
                var events = ChatLineEvents(sessionID: session.sessionID, line: 0)
                reader.read(entry, into: &events)
                for event in events.events {
                    if case .settings(let settings) = event.kind { newest = settings }
                }
            }
        }
        return newest
    }

    private static func reader(_ program: ChatProgram) -> any ChatLineReader {
        switch program {
        case .claudeCode: ClaudeCodeChatReader(isSubagent: false)
        case .codex: CodexChatReader(isSubagent: false)
        case .antigravity: AntigravityChatReader()
        case .grokBuild: GrokChatReader(isSubagent: false)
        }
    }
}
