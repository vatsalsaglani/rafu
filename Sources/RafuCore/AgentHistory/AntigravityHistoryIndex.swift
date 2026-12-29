import Foundation
import SQLite3

/// One top-level conversation row of the Antigravity summaries index. Text
/// columns are already cut to their byte limits.
struct AntigravityHistoryRow: Equatable, Sendable {
    let conversationID: String
    let title: String
    let preview: String
    let stepCount: Int
    let lastModifiedTime: String
    let workspaceURIs: String
}

/// Reads `~/.gemini/antigravity-cli/conversation_summaries.db`, read-only.
///
/// The database is a private vendor format (checked with `agy` 1.5.20,
/// `PRAGMA user_version` 3). Rafu opens it only through the URI
/// `file:<path>?immutable=1` with `SQLITE_OPEN_READONLY | SQLITE_OPEN_URI`:
/// that form takes no lock and creates no `-shm` or `-wal` file. The cost is
/// that SQLite does not read the `-wal` file, so the newest conversations can
/// be absent until `agy` writes a checkpoint. A plain read-only open is not
/// used: on a write-ahead-log database it can create `-shm` and lock.
///
/// Any failure (absent file, not a database, a changed schema, a torn read
/// while `agy` writes) gives no rows and a typed reason. Only cancellation
/// throws, so the other providers of the same scan are not affected.
enum AntigravityHistoryIndex {
    enum Failure: String, Equatable, Sendable {
        /// No database file at the path.
        case missing
        /// SQLite could not open the file.
        case cannotOpen
        /// The fixed query does not prepare: not a database, or the vendor
        /// changed the table.
        case unsupportedFormat
        /// A step failed while reading rows.
        case readError
    }

    struct Result: Equatable, Sendable {
        let rows: [AntigravityHistoryRow]
        /// `PRAGMA user_version`, kept for diagnostics only. Rafu does not
        /// refuse a database on this number alone.
        let userVersion: Int?
        let failure: Failure?
    }

    static let titleByteLimit = 2_048
    static let previewByteLimit = 2_048
    static let workspaceURIsByteLimit = 8_192
    static let conversationIDByteLimit = 256
    static let timeByteLimit = 64

    /// One fixed statement. The bound values are the row limit and one
    /// conversation id, or `NULL` for all of them.
    static let query = """
        SELECT conversation_id, title, preview, step_count, last_modified_time, workspace_uris \
        FROM conversation_summaries \
        WHERE nesting_depth = 0 AND parent_conversation_id = '' AND step_count > 0 \
        AND app_data_dir = 'antigravity-cli' \
        AND (?2 IS NULL OR conversation_id = ?2) \
        ORDER BY last_modified_time DESC LIMIT ?1
        """

    static func read(databaseURL: URL, limit: Int, conversationID: String? = nil) throws -> Result {
        let path = databaseURL.standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
            !isDirectory.boolValue
        else {
            return Result(rows: [], userVersion: nil, failure: .missing)
        }
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2(immutableURI(forPath: path), &database, flags, nil) == SQLITE_OK,
            let database
        else {
            if database != nil { sqlite3_close_v2(database) }
            return Result(rows: [], userVersion: nil, failure: .cannotOpen)
        }
        defer { sqlite3_close_v2(database) }

        let version = userVersion(database)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
            let statement
        else {
            if statement != nil { sqlite3_finalize(statement) }
            return Result(rows: [], userVersion: version, failure: .unsupportedFormat)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int64(statement, 1, Int64(max(limit, 0))) == SQLITE_OK else {
            return Result(rows: [], userVersion: version, failure: .readError)
        }

        if let conversationID {
            // SQLite makes a copy (`SQLITE_TRANSIENT`).
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 2, conversationID, -1, copy) == SQLITE_OK else {
                return Result(rows: [], userVersion: version, failure: .readError)
            }
        }

        var rows: [AntigravityHistoryRow] = []
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard
                    let id = text(statement, 0, limit: conversationIDByteLimit),
                    !id.isEmpty
                else { continue }
                rows.append(
                    AntigravityHistoryRow(
                        conversationID: id,
                        title: text(statement, 1, limit: titleByteLimit) ?? "",
                        preview: text(statement, 2, limit: previewByteLimit) ?? "",
                        stepCount: Int(sqlite3_column_int64(statement, 3)),
                        lastModifiedTime: text(statement, 4, limit: timeByteLimit) ?? "",
                        workspaceURIs: text(statement, 5, limit: workspaceURIsByteLimit) ?? ""))
            case SQLITE_DONE:
                return Result(rows: rows, userVersion: version, failure: nil)
            default:
                return Result(rows: [], userVersion: version, failure: .readError)
            }
        }
    }

    /// `file:<percent-encoded path>?immutable=1`. `%`, `?`, `#`, spaces and
    /// every other character outside the URI path set are encoded, so a
    /// folder name can never add a URI parameter.
    static func immutableURI(forPath path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "%?#;=&")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return "file:\(encoded)?immutable=1"
    }

    private static func userVersion(_ database: OpaquePointer) -> Int? {
        var statement: OpaquePointer?
        guard
            sqlite3_prepare_v2(database, "PRAGMA user_version", -1, &statement, nil)
                == SQLITE_OK, let statement
        else {
            if statement != nil { sqlite3_finalize(statement) }
            return nil
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// The column as UTF-8 text, cut to `limit` bytes before it becomes a
    /// `String` (a cut in the middle of a character is repaired by the
    /// decoder). `nil` for SQL `NULL`.
    private static func text(_ statement: OpaquePointer, _ column: Int32, limit: Int) -> String? {
        guard let bytes = sqlite3_column_text(statement, column) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, column))
        let kept = min(count, limit)
        let buffer = UnsafeBufferPointer(start: bytes, count: kept)
        return String(decoding: buffer, as: UTF8.self)
    }
}
