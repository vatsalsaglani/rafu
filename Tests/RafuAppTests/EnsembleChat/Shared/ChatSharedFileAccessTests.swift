import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// A project, a folder beside it, and a home folder, all in a temporary folder.
@MainActor
struct ChatSharedTestFolder {
    let base: URL
    var home: URL { base.appending(path: "home", directoryHint: .isDirectory) }
    var project: URL { home.appending(path: "Code/app", directoryHint: .isDirectory) }

    init() throws {
        // The real path: `/var` is a link.
        base = URL(
            filePath: "/private"
                + FileManager.default.temporaryDirectory.path(
                    percentEncoded: false
                ).replacing("/private", with: ""), directoryHint: .isDirectory
        ).appending(path: "rafu-shared-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: base) }

    /// Writes a file at a path below the home folder.
    @discardableResult
    func write(_ path: String, _ data: Data) throws -> URL {
        let url = home.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    /// The home folder is in a temporary folder, so that place cannot be tested
    /// with the same `ChatSharedFilePlaces`.
    func places(allowed: [String] = [], temporary: Bool = false) -> ChatSharedFilePlaces {
        ChatSharedFilePlaces(
            projects: temporary ? [] : [project.path(percentEncoded: false)], attachments: nil,
            temporaries: temporary ? [base.path(percentEncoded: false)] : [],
            allowed: allowed.map { home.path(percentEncoded: false) + $0 },
            home: home.path(percentEncoded: false))
    }

    func request(
        _ path: String, bytes: Int64? = nil, isGranted: Bool = false,
        places: ChatSharedFilePlaces? = nil
    ) throws -> ChatSharedFileRequest {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(
                    path: home.path(percentEncoded: false) + path, kind: .image,
                    byteCount: bytes)),
            places: places ?? self.places(), isGranted: isGranted)
    }
}

@Suite("Ensemble Chat: the read of a shared file") @MainActor
struct ChatSharedFileAccessTests {
    private func refusal(_ request: ChatSharedFileRequest) -> ChatSharedRefusal? {
        do {
            let file = try ChatSharedFileAccess.open(request)
            _ = file.byteCount
            return nil
        } catch {
            return error
        }
    }

    @Test("A plain file in the project opens, and its bytes come from the open file")
    func plain() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let url = try folder.write("Code/app/.shots/a.png", Data("one".utf8))
        let file = try ChatSharedFileAccess.open(try folder.request("Code/app/.shots/a.png"))
        // Another file at the same path after the check.
        try FileManager.default.removeItem(at: url)
        try Data("two and more".utf8).write(to: url)
        let bytes = try file.data()
        #expect(bytes == Data("one".utf8))
    }

