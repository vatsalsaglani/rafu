import Foundation

/// The SQLite index of Ensemble Chat: which session files belong to an agent,
/// how far Rafu read them, and what the user has read.
///
/// No column holds message text, a title or a preview. Keep it so.
public enum ChatIndexSchema {
    /// Kept in `PRAGMA user_version`.
    public static let version = 1

    /// The statements that make an empty index, in order. Times are seconds
    /// since 1970.
    public static let statements = [
        """
        CREATE TABLE IF NOT EXISTS chat_session (
            board_id TEXT NOT NULL,
            card_id TEXT NOT NULL,
            program TEXT NOT NULL,
            session_id TEXT NOT NULL,
            file_path TEXT NOT NULL,
            read_offset INTEGER NOT NULL,
            file_size INTEGER NOT NULL,
            modified_at REAL NOT NULL,
            first_seen_at REAL NOT NULL,
            last_seen_at REAL NOT NULL,
            superseded_by TEXT,
            PRIMARY KEY (board_id, card_id, program, session_id)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS chat_read_mark (
            board_id TEXT NOT NULL,
            card_id TEXT NOT NULL,
            session_id TEXT NOT NULL,
            last_read_ordinal INTEGER NOT NULL,
            unread_count INTEGER NOT NULL,
            PRIMARY KEY (board_id, card_id)
        )
        """,
    ]
}

/// One row of `chat_session`.
public struct ChatIndexSession: Equatable, Sendable {
    public let boardID: UUID
    public let cardID: UUID
    public let program: ChatProgram
    public let sessionID: String
    public let filePath: String
    /// The byte after the last line that Rafu read.
    public var readOffset: Int64
    public var fileSize: Int64
    public var modifiedAt: Date
    public let firstSeenAt: Date
    public var lastSeenAt: Date
    /// The id of the session that took the place of this one after `/clear`.
    public var supersededBy: String?

    public init(
        boardID: UUID,
        cardID: UUID,
        program: ChatProgram,
        sessionID: String,
        filePath: String,
        readOffset: Int64,
        fileSize: Int64,
        modifiedAt: Date,
        firstSeenAt: Date,
        lastSeenAt: Date,
        supersededBy: String? = nil
    ) {
        self.boardID = boardID
        self.cardID = cardID
        self.program = program
        self.sessionID = sessionID
        self.filePath = filePath
        self.readOffset = readOffset
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.supersededBy = supersededBy
    }
}

/// One row of `chat_read_mark`.
public struct ChatIndexReadMark: Equatable, Sendable {
    public let boardID: UUID
    public let cardID: UUID
    /// The session that `lastReadOrdinal` counts in. Line numbers start again
    /// after `/clear`, so the number alone does not name a line.
    public var sessionID: String
    /// `ChatEvent.ID.line` of the last event the user saw.
    public var lastReadOrdinal: Int64
    public var unreadCount: Int

    public init(
        boardID: UUID, cardID: UUID, sessionID: String, lastReadOrdinal: Int64, unreadCount: Int
    ) {
        self.boardID = boardID
        self.cardID = cardID
        self.sessionID = sessionID
        self.lastReadOrdinal = lastReadOrdinal
        self.unreadCount = unreadCount
    }
}

public protocol ChatIndexStore: Sendable {
    /// The sessions of one agent card, the first seen first.
    func sessions(boardID: UUID, cardID: UUID) async throws -> [ChatIndexSession]
    /// Adds the row, or replaces the row with the same key.
    func save(_ session: ChatIndexSession) async throws
    func readMark(boardID: UUID, cardID: UUID) async throws -> ChatIndexReadMark?
    func save(_ mark: ChatIndexReadMark) async throws
    /// Removes each row of a board that the user deleted.
    func removeBoard(_ boardID: UUID) async throws
}
