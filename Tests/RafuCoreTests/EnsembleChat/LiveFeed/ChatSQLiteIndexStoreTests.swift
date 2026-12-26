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

    @Test("The mark of a new conversation takes the place of the pointer")
    func forgottenPointer() async throws {
        let fixture = Fixture()
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        let (board, card) = (UUID(), UUID())
        let time = Date(timeIntervalSince1970: 5)
        try await store.save(
            ChatResumePointer(
                boardID: board, cardID: card, program: .codex, sessionID: "a", folder: "/work",
                account: ChatResumePointer.defaultAccount, savedAt: time))
        let mark = ChatResumePointer.forgotten(
            boardID: board, cardID: card, program: .codex, savedAt: time)
        try await store.save(mark)
        #expect(try await store.resumePointers(boardID: board) == [mark])
        #expect(mark.isForgotten)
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

    private func pointer(
        board: UUID, card: UUID, id: String, program: ChatProgram = .codex
    ) -> ChatResumePointer {
        ChatResumePointer(
            boardID: board, cardID: card, program: program, sessionID: id, folder: "/work/é'",
            account: ChatResumePointer.defaultAccount, savedAt: Date(timeIntervalSince1970: 5))
    }

    @Test("A card has one last conversation for each program, and it goes with its board")
    func resumePointers() async throws {
        let fixture = Fixture()
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        let (board, copy, card) = (UUID(), UUID(), UUID())
        try await store.save(pointer(board: board, card: card, id: "old"))
        try await store.save(pointer(board: board, card: card, id: "new"))
        try await store.save(pointer(board: board, card: card, id: "c", program: .claudeCode))
        // A copy of the board has the same card ids.
        #expect(try await store.resumePointers(boardID: copy).isEmpty)
        let again = ChatSQLiteIndexStore(databaseURL: fixture.database)
        let rows = try await again.resumePointers(boardID: board)
        #expect(Set(rows.map(\.sessionID)) == ["new", "c"])
        #expect(rows.contains(pointer(board: board, card: card, id: "new")))
        try await again.removeResumePointer(boardID: board, cardID: card, program: .codex)
        #expect(try await again.resumePointers(boardID: board).map(\.sessionID) == ["c"])
        try await store.save(pointer(board: copy, card: card, id: "kept"))
        try await store.removeBoard(board)
        #expect(try await store.resumePointers(boardID: board).isEmpty)
        #expect(try await store.resumePointers(boardID: copy).count == 1)
    }

    @Test("An index of version 1 keeps its rows and gets the new table")
    func migratesFromVersionOne() async throws {
        let fixture = Fixture()
        let (board, card) = (UUID(), UUID())
        let old = session(board: board, card: card, id: "a", seen: 1)
        do {
            let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
            try await store.save(old)
        }
        var database: OpaquePointer?
        let path = fixture.database.path(percentEncoded: false)
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        #expect(
            sqlite3_exec(
                database, "DROP TABLE agent_resume; PRAGMA user_version = 1", nil, nil, nil)
                == SQLITE_OK)
        sqlite3_close_v2(database)
        let store = ChatSQLiteIndexStore(databaseURL: fixture.database)
        #expect(try await store.sessions(boardID: board, cardID: card) == [old])
        try await store.save(pointer(board: board, card: card, id: "a"))
        #expect(try await store.resumePointers(boardID: board).count == 1)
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