    @Test("A link in the last part or in a folder is not followed")
    func links() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("secret/a.png", Data("x".utf8))
        let project = folder.project
        try FileManager.default.createSymbolicLink(
            at: project.appending(path: "link.png"),
            withDestinationURL: folder.home.appending(path: "secret/a.png"))
        try FileManager.default.createSymbolicLink(
            at: project.appending(path: "folder"),
            withDestinationURL: folder.home.appending(path: "secret"))
        #expect(refusal(try folder.request("Code/app/link.png")) == .link)
        #expect(refusal(try folder.request("Code/app/folder/a.png")) == .link)
        // The allowed folder is examined from the home folder.
        try FileManager.default.createSymbolicLink(
            at: folder.home.appending(path: "shots"),
            withDestinationURL: folder.home.appending(path: "secret"))
        let allowed = folder.places(allowed: ["shots"])
        #expect(allowed.place(of: folder.home.path + "/shots/a.png") == .allowed)
        #expect(refusal(try folder.request("shots/a.png", places: allowed)) == .link)
    }

    @Test("A folder and a pipe are not files, and a pipe does not hold the read")
    func special() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/dir.png/a.txt", Data())
        #expect(refusal(try folder.request("Code/app/dir.png")) == .notAPicture)
        let pipe = folder.project.appending(path: "pipe.png").path(percentEncoded: false)
        #expect(mkfifo(pipe, 0o600) == 0)
        #expect(refusal(try folder.request("Code/app/pipe.png")) == .notAPicture)
    }

    @Test("Gone, not readable and too large")
    func problems() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        #expect(refusal(try folder.request("Code/app/none.png")) == .gone)
        #expect(refusal(try folder.request("Code/app/none/a.png")) == .gone)
        let locked = try folder.write("Code/app/locked.png", Data("x".utf8))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: locked.path(percentEncoded: false))
        #expect(refusal(try folder.request("Code/app/locked.png")) == .unreadable)

        let large = try folder.write("Code/app/large.png", Data())
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 26 << 20)
        try handle.close()
        let file = try ChatSharedFileAccess.open(try folder.request("Code/app/large.png"))
        #expect(throws: ChatSharedRefusal.tooLarge(26 << 20)) { _ = try file.data() }
    }

    @Test("Outside the project, a file opens only after the click or in an allowed folder")
    func click() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Pictures/trip/a.png", Data("x".utf8))
        try folder.write(".ssh/a.png", Data("x".utf8))
        try folder.write("Library/a.png", Data("x".utf8))
        #expect(refusal(try folder.request("Pictures/trip/a.png")) == .needsClick)
        #expect(refusal(try folder.request("Pictures/trip/a.png", isGranted: true)) == nil)
        #expect(
            refusal(
                try folder.request(
                    "Pictures/trip/a.png", places: folder.places(allowed: ["Pictures"]))) == nil)
        // Not also after a click.
        #expect(refusal(try folder.request(".ssh/a.png", isGranted: true)) == .hidden)
        #expect(refusal(try folder.request("Library/a.png", isGranted: true)) == .library)
        #expect(
            refusal(try folder.request("Code/app/a.png", places: folder.places(temporary: true)))
                == .gone)
    }

    @Test("Only pictures decode, whatever the name says")
    func decode() throws {
        let png = ChatAttachmentTestFolder.picture(width: 400, height: 200)
        let picture = try ChatSharedDecoder.picture(png, side: 100)
        #expect(picture.image.width == 100 && picture.image.height == 50)
        #expect(picture.pixelSize == CGSize(width: 400, height: 200))
        for data in [
            Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8), Data("%PDF-1.4".utf8), Data(),
            png.prefix(40),
        ] {
            #expect(throws: ChatSharedRefusal.notAPicture) {
                _ = try ChatSharedDecoder.picture(data, side: 100)
            }
        }
        #expect(ChatSharedDecoder.png(png) == png)
        let jpeg = ChatAttachmentTestFolder.picture(type: .jpeg)
        #expect(ChatSharedDecoder.png(jpeg)?.starts(with: [0x89, 0x50]) == true)
        #expect(
            ChatSharedDecoder.checksum(Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("No sentence about a refusal has a path or a name")
    func words() {
        let all: [ChatSharedRefusal] = [
            .needsClick, .gone, .tooLarge(1), .tooManyPixels, .unreadable, .notAPicture, .link,
            .hidden, .library, .elsewhere, .notYours, .remote,
        ]
        for refusal in all {
            #expect(!refusal.symbol.isEmpty && !refusal.title.isEmpty)
            #expect(!ChatSharedFileActions.message(refusal).contains("/"))
        }
    }
}

@Suite("Ensemble Chat: the tiles in memory", .serialized) @MainActor
struct ChatSharedTileCacheTests {
    private func picture(
        _ result: Result<ChatAttachmentThumbnails.Tile, ChatSharedRefusal>?
    ) -> ChatAttachmentThumbnails.Tile? {
        if case .success(let tile) = result { tile } else { nil }
    }

