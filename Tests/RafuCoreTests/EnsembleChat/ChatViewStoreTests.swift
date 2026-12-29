import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuCore

@Suite("The store of rich views")
struct ChatViewStoreTests {
    /// A clock that a test moves.
    private final class Clock: Sendable {
        private let time = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        var now: Date { time.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    }

    private static let day: TimeInterval = 24 * 3_600
    private static let spec = #"{"elements":{"r":{"type":"Text"}},"root":"r"}"#

    private let folder: URL
    private let root: URL
    private let clock = Clock()
    private let place = ChatViewPlace(board: UUID(), card: UUID())

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-chat-views-\(UUID().uuidString)", directoryHint: .isDirectory)
        root = folder.appending(path: ChatViewStore.folderName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func clean() { try? FileManager.default.removeItem(at: folder) }

    private func store(_ change: (inout ChatViewStorePolicy) -> Void = { _ in }) -> ChatViewStore {
        var policy = ChatViewStorePolicy()
        change(&policy)
        return ChatViewStore(root: root, policy: policy, now: { [clock] in clock.now })
    }

    private func make(
        _ store: ChatViewStore, at place: ChatViewPlace? = nil, session: String? = "s1",
        title: String = "State", spec: String = ChatViewStoreTests.spec
    ) async throws -> ChatViewEnvelope {
        try await store.create(
            at: place ?? self.place, session: session, title: title, catalogVersion: "1",
            spec: spec)
    }

    private func update(
        _ store: ChatViewStore, _ view: ChatViewEnvelope, session: String? = "s1",
        spec: String = ChatViewStoreTests.spec
    ) async throws -> ChatViewEnvelope {
        try await store.update(
            at: view.place, name: view.name, session: session, catalogVersion: "2", spec: spec)
    }

    private func cardFolder(_ place: ChatViewPlace? = nil) -> URL {
        let place = place ?? self.place
        return root.appending(path: "\(place.board.uuidString)/\(place.card.uuidString)")
    }

    private func file(_ view: ChatViewEnvelope) -> URL {
        cardFolder(view.place).appending(path: "\(view.name).json")
    }

    private func exists(_ view: ChatViewEnvelope) -> Bool {
        FileManager.default.fileExists(atPath: file(view).path)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    private func expectNotFound(
        _ store: ChatViewStore, _ view: ChatViewEnvelope, at place: ChatViewPlace? = nil,
        session: String = "s1", _ comment: Comment? = nil
    ) async {
        await #expect(throws: ChatViewStoreError.notFound, comment) {
            try await store.read(at: place ?? view.place, name: view.name, session: session)
        }
    }

    // MARK: Create, change, close

    @Test("The spec for patches comes only from the open view of its place and session")
    func openSpec() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        #expect(
            try await store.openSpec(at: place, name: view.name, session: "s1") == view.spec)
        let elsewhere = ChatViewPlace(board: place.board, card: UUID())
        await #expect(throws: ChatViewStoreError.notFound) {
            try await store.openSpec(at: elsewhere, name: view.name, session: "s1")
        }
        for session in ["s2", nil] {
            await #expect(throws: ChatViewStoreError.notFound) {
                try await store.openSpec(at: place, name: view.name, session: session)
            }
        }
        await store.closeAll(at: place)
        await #expect(throws: ChatViewStoreError.closed) {
            try await store.openSpec(at: place, name: view.name, session: "s1")
        }
    }

    @Test("A new view is a private file, and another store reads it as closed")
    func create() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store, title: " State ")
        #expect(view.title == "State" && view.revision == 1 && view.isOpen)
        #expect(view.createdAt == clock.now && view.changedAt == clock.now)
        #expect(try mode(file(view)) == 0o600)
        for url in [root, cardFolder().deletingLastPathComponent(), cardFolder()] {
            #expect(try mode(url) == 0o700)
        }
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: cardFolder().path)
                == ["\(view.name).json"])
        #expect(try await store.read(at: place, name: view.name, session: "s1") == view)

        let restarted = self.store()
        var closed = view
        closed.isOpen = false
        #expect(try await restarted.read(at: place, name: view.name, session: "s1") == closed)
        await #expect(throws: ChatViewStoreError.closed) { try await update(restarted, view) }
    }

    @Test("A name that is in use is not used again")
    func nameInUse() async throws {
        defer { clean() }
        let names = Mutex(["aaaaa-aaaaa", "aaaaa-aaaaa", "bbbbb-bbbbb"])
        let store = ChatViewStore(
            root: root,
            makeName: { names.withLock { ChatViewName(rawValue: $0.removeFirst())! } })
        let first = try await make(store, title: "First")
        let second = try await make(store, title: "Second")
        #expect(first.name.rawValue == "aaaaa-aaaaa" && second.name.rawValue == "bbbbb-bbbbb")
        #expect(
            try await store.read(at: place, name: first.name, session: "s1").title == "First")
    }

    @Test("A change gives the new spec and the next number")
    func change() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        clock.advance(5)
        let spec = #"{"elements":{"r":{"type":"Card"}},"root":"r"}"#
        let changed = try await update(store, view, spec: spec)
        #expect(changed.revision == 2 && changed.spec == spec && changed.catalogVersion == "2")
        #expect(changed.createdAt == view.createdAt && changed.changedAt == clock.now)
        #expect(try await store.read(at: place, name: view.name, session: "s1") == changed)
    }

    @Test("A view has a limited count of changes")
    func changeCount() async throws {
        defer { clean() }
        let store = store { $0.changesPerView = 2 }
        let view = try await make(store)
        _ = try await update(store, view)
        #expect(try await update(store, view).revision == 3)
        await #expect(throws: ChatViewStoreError.tooManyChanges(limit: 2)) {
            try await update(store, view)
        }
        #expect(try await store.read(at: place, name: view.name, session: "s1").revision == 3)
    }

    @Test("A closed view does not change, and a newer view closes the old one")
    func closing() async throws {
        defer { clean() }
        let store = store()
        let other = ChatViewPlace(board: place.board, card: UUID())
        let elsewhere = try await make(store, at: other)
        let first = try await make(store)
        let second = try await make(store)
        #expect(await store.openView(at: place) == second.name)
        await #expect(throws: ChatViewStoreError.closed) { try await update(store, first) }
        // The name of another view closes nothing.
        await store.close(at: place, name: first.name)
        _ = try await update(store, second)
        await store.close(at: place, name: second.name)
        await #expect(throws: ChatViewStoreError.closed) { try await update(store, second) }
        #expect(try await !store.read(at: place, name: second.name, session: "s1").isOpen)

        let third = try await make(store)
        await store.closeAll(at: place)
        await #expect(throws: ChatViewStoreError.closed) { try await update(store, third) }
        #expect(try await update(store, elsewhere).revision == 2)
    }

    @Test("A bad title or spec saves nothing")
    func badValues() async throws {
        defer { clean() }
        let store = store()
        for title in ["", "a\nb", "@codex", String(repeating: "x", count: 81)] {
            await #expect(throws: ChatViewStoreError.badTitle) {
                try await make(store, title: title)
            }
        }
        let large =
            #"{"elements":{},"root":""#
            + String(repeating: "x", count: ChatViewLimits.specBytes) + #""}"#
        for spec in [
            "", "[]", #"{"root":"r"}"#, #"{"root":"r","elements":{"__proto__":1}}"#, large,
        ] {
            await #expect(throws: ChatViewStoreError.badSpec) { try await make(store, spec: spec) }
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
        let view = try await make(store)
        await #expect(throws: ChatViewStoreError.badSpec) {
            try await update(store, view, spec: large)
        }
        #expect(try await store.read(at: place, name: view.name, session: "s1") == view)
    }

    @Test("The largest spec with the most escapes fits in the file")
    func largestSpec() async throws {
        defer { clean() }
        let store = store()
        let start = #"{"elements":{},"root":""#
        let pairs = (ChatViewLimits.specBytes - start.utf8.count - 2) / 2
        let spec = start + String(repeating: #"\""#, count: pairs) + #""}"#
        let view = try await make(store, spec: spec)
        #expect(try await store.read(at: place, name: view.name, session: "s1").spec == spec)
    }

    // MARK: Who finds a view

    @Test("Another terminal, another conversation and an unknown name get one answer")
    func scope() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        await expectNotFound(store, view, at: .init(board: place.board, card: UUID()))
        await expectNotFound(store, view, at: .init(board: UUID(), card: place.card))
        await expectNotFound(store, view, session: "s2")
        await expectNotFound(store, view, session: "")
        let unknown = try #require(ChatViewName(rawValue: "aaaaa-aaaaa"))
        await #expect(throws: ChatViewStoreError.notFound) {
            try await store.read(at: place, name: unknown, session: "s1")
        }
        for session in ["s2", nil] {
            await #expect(throws: ChatViewStoreError.notFound) {
                try await update(store, view, session: session)
            }
        }
        // Also for a closed view: "closed" would tell that it exists.
        await store.closeAll(at: place)
        await #expect(throws: ChatViewStoreError.notFound) {
            try await update(store, view, session: "s2")
        }
        await #expect(throws: ChatViewStoreError.notFound) {
            try await store.update(
                at: .init(board: place.board, card: UUID()), name: view.name, session: "s1",
                catalogVersion: "1", spec: Self.spec)
        }
    }

    @Test("A view with no session takes the session of the first reply that names it")
    func firstSession() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store, session: nil)
        #expect(try await update(store, view, session: nil).session == nil)
        clock.advance(100)
        let read = try await store.read(at: place, name: view.name, session: "s1")
        #expect(read.session == "s1" && read.revision == 2)
        // A read is no change.
        #expect(read.changedAt == view.changedAt)
        await expectNotFound(store, view, session: "s2")
        await expectNotFound(self.store(), view, session: "s2")
    }

    // MARK: A copy on disk is untrusted

    @Test("A changed file with one wrong value is refused")
    func changedFile() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        let good = try Data(contentsOf: file(view))
        func write(_ data: Data) throws {
            let handle = try FileHandle(forWritingTo: file(view))
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.close()
        }
        let object = try #require(JSONSerialization.jsonObject(with: good) as? [String: Any])
        let changes: [(String, Any)] = [
            ("name", "aaaaa-aaaaa"), ("name", "../../x"), ("board", UUID().uuidString),
            ("card", UUID().uuidString), ("session", ""), ("title", "a\u{202E}b"),
            ("title", "@codex"), ("title", ""), ("catalogVersion", ""), ("revision", 0),
            ("revision", 202), ("revision", "1"), ("spec", "{"), ("spec", #"{"root":"r"}"#),
            ("spec", 1), ("changedAt", "now"),
        ]
        for (key, value) in changes {
            var object = object
            object[key] = value
            try write(JSONSerialization.data(withJSONObject: object))
            await expectNotFound(store, view, Comment(rawValue: key))
        }
        for data in [
            Data(), good.dropLast(1), Data("null".utf8),
            good + Data(count: ChatViewStore.maximumFileBytes),
        ] {
            try write(data)
            await expectNotFound(store, view)
        }
        // A file cannot open a view.
        var open = object
        open["isOpen"] = true
        try write(JSONSerialization.data(withJSONObject: open))
        await store.closeAll(at: place)
        #expect(try await !store.read(at: place, name: view.name, session: "s1").isOpen)
    }

    @Test("A link, a second name, a pipe, a folder and an open mode are refused")
    func unsafeFile() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        let path = file(view).path
        let other = folder.appending(path: "other.json").path

        chmod(path, 0o644)
        await expectNotFound(store, view)
        chmod(path, 0o600)
        #expect(link(path, other) == 0)
        await expectNotFound(store, view)
        #expect(unlink(path) == 0 && symlink(other, path) == 0)
        await expectNotFound(store, view)
        #expect(unlink(path) == 0 && mkfifo(path, 0o600) == 0)
        await expectNotFound(store, view)
        #expect(unlink(path) == 0 && mkdir(path, 0o700) == 0)
        await expectNotFound(store, view)
        #expect(rmdir(path) == 0 && rename(other, path) == 0)
        #expect(try await store.read(at: place, name: view.name, session: "s1") == view)
    }

    @Test("A folder that is a link is not used, for each level")
    func linkedFolder() async throws {
        defer { clean() }
        let target = folder.appending(path: "target")
        let board = cardFolder().deletingLastPathComponent()
        for link in [root, board, cardFolder()] {
            try? FileManager.default.removeItem(at: root)
            try FileManager.default.createDirectory(
                at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: target.appending(path: "aaaaa-aaaaa.json"))
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            let store = store { $0.maximumAge = -1 }
            await #expect(throws: ChatViewStoreError.unsafeFolder) { try await make(store) }
            let name = try #require(ChatViewName(rawValue: "aaaaa-aaaaa"))
            await #expect(throws: ChatViewStoreError.notFound) {
                try await store.read(at: place, name: name, session: "s1")
            }
            await store.sweep()
            try? await store.remove(board: place.board)
            try? await store.removeAll()
            #expect(
                try FileManager.default.contentsOfDirectory(atPath: target.path)
                    == ["aaaaa-aaaaa.json"])
        }
    }

    @Test("Folders and files of another user are not used")
    func foreignOwner() async throws {
        defer { clean() }
        let view = try await make(store())
        let foreign = ChatViewStore(
            root: root, policy: ChatViewStorePolicy(), now: { [clock] in clock.now },
            makeName: { ChatViewName(rawValue: "aaaaa-aaaaa")! }, owner: geteuid() + 1)
        await expectNotFound(foreign, view)
        await #expect(throws: ChatViewStoreError.unsafeFolder) { try await make(foreign) }
        await #expect(throws: ChatViewStoreError.unsafeFolder) { try await foreign.removeAll() }
        #expect(exists(view))
    }

    // MARK: Deletion

    @Test("A view goes 90 days after its last change")
    func age() async throws {
        defer { clean() }
        let writer = store()
        let old = try await make(writer)
        let changed = try await make(writer)
        clock.advance(10 * Self.day)
        _ = try await update(writer, changed)
        // A new store, so that no view is open.
        let store = store()
        clock.advance(80 * Self.day)
        await store.sweep()
        #expect(exists(old) && exists(changed))
        clock.advance(1)
        await store.sweep()
        #expect(!exists(old) && exists(changed))
        clock.advance(10 * Self.day)
        await store.sweep()
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test("A read does not make a view younger")
    func ageAfterRead() async throws {
        defer { clean() }
        let view = try await make(store(), session: nil)
        let store = store()
        clock.advance(89 * Self.day)
        _ = try await store.read(at: place, name: view.name, session: "s1")
        clock.advance(2 * Self.day)
        await store.sweep()
        #expect(!exists(view))
    }

    @Test("The oldest view of a full terminal goes, and other terminals keep theirs")
    func viewsPerCard() async throws {
        defer { clean() }
        let store = store { $0.viewsPerCard = 2 }
        let other = try await make(store, at: .init(board: place.board, card: UUID()))
        var views: [ChatViewEnvelope] = []
        for _ in 0..<3 {
            clock.advance(10)
            views.append(try await make(store))
        }
        #expect(views.map(exists) == [false, true, true] && exists(other))
    }

    @Test("The limits of all views remove the oldest closed view first")
    func totals() async throws {
        defer { clean() }
        let store = store { $0.fileCount = 2 }
        let open = try await make(store, at: .init(board: UUID(), card: UUID()))
        clock.advance(10)
        let closed = try await make(store)
        clock.advance(10)
        let newest = try await make(store)
        #expect(exists(open) && !exists(closed) && exists(newest))

        let size = try #require(try file(newest).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let small = self.store { $0.totalBytes = Int64(size) + 10 }
        await small.sweep()
        #expect(!exists(open) && exists(newest))
        // The empty folder of the other Ensemble is gone too.
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: root.path)
                == [place.board.uuidString])
    }

    @Test("An old unfinished file goes, and a file of another form stays")
    func unfinished() async throws {
        defer { clean() }
        let store = store()
        let view = try await make(store)
        let names = [".view-old", ".view-new", "notes.txt", "K7M2Q-9XDP4.json"]
        for name in names {
            let url = cardFolder().appending(path: name)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: clock.now.addingTimeInterval(name == ".view-new" ? 0 : -3_601)],
                ofItemAtPath: url.path)
        }
        await store.sweep()
        #expect(
            Set(try FileManager.default.contentsOfDirectory(atPath: cardFolder().path))
                == [".view-new", "notes.txt", "K7M2Q-9XDP4.json", "\(view.name).json"])
        try await store.removeAll()
        #expect(
            Set(try FileManager.default.contentsOfDirectory(atPath: cardFolder().path))
                == ["notes.txt", "K7M2Q-9XDP4.json"])
    }

    @Test("One view, one Ensemble, or all views can go")
    func remove() async throws {
        defer { clean() }
        let store = store()
        // Before the first view there is nothing to do, and no folder appears.
        await store.sweep()
        try await store.removeAll()
        try await store.remove(board: place.board)
        #expect(await store.count() == 0)
        #expect(!FileManager.default.fileExists(atPath: root.path))

        let first = try await make(store)
        let second = try await make(store)
        let neighbour = try await make(store, at: .init(board: place.board, card: UUID()))
        let other = try await make(store, at: .init(board: UUID(), card: UUID()))
        #expect(await store.count() == 4)
        try await store.remove(at: place, name: first.name)
        try await store.remove(at: place, name: first.name)
        #expect(!exists(first) && exists(second))
        try await store.remove(board: place.board)
        #expect(!exists(second) && !exists(neighbour) && exists(other))
        #expect(await store.openView(at: place) == nil)
        await #expect(throws: ChatViewStoreError.notFound) { try await update(store, second) }
        try await store.removeAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    // MARK: Many calls, and what a log can hold

    @Test("Calls at the same time leave one open view and whole files")
    func concurrent() async throws {
        defer { clean() }
        let store = store()
        let views = try await withThrowingTaskGroup(of: ChatViewEnvelope.self) { group in
            for _ in 0..<20 { group.addTask { try await make(store) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(views.map(\.name)).count == 20)
        let open = try #require(await store.openView(at: place))
        let view = try #require(views.first { $0.name == open })
        let numbers = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<20 { group.addTask { try await update(store, view).revision } }
            return try await group.reduce(into: Set<Int>()) { $0.insert($1) }
        }
        #expect(numbers == Set(2...21))
        for view in views {
            _ = try await store.read(at: place, name: view.name, session: "s1")
        }
    }

    @Test("No error and no description holds a path, a title or a spec")
    func redaction() async throws {
        defer { clean() }
        let view = try await make(store(), title: "Secret title")
        for text in ["\(view)", String(reflecting: view)] {
            #expect(!text.contains("Secret") && !text.contains("elements"))
        }
        let errors: [ChatViewStoreError] = [
            .notFound, .closed, .tooManyChanges(limit: 200), .badTitle, .badSpec, .unsafeFolder,
            .cannotWrite, .cannotRemove,
        ]
        for error in errors { #expect(!"\(error) \(error.message)".contains("/")) }
    }
}
