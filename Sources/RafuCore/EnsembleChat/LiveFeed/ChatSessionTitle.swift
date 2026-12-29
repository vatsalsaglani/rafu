import Foundation

/// The title of a conversation, as its program recorded it. It is text from a
/// file: one line, cleaned and cut as in Agent History. Never log or save it.
public struct ChatSessionTitle: Equatable, Sendable {
    /// The name that the user or the program gave.
    public private(set) var given: String?
    /// The text in its place while the conversation has no such name.
    public private(set) var fallback: String?

    /// Empty texts are the same as nil.
    public init(given: String? = nil, fallback: String? = nil) {
        self.given = given.flatMap(Self.clean)
        self.fallback = fallback.flatMap(Self.clean)
    }

    public var text: String? { given ?? fallback }

    /// Takes the parts that `newer` has.
    public mutating func update(with newer: ChatSessionTitle) {
        given = newer.given ?? given
        fallback = newer.fallback ?? fallback
    }

    private static func clean(_ text: String) -> String? {
        let line = AgentHistoryText.singleLine(text, limit: AgentHistoryEntryText.titleLimit)
        return line.isEmpty ? nil : AgentHistoryJSON.native(line)
    }
}

extension ChatSessionTitle: ChatRedactedDescription {
    public var redactedSummary: String { "ChatSessionTitle" }
}

/// Reads the title of one session, with one small read, and watches nothing.
///
/// Checked on 2026-12-29, shapes only:
/// - Claude Code: the lines `custom-title` (`customTitle`) and `ai-title`
///   (`aiTitle`) of the session file. It repeats them, and in 20 real files the
///   last one was always in the last 64 KB.
/// - Codex: `thread_name` in `session_index.jsonl`. Rafu itself names each thread
///   that it prepares "Rafu terminal", so that name says nothing. Then the title
///   is the first text of the user. It starts about 200 KB into the file.
/// - Grok Build: `title` in `meta.json`.
/// - Antigravity: `title`, then `preview`, in its database.
extension ChatSessionTitle {
    static let claudeTailBytes = 256 << 10
    static let codexHeadBytes = 512 << 10
    /// `CanvasCodexRPC` gives this name.
    static let preparedCodexName = "Rafu terminal"

    /// Nil when the session has no title, or when Rafu cannot read it.
    @concurrent
    public static func current(
        of session: ChatSessionRef, locations: AgentHistoryLocations
    ) async -> ChatSessionTitle? {
        read(session, locations: locations)
    }

    static func read(_ session: ChatSessionRef, locations: AgentHistoryLocations)
        -> ChatSessionTitle?
    {
        let title =
            switch session.program {
            case .claudeCode: claude(session.fileURL)
            case .codex: codex(session, index: locations.codexSessionIndexFile)
            case .antigravity:
                antigravity(session.sessionID, database: locations.antigravitySummariesDatabase)
            case .grokBuild:
                ChatSessionTitle(
                    given: locations.grokSessionsDirectory.flatMap {
                        GrokHistoryIndex.meta(sessionID: session.sessionID, sessionsDirectory: $0)
                    }?.title)
            }
        return title.text == nil ? nil : title
    }

    // MARK: Claude Code

    /// What one line of a session file says about the title. A title of the user
    /// wins over one of the program.
    init?(claudeLine entry: [String: Any]) {
        switch AgentHistoryJSON.string(entry["type"]) {
        case "custom-title": self.init(given: AgentHistoryJSON.string(entry["customTitle"]))
        case "ai-title": self.init(fallback: AgentHistoryJSON.string(entry["aiTitle"]))
        default: return nil
        }
        if text == nil { return nil }
    }

    private static func claude(_ file: URL) -> ChatSessionTitle {
        var title = ChatSessionTitle()
        let mark = Data("-title\"".utf8)
        for line in lines(of: file, bytes: claudeTailBytes, atEnd: true)
        where line.range(of: mark) != nil {
            if let newer = AgentHistoryJSON.object(line).flatMap(ChatSessionTitle.init(claudeLine:))
            {
                title.update(with: newer)
            }
        }
        return title
    }

    // MARK: Codex

    private static func codex(_ session: ChatSessionRef, index: URL) -> ChatSessionTitle {
        let name = (try? CodexSessionIndex.load(index: index))?[session.sessionID]
        if let name, name.caseInsensitiveCompare(preparedCodexName) != .orderedSame {
            return ChatSessionTitle(given: name)
        }
        // The reader of the chat knows what the user did not type.
        var reader = CodexChatReader(isSubagent: false)
        for line in lines(of: session.fileURL, bytes: codexHeadBytes, atEnd: false) {
            guard let entry = AgentHistoryJSON.object(line) else { continue }
            var events = ChatLineEvents(sessionID: session.sessionID, line: 0)
            reader.read(entry, into: &events)
            for case .userMessage(let text, _) in events.events.map(\.kind) {
                let title = ChatSessionTitle(fallback: text)
                if title.text != nil { return title }
            }
        }
        return ChatSessionTitle()
    }

    // MARK: Antigravity

    private static func antigravity(_ id: String, database: URL?) -> ChatSessionTitle {
        guard let database,
            let row = try? AntigravityHistoryIndex.read(
                databaseURL: database, limit: 1, conversationID: id
            ).rows.first
        else { return ChatSessionTitle() }
        return ChatSessionTitle(given: row.title, fallback: row.preview)
    }

    /// The complete lines in the first or the last part of a regular file.
    private static func lines(of url: URL, bytes: Int, atEnd: Bool) -> [Data] {
        let descriptor = Darwin.open(
            url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return [] }
        // It owns the descriptor and closes it.
        let file = ChatFileWatch(descriptor: descriptor, signal: nil)
        guard let status = file.status(), status.isRegularFile else { return [] }
        let start = atEnd ? max(0, status.size - Int64(bytes)) : 0
        guard let data = file.read(count: bytes, at: start) else { return [] }
        return AgentHistoryFileReader.lines(in: data, dropFirst: start > 0, dropLast: true)
    }
}
