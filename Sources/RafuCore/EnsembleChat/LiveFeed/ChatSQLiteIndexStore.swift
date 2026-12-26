import Foundation
import SQLite3

/// Why the index cannot be used. No case carries a path or a value.
public enum ChatIndexStoreError: Error, Equatable, Sendable {
    case cannotOpen(code: Int32)
    case statementFailed(code: Int32)
    /// A newer Rafu made the database.
    case newerVersion(Int)
}

/// `ChatIndexStore` in one SQLite file. It opens the file on first use, and
/// makes it, and its folder, when they do not exist. Each value is a bound
/// parameter.
public actor ChatSQLiteIndexStore: ChatIndexStore, ChatResumeStore {
    private let databaseURL: URL
    private var connection: ChatIndexConnection?

    public init(databaseURL: URL) {
        self.databaseURL = databaseURL
    }

    public func sessions(boardID: UUID, cardID: UUID) throws -> [ChatIndexSession] {
        try open().rows(
            """
            SELECT program, session_id, file_path, read_offset, file_size, modified_at,
                first_seen_at, last_seen_at, superseded_by
            FROM chat_session WHERE board_id = ? AND card_id = ?
            ORDER BY first_seen_at, session_id
            """, [.text(boardID.uuidString), .text(cardID.uuidString)]
        ) { row in
            // A program that this Rafu does not know has no reader.
            guard let program = row.text(0).flatMap(ChatProgram.init(rawValue:)),
                let sessionID = row.text(1), let filePath = row.text(2)
            else { return nil }
            return ChatIndexSession(
                boardID: boardID, cardID: cardID, program: program, sessionID: sessionID,
                filePath: filePath, readOffset: row.integer(3), fileSize: row.integer(4),
                modifiedAt: row.date(5), firstSeenAt: row.date(6), lastSeenAt: row.date(7),
                supersededBy: row.text(8))
        }
    }

    public func save(_ session: ChatIndexSession) throws {
        try open().run(
            """
            INSERT OR REPLACE INTO chat_session (board_id, card_id, program, session_id,
                file_path, read_offset, file_size, modified_at, first_seen_at, last_seen_at,
                superseded_by)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(session.boardID.uuidString), .text(session.cardID.uuidString),
                .text(session.program.rawValue), .text(session.sessionID),
                .text(session.filePath), .integer(session.readOffset),
                .integer(session.fileSize), .date(session.modifiedAt),
                .date(session.firstSeenAt), .date(session.lastSeenAt),
                session.supersededBy.map { .text($0) } ?? .null,
            ])
    }

    public func readMark(boardID: UUID, cardID: UUID) throws -> ChatIndexReadMark? {
        try open().rows(
            """
            SELECT session_id, last_read_ordinal, unread_count
            FROM chat_read_mark WHERE board_id = ? AND card_id = ?
            """, [.text(boardID.uuidString), .text(cardID.uuidString)]
        ) { row in
            guard let sessionID = row.text(0) else { return nil }
            return ChatIndexReadMark(
                boardID: boardID, cardID: cardID, sessionID: sessionID,
                lastReadOrdinal: row.integer(1), unreadCount: Int(row.integer(2)))
        }.first
    }

    public func save(_ mark: ChatIndexReadMark) throws {
        try open().run(
            """
            INSERT OR REPLACE INTO chat_read_mark (board_id, card_id, session_id,
                last_read_ordinal, unread_count)
            VALUES (?, ?, ?, ?, ?)
            """,
            [
                .text(mark.boardID.uuidString), .text(mark.cardID.uuidString),
                .text(mark.sessionID), .integer(mark.lastReadOrdinal),
                .integer(Int64(mark.unreadCount)),
            ])
    }

    public func resumePointers(boardID: UUID) throws -> [ChatResumePointer] {
        try open().rows(
            """
            SELECT card_id, program, session_id, folder, account, saved_at
            FROM agent_resume WHERE board_id = ?
            """, [.text(boardID.uuidString)]
        ) { row in
            guard let cardID = row.text(0).flatMap(UUID.init(uuidString:)),
                let program = row.text(1).flatMap(ChatProgram.init(rawValue:)),
                let sessionID = row.text(2), let folder = row.text(3), let account = row.text(4)
            else { return nil }
            return ChatResumePointer(
                boardID: boardID, cardID: cardID, program: program, sessionID: sessionID,
                folder: folder, account: account, savedAt: row.date(5))
        }
    }

    public func save(_ pointer: ChatResumePointer) throws {
        try open().run(
            """
            INSERT OR REPLACE INTO agent_resume (board_id, card_id, program, session_id,
                folder, account, saved_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(pointer.boardID.uuidString), .text(pointer.cardID.uuidString),
                .text(pointer.program.rawValue), .text(pointer.sessionID),
                .text(pointer.folder), .text(pointer.account), .date(pointer.savedAt),
            ])
    }

    public func removeResumePointer(boardID: UUID, cardID: UUID, program: ChatProgram) throws {
        try open().run(
            "DELETE FROM agent_resume WHERE board_id = ? AND card_id = ? AND program = ?",
            [
                .text(boardID.uuidString), .text(cardID.uuidString), .text(program.rawValue),
            ])
    }

    public func removeBoard(_ boardID: UUID) throws {
        let connection = try open()
        try connection.transaction {
            for table in ["chat_session", "chat_read_mark", "agent_resume"] {
                try connection.run(
                    "DELETE FROM \(table) WHERE board_id = ?", [.text(boardID.uuidString)])
            }
        }
    }

    private func open() throws -> ChatIndexConnection {
        if let connection { return connection }
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let opened = try ChatIndexConnection(path: databaseURL.path(percentEncoded: false))
        // The rows hold file paths, so only the user may read them.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: databaseURL.path(percentEncoded: false))
        try opened.migrate()
        connection = opened
        return opened
    }
}

