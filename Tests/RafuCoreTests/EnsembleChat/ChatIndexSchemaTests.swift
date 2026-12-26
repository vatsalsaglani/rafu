import Foundation
import SQLite3
import Testing

@testable import RafuCore

@Suite("Ensemble Chat index")
struct ChatIndexSchemaTests {
    private static let forbidden: Set = ["text", "body", "content", "title", "preview"]

    /// Runs the schema in an in-memory database and reads the real columns.
    private func columns(of table: String) throws -> [String] {
        var database: OpaquePointer?
        defer { sqlite3_close_v2(database) }
        try #require(sqlite3_open(":memory:", &database) == SQLITE_OK)
        for statement in ChatIndexSchema.statements {
            try #require(sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK)
        }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        try #require(
            sqlite3_prepare_v2(
                database, "SELECT name FROM pragma_table_info('\(table)') ORDER BY cid", -1,
                &query, nil) == SQLITE_OK)
        var names: [String] = []
        while sqlite3_step(query) == SQLITE_ROW {
            names.append(String(cString: try #require(sqlite3_column_text(query, 0))))
        }
        return names
    }

    @Test("The tables have only these columns, and none for message text")
    func columnsHoldNoText() throws {
        let session = try columns(of: "chat_session")
        let mark = try columns(of: "chat_read_mark")
        #expect(
            session == [
                "board_id", "card_id", "program", "session_id", "file_path", "read_offset",
                "file_size", "modified_at", "first_seen_at", "last_seen_at", "superseded_by",
            ])
        #expect(
            mark == ["board_id", "card_id", "session_id", "last_read_ordinal", "unread_count"])
        let resume = try columns(of: "agent_resume")
        #expect(
            resume == [
                "board_id", "card_id", "program", "session_id", "folder", "account", "saved_at",
            ])
        #expect(Self.forbidden.isDisjoint(with: session + mark + resume))
        #expect(ChatIndexSchema.statements.count == 3)
    }

    @Test("The row types have one field for each column, and none for message text")
    func rowsHoldNoText() throws {
        let session = ChatIndexSession(
            boardID: UUID(), cardID: UUID(), program: .codex, sessionID: "s", filePath: "/f",
            readOffset: 0, fileSize: 0, modifiedAt: .now, firstSeenAt: .now, lastSeenAt: .now)
        let mark = ChatIndexReadMark(
            boardID: UUID(), cardID: UUID(), sessionID: "s", lastReadOrdinal: 0, unreadCount: 0)
        let sessionFields = Mirror(reflecting: session).children.compactMap(\.label)
        let markFields = Mirror(reflecting: mark).children.compactMap(\.label)
        #expect(sessionFields.count == (try columns(of: "chat_session").count))
        #expect(markFields.count == (try columns(of: "chat_read_mark").count))
        let pointer = ChatResumePointer(
            boardID: UUID(), cardID: UUID(), program: .codex, sessionID: "s", folder: "/f",
            account: ChatResumePointer.defaultAccount, savedAt: .now)
        let pointerFields = Mirror(reflecting: pointer).children.compactMap(\.label)
        #expect(pointerFields.count == (try columns(of: "agent_resume").count))
        #expect(Self.forbidden.isDisjoint(with: sessionFields + markFields + pointerFields))
    }
}
