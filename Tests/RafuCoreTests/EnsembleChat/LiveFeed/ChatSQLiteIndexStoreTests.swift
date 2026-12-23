import Foundation
import SQLite3
import Testing

@testable import RafuCore

@Suite("Ensemble Chat index store")
struct ChatSQLiteIndexStoreTests {
    private final class Fixture {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "chat-index-\(UUID().uuidString)", directoryHint: .isDirectory)
        var database: URL { folder.appending(path: "sub/index.sqlite") }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    private func session(
        board: UUID, card: UUID, id: String, seen: TimeInterval, path: String = "/work/a.jsonl"
    ) -> ChatIndexSession {
        ChatIndexSession(
            boardID: board, cardID: card, program: .codex, sessionID: id, filePath: path,
            readOffset: 1 << 40, fileSize: 1 << 41, modifiedAt: Date(timeIntervalSince1970: 1),
            firstSeenAt: Date(timeIntervalSince1970: seen),
            lastSeenAt: Date(timeIntervalSince1970: seen + 1))
    }

    @Test("Rows come back equal from a second store, the first seen first")
    func roundTrip() async throws {
        let fixture = Fixture()
        let (board, card) = (UUID(), UUID())
        let later = session(board: board, card: card, id: "b", seen: 20)
        // The path is a value and never a part of the statement.
        var first = session(
            board: board, card: card, id: "a", seen: 10, path: "/work/é'); DROP TABLE x;--")
        var mark = ChatIndexReadMark(
            boardID: board, cardID: card, sessionID: "b", lastReadOrdinal: 7, unreadCount: 2)
        do {
            let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
            try await store.save(later)
            try await store.save(first)
            first.supersededBy = "b"
            first.readOffset = 5
            try await store.save(first)
            #expect(try await store.readMark(boardID: board, cardID: card) == nil)
            try await store.save(mark)
            mark.unreadCount = 0
            try await store.save(mark)
        }
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        #expect(try await store.sessions(boardID: board, cardID: card) == [first, later])
        #expect(try await store.sessions(boardID: board, cardID: UUID()).isEmpty)
        #expect(try await store.readMark(boardID: board, cardID: card) == mark)
    }

    @Test("Removing a board keeps the other boards")
    func removeBoard() async throws {
        let fixture = Fixture()
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        let (gone, kept, card) = (UUID(), UUID(), UUID())
        for board in [gone, kept] {
            try await store.save(session(board: board, card: card, id: "a", seen: 1))
            try await store.save(
                ChatIndexReadMark(
                    boardID: board, cardID: card, sessionID: "a", lastReadOrdinal: 0,
                    unreadCount: 0))
        }
        try await store.removeBoard(gone)
        #expect(try await store.sessions(boardID: gone, cardID: card).isEmpty)
        #expect(try await store.readMark(boardID: gone, cardID: card) == nil)
        #expect(try await store.sessions(boardID: kept, cardID: card).count == 1)
        #expect(try await store.readMark(boardID: kept, cardID: card) != nil)
    }

    @Test("Only the user can read the file")
    func permissions() async throws {
        let fixture = Fixture()
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        _ = try await store.sessions(boardID: UUID(), cardID: UUID())
        let attributes = try FileManager.default.attributesOfItem(
            atPath: fixture.database.path(percentEncoded: false))
        #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test("An index from a newer Rafu is refused and not changed")
    func newerVersion() async throws {
        let fixture = Fixture()
        try FileManager.default.createDirectory(
            at: fixture.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        var database: OpaquePointer?
        let path = fixture.database.path(percentEncoded: false)
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        sqlite3_exec(database, "PRAGMA user_version = 99", nil, nil, nil)
        sqlite3_close_v2(database)
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        await #expect(throws: ChatIndexStoreError.newerVersion(99)) {
            _ = try await store.sessions(boardID: UUID(), cardID: UUID())
        }
    }
}