/// One open database. Used only inside the store actor.
private final class ChatIndexConnection {
    enum Value {
        case text(String)
        case integer(Int64)
        case real(Double)
        case null

        static func date(_ date: Date) -> Value { .real(date.timeIntervalSince1970) }
    }

    struct Row {
        let statement: OpaquePointer

        func text(_ column: Int32) -> String? {
            guard let bytes = sqlite3_column_text(statement, column) else { return nil }
            let count = Int(sqlite3_column_bytes(statement, column))
            return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
        }

        func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        func date(_ column: Int32) -> Date {
            Date(timeIntervalSince1970: sqlite3_column_double(statement, column))
        }
    }

    /// Tells SQLite to copy the bytes during the call.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let database: OpaquePointer

    init(path: String) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &opened, flags, nil)
        guard code == SQLITE_OK, let opened else {
            sqlite3_close_v2(opened)
            throw ChatIndexStoreError.cannotOpen(code: code)
        }
        sqlite3_busy_timeout(opened, 2_000)
        database = opened
    }

    deinit { sqlite3_close_v2(database) }

    func migrate() throws {
        try transaction {
            let version = try rows("PRAGMA user_version", []) { Int($0.integer(0)) }.first ?? 0
            guard version <= ChatIndexSchema.version else {
                throw ChatIndexStoreError.newerVersion(version)
            }
            guard version < ChatIndexSchema.version else { return }
            for statement in ChatIndexSchema.statements { try run(statement, []) }
            // A pragma takes no bound parameter. The value is a constant.
            try run("PRAGMA user_version = \(ChatIndexSchema.version)", [])
        }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE", [])
        do {
            try body()
            try run("COMMIT", [])
        } catch {
            try? run("ROLLBACK", [])
            throw error
        }
    }

    func run(_ sql: String, _ values: [Value]) throws {
        _ = try rows(sql, values) { _ -> Never? in nil }
    }

    func rows<Element>(
        _ sql: String, _ values: [Value], _ body: (Row) -> Element?
    ) throws -> [Element] {
        var prepared: OpaquePointer?
        let code = sqlite3_prepare_v2(database, sql, -1, &prepared, nil)
        guard code == SQLITE_OK, let statement = prepared else {
            throw ChatIndexStoreError.statementFailed(code: code)
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in zip(Int32(1)..., values) {
            let code =
                switch value {
                case .text(let text):
                    sqlite3_bind_text(
                        statement, index, text, Int32(text.utf8.count), Self.transient)
                case .integer(let number): sqlite3_bind_int64(statement, index, number)
                case .real(let number): sqlite3_bind_double(statement, index, number)
                case .null: sqlite3_bind_null(statement, index)
                }
            guard code == SQLITE_OK else {
                throw ChatIndexStoreError.statementFailed(code: code)
            }
        }
        var result: [Element] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let element = body(Row(statement: statement)) { result.append(element) }
            case SQLITE_DONE:
                return result
            case let code:
                throw ChatIndexStoreError.statementFailed(code: code)
            }
        }
    }
}
