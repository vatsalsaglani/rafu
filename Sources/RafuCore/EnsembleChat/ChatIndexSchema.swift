import Foundation

/// The SQLite index of Ensemble Chat: which session files belong to an agent,
/// how far Rafu read them, what the user has read, and which conversation a
/// start of the agent continues.
///
/// No column holds message text, a title or a preview. Keep it so.
public enum ChatIndexSchema {
    /// Kept in `PRAGMA user_version`.
    public static let version = 2

    /// The statements that make an empty index, in order. They also bring an
    /// older index to this version, so each one must do nothing when its table
    /// is there. Times are seconds since 1970.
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
        // Version 2.
        """
        CREATE TABLE IF NOT EXISTS agent_resume (
            board_id TEXT NOT NULL,
            card_id TEXT NOT NULL,
            program TEXT NOT NULL,
            session_id TEXT NOT NULL,
            folder TEXT NOT NULL,
            account TEXT NOT NULL,
            saved_at REAL NOT NULL,
            PRIMARY KEY (board_id, card_id, program)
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

/// One row of `agent_resume`: the last conversation of one program in one card.
public struct ChatResumePointer: Equatable, Sendable {
    /// `account` for the program's own default folder.
    public static let defaultAccount = "default"

    public let boardID: UUID
    public let cardID: UUID
    public let program: ChatProgram
    public let sessionID: String
    /// The absolute folder of the shell that started the program.
    public let folder: String
    /// The id of the agent profile, or `defaultAccount`.
    public let account: String
    public let savedAt: Date

    public init(
        boardID: UUID, cardID: UUID, program: ChatProgram, sessionID: String, folder: String,
        account: String, savedAt: Date
    ) {
        self.boardID = boardID
        self.cardID = cardID
        self.program = program
        self.sessionID = sessionID
        self.folder = folder
        self.account = account
        self.savedAt = savedAt
    }

    /// A row with no session id: the user started a new conversation here, so an
    /// older session of the index must not come back.
    public static func forgotten(
        boardID: UUID, cardID: UUID, program: ChatProgram, savedAt: Date
    ) -> ChatResumePointer {
        ChatResumePointer(
            boardID: boardID, cardID: cardID, program: program, sessionID: "", folder: "",
            account: defaultAccount, savedAt: savedAt)
    }

    public var isForgotten: Bool { sessionID.isEmpty }

    /// The time alone is no reason to write the row again.
    public func names(_ other: ChatResumePointer) -> Bool {
        sessionID == other.sessionID && folder == other.folder && account == other.account
    }
}

/// Keeps which conversation a start continues.
public protocol ChatResumeStore: Sendable {
    /// The pointers of a board, for all its cards.
    func resumePointers(boardID: UUID) async throws -> [ChatResumePointer]
    /// Adds the row, or replaces the row of the same card and program.
    func save(_ pointer: ChatResumePointer) async throws
    func removeResumePointer(boardID: UUID, cardID: UUID, program: ChatProgram) async throws
    /// Removes each row of a board that the user deleted.
    func removeBoard(_ boardID: UUID) async throws
}