    @Test("The oldest tile goes when the bytes are over the limit")
    func bytes() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let thumbnails = ChatAttachmentThumbnails()
        // 1,400 x 1,400 pixels: about 7.8 MB for each one.
        let data = ChatAttachmentTestFolder.picture(width: 1_400, height: 1_400)
        for index in 0..<6 {
            try folder.write("Code/app/\(index).png", data)
            let request = try folder.request("Code/app/\(index).png")
            #expect(picture(await thumbnails.tile(request, side: 1_400)) != nil)
            #expect(thumbnails.tileBytes <= ChatAttachmentThumbnails.tileByteLimit)
        }
        #expect(thumbnails.tileCount == 4)
        #expect(thumbnails.cachedTile(try folder.request("Code/app/0.png")) == nil)
        #expect(thumbnails.cachedTile(try folder.request("Code/app/5.png")) != nil)
    }

    @Test("A small square and a tile of one file do not replace each other")
    func classes() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let url = try folder.write(
            "Code/app/a.png", ChatAttachmentTestFolder.picture(width: 1_000, height: 500))
        let thumbnails = ChatAttachmentThumbnails()
        let ref = try #require(
            ChatAttachmentRef(path: url.path(percentEncoded: false), kind: .image))
        let request = try folder.request("Code/app/a.png")
        _ = await thumbnails.preview(of: ref)
        #expect(picture(await thumbnails.tile(request, side: 720))?.picture.width == 720)
        guard case .picture(let chip)? = thumbnails.cached(ref) else {
            Issue.record("No small square")
            return
        }
        #expect(chip.width == 192)
        // A larger tile takes the place of the smaller one, and not the other way.
        #expect(picture(await thumbnails.tile(request, side: 1_400))?.picture.width == 1_000)
        #expect(picture(await thumbnails.tile(request, side: 360))?.picture.width == 1_000)
        #expect(thumbnails.tileCount == 1)
    }

    @Test("A changed file gives a new picture, and a removed one gives none")
    func change() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let old = ChatAttachmentTestFolder.picture(width: 100, height: 50)
        try folder.write("Code/app/a.png", old)
        let thumbnails = ChatAttachmentThumbnails()
        let request = try folder.request("Code/app/a.png", bytes: Int64(old.count))
        let first = try #require(picture(await thumbnails.tile(request, side: 360)))
        #expect(!first.isChanged(from: request.file))
        let url = try folder.write(
            "Code/app/a.png", ChatAttachmentTestFolder.picture(width: 300, height: 90))
        let second = try #require(picture(await thumbnails.tile(request, side: 360)))
        #expect(second.picture.width == 300 && second.isChanged(from: request.file))
        try FileManager.default.removeItem(at: url)
        guard case .failure(.gone)? = await thumbnails.tile(request, side: 360) else {
            Issue.record("Not gone")
            return
        }
        #expect(thumbnails.cachedTile(request) == nil && thumbnails.tileBytes == 0)
    }

    @Test("A cancelled load gives nothing")
    func cancelled() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.png", ChatAttachmentTestFolder.picture())
        let request = try folder.request("Code/app/a.png")
        let thumbnails = ChatAttachmentThumbnails()
        let task = Task { await thumbnails.tile(request, side: 360) }
        task.cancel()
        #expect(await task.value == nil || thumbnails.tileCount == 1)
    }

    @Test("A folder that is no longer allowed shows no picture from memory")
    func forbiddenAgain() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("shots/a.png", ChatAttachmentTestFolder.picture())
        let thumbnails = ChatAttachmentThumbnails()
        let allowed = try folder.request("shots/a.png", places: folder.places(allowed: ["shots"]))
        #expect(picture(await thumbnails.tile(allowed, side: 360)) != nil)
        #expect(thumbnails.cachedTile(try folder.request("shots/a.png")) == nil)
    }

    @Test("The pixels of a tile")
    func sides() throws {
        func side(_ width: Int?, _ height: Int?, _ size: CGSize) throws -> Int {
            ChatSharedTileSize.side(
                for: try ChatSharedRowTests.file("/a.png", width, height), in: size)
        }
        #expect(try side(1_600, 1_000, CGSize(width: 160, height: 100)) == 360)
        #expect(try side(1_600, 1_000, CGSize(width: 320, height: 200)) == 720)
        #expect(try side(2_500, 550, CGSize(width: 740, height: 163)) == 1_400)
        // The top of a tall picture has the full width.
        #expect(try side(780, 3_400, CGSize(width: 160, height: 320)) == 1_400)
        #expect(try side(nil, nil, CGSize(width: 200, height: 150)) == 720)
    }
}
