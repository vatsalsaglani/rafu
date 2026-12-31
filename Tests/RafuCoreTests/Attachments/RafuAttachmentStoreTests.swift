import Foundation
import Testing

@testable import RafuCore

@Suite("Attachment store")
struct RafuAttachmentStoreTests {
    private let folder: URL
    private let root: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-attachments-\(UUID().uuidString)", directoryHint: .isDirectory)
        root = folder.appending(path: "Attachments", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func remove() { try? FileManager.default.removeItem(at: folder) }

    private func store(
        file: Int = 100, total: Int64 = 1_000, count: Int = 10, age: TimeInterval? = 60,
        whenFull: RafuAttachmentPolicy.WhenFull = .removeOldest,
        now: Date = Date()
    ) -> RafuAttachmentStore {
        RafuAttachmentStore(
            root: root,
            policy: RafuAttachmentPolicy(
                maximumFileBytes: file, maximumTotalBytes: total, maximumFileCount: count,
                maximumAge: age, whenFull: whenFull),
            now: { now })
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    /// Saves a file and makes it `age` seconds old.
    private func save(
        _ store: RafuAttachmentStore, bytes: Int = 1, age: TimeInterval
    ) async throws -> URL {
        let url = try await store.save(Data(count: bytes), fileExtension: "png")
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    private func names() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
    }

    @Test("A file is private, whole, and has no word of the user in its name")
    func privateFile() async throws {
        defer { remove() }
        let data = Data("picture".utf8)
        let store = store()
        let url = try await store.save(data, fileExtension: "png")
        #expect(try Data(contentsOf: url) == data)
        #expect(try mode(url) == 0o600)
        #expect(try mode(root) == 0o700)
        #expect(RafuAttachmentStore.isStoredName(url.lastPathComponent))
        #expect(url.deletingLastPathComponent().path == root.path)
        // Equal data gets its own file, and no unfinished file stays.
        let second = try await store.save(data, fileExtension: "png")
        #expect(try names() == [url.lastPathComponent, second.lastPathComponent])
    }

    @Test("A quote is a private file with its line breaks, and the clean-up knows it")
    func quote() async throws {
        defer { remove() }
        let store = store()
        let url = try await store.save(quote: "One\n\n  \"two\" 🧵")
        #expect(try String(contentsOf: url, encoding: .utf8) == "One\n\n  \"two\" 🧵\n")
        #expect(try mode(url) == 0o600)
        #expect(url.lastPathComponent.hasPrefix("quote-") && url.pathExtension == "md")
        #expect(RafuAttachmentStore.isStoredName(url.lastPathComponent))
        for name in ["quote-1.md", "notes.md", "xquote-20261231-100501-1f3a9c02.md"] {
            #expect(!RafuAttachmentStore.isStoredName(name))
        }
    }

    @Test("A folder that others can read becomes private")
    func openFolder() async throws {
        defer { remove() }
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        _ = try await store().save(Data([1]), fileExtension: "png")
        #expect(try mode(root) == 0o700)
    }

    @Test("A root that is a link or a file is refused, and nothing is written")
    func unsafeRoot() async throws {
        defer { remove() }
        let other = folder.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: other)
        let store = store()
        await #expect(throws: RafuAttachmentError.unsafeFolder) {
            try await store.save(Data([1]), fileExtension: "png")
        }
        await #expect(throws: RafuAttachmentError.unsafeFolder) { try await store.sweep() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
        try FileManager.default.removeItem(at: root)
        try Data().write(to: root)
        await #expect(throws: RafuAttachmentError.unsafeFolder) {
            try await store.save(Data([1]), fileExtension: "png")
        }
    }

    @Test("Data over the limit, empty data and a bad extension are refused")
    func refusals() async throws {
        defer { remove() }
        let store = store(file: 3)
        _ = try await store.save(Data(count: 3), fileExtension: "png")
        await #expect(throws: RafuAttachmentError.tooLarge(limit: 3)) {
            try await store.save(Data(count: 4), fileExtension: "png")
        }
        await #expect(throws: RafuAttachmentError.cannotWrite) {
            try await store.save(Data(), fileExtension: "png")
        }
        for name in ["", "../x", "PNG", "p g", "123456789"] {
            await #expect(throws: RafuAttachmentError.cannotWrite) {
                try await store.save(Data([1]), fileExtension: name)
            }
        }
        #expect(try names().count == 1)
    }

    @Test("Old files go, and a file in use stays")
    func age() async throws {
        defer { remove() }
        // The first store has no age limit, so that no save removes a file.
        let ageless = self.store(age: nil)
        let old = try await save(ageless, age: 100)
        let used = try await save(ageless, age: 100)
        let new = try await save(ageless, age: 10)
        let store = store()
        try await store.sweep(keeping: [used.path, "/somewhere/else/\(old.lastPathComponent)"])
        #expect(try names() == [used.lastPathComponent, new.lastPathComponent])
    }

    @Test("The oldest files make room, by number and by size")
    func room() async throws {
        defer { remove() }
        let byCount = store(count: 2, age: nil)
        let first = try await save(byCount, age: 9_999)
        let second = try await save(byCount, age: 50)
        let third = try await save(byCount, age: 40)
        #expect(try names() == [second.lastPathComponent, third.lastPathComponent])
        #expect(!FileManager.default.fileExists(atPath: first.path))
        // The file in use is older, so the next one goes.
        let fourth = try await byCount.save(
            Data([1]), fileExtension: "png", keeping: [second.path])
        #expect(try names() == [second.lastPathComponent, fourth.lastPathComponent])

        let bySize = store(total: 10, age: nil)
        let big = try await bySize.save(Data(count: 9), fileExtension: "png")
        #expect(try names() == [big.lastPathComponent, fourth.lastPathComponent])
    }

    @Test("When no file can go, the new one is refused")
    func full() async throws {
        defer { remove() }
        let notes = store(count: 1, age: nil, whenFull: .refuse)
        let first = try await notes.save(Data([1]), fileExtension: "png")
        await #expect(throws: RafuAttachmentError.full) {
            try await notes.save(Data([2]), fileExtension: "png")
        }
        let inUse = store(count: 1)
        await #expect(throws: RafuAttachmentError.full) {
            try await inUse.save(Data([2]), fileExtension: "png", keeping: [first.path])
        }
        #expect(try names() == [first.lastPathComponent])
    }

    @Test("A file of another origin stays, a link is not followed, an unfinished file goes")
    func foreignFiles() async throws {
        defer { remove() }
        let store = store(count: 1)
        let mine = try await save(store, age: 1)
        let long = Date().addingTimeInterval(-90_000)
        for name in ["chat test.png", ".pasted-x"] {
            let url = root.appending(path: name)
            try Data([1]).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: long], ofItemAtPath: url.path)
        }
        let link = "pasted-20200101-000000-00000000.png"
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: link), withDestinationURL: folder)
        try await store.sweep()
        #expect(try names() == [mine.lastPathComponent, "chat test.png", link])
    }

    @Test("A sweep does not make the folder")
    func sweepWithoutFolder() async throws {
        defer { remove() }
        try await store().sweep()
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}
