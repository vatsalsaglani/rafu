import Foundation
import Synchronization

/// The live feed of one session file: `ChatFileTail` for the bytes and the
/// program's `ChatLineReader` for the events.
///
/// - A file that does not exist yet gives no update and no problem. The feed
///   starts when the program writes it.
/// - An unreadable file, or a symbolic link, gives `.problem(.fileUnreadable)`
///   and then the stream ends.
/// - The feed never gives `.sessionChanged`. It follows one file; the caller
///   finds a new session and makes a new source.
/// - `ChatEvent.order` rises in this file only. The caller numbers the events
///   again when it joins two sessions.
///
/// Each call of `updates()` reads on its own, from the start offset. The stream
/// pulls: the next read starts when the consumer asks for the next update.
public final class ChatFileSource: ChatSource {
    public let session: ChatSessionRef
    public var program: ChatProgram { session.program }
    public var capabilities: ChatCapabilities { .verified(for: session.program) }

    private let startOffset: Int64
    private let limits: ChatFileTail.Limits
    private let position: ChatReadPosition
    /// The file is the file of a subagent.
    private let isSubagent: Bool

    init(
        session: ChatSessionRef, startOffset: Int64,
        limits: ChatFileTail.Limits = ChatFileTail.Limits(), isSubagent: Bool = false
    ) {
        self.isSubagent = isSubagent
        self.session = session
        self.startOffset = max(startOffset, 0)
        self.limits = limits
        position = ChatReadPosition(self.startOffset)
    }

    /// The byte after the last line in the updates so far, for
    /// `ChatIndexSession.readOffset`. Right when the consumer has just received
    /// an update.
    public var readOffset: Int64 { position.value }

    public func updates() -> AsyncStream<ChatSourceUpdate> {
        let feed = ChatFileFeed(
            session: session, startOffset: startOffset, limits: limits, position: position,
            isSubagent: isSubagent)
        return AsyncStream { await feed.next() }
    }
}

public struct ChatFileSourceFactory: ChatSourceMaking {
    private let follows: Bool

    /// - Parameter follows: False makes sources whose stream ends at the end of
    ///   the file, and that watch nothing.
    public init(follows: Bool = true) { self.follows = follows }

    public func source(for session: ChatSessionRef, startOffset: Int64) -> any ChatSource {
        ChatFileSource(
            session: session, startOffset: startOffset, limits: .init(follows: follows))
    }
}

final class ChatReadPosition: Sendable {
    private let offset: Mutex<Int64>

    init(_ value: Int64) { offset = Mutex(value) }

    var value: Int64 {
        get { offset.withLock { $0 } }
        set { offset.withLock { $0 = newValue } }
    }
}

/// The state of one `updates()` stream.
private actor ChatFileFeed {
    /// With this many lines and no JSON object, the file is not one Rafu knows.
    private static let unknownLineLimit = 20

    private let session: ChatSessionRef
    private let tail: ChatFileTail
    private let position: ChatReadPosition
    private let isSubagent: Bool
    private var reader: any ChatLineReader
    private var unknownLines = 0
    private var knowsFormat = false

    init(
        session: ChatSessionRef, startOffset: Int64, limits: ChatFileTail.Limits,
        position: ChatReadPosition, isSubagent: Bool
    ) {
        self.isSubagent = isSubagent
        self.session = session
        self.position = position
        tail = ChatFileTail(fileURL: session.fileURL, startOffset: startOffset, limits: limits)
        reader = Self.makeReader(for: session.program, isSubagent: isSubagent)
    }

    private static func makeReader(
        for program: ChatProgram, isSubagent: Bool
    ) -> any ChatLineReader {
        switch program {
        case .claudeCode: ClaudeCodeChatReader(isSubagent: isSubagent)
        case .codex: CodexChatReader(isSubagent: isSubagent)
        case .antigravity: AntigravityChatReader()
        case .grokBuild: GrokChatReader(isSubagent: isSubagent)
        }
    }

    func next() async -> ChatSourceUpdate? {
        while let output = await tail.next() {
            switch output {
            case .reset:
                reader = Self.makeReader(for: session.program, isSubagent: isSubagent)
                unknownLines = 0
                knowsFormat = false
                position.value = 0
                return .reset
            case .failed:
                return .problem(.fileUnreadable)
            case .lines(let lines, let endOffset):
                let events = lines.flatMap(events(of:))
                position.value = endOffset
                if !events.isEmpty { return .appended(events) }
                if !knowsFormat, unknownLines >= Self.unknownLineLimit {
                    // Say it one time.
                    knowsFormat = true
                    return .problem(.formatNotRecognized)
                }
            }
        }
        return nil
    }

    private func events(of line: ChatFileTail.Line) -> [ChatEvent] {
        withAutoreleasePool {
            guard let entry = AgentHistoryJSON.object(line.data) else {
                unknownLines += 1
                return []
            }
            knowsFormat = true
            var events = ChatLineEvents(sessionID: session.sessionID, line: line.number)
            reader.read(entry, into: &events)
            guard line.isBeforeStart else { return events.events }
            // The reader gives the model one time, so the later lines do not have it.
            return events.events.filter { if case .settings = $0.kind { true } else { false } }
        }
    }
}
