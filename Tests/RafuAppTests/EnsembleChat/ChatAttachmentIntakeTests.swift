import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Files and pictures for a chat message")
@MainActor
struct ChatAttachmentIntakeTests {
    private typealias Intake = ChatAttachmentIntake

    @Test("Files win, then a picture with no real text, and all other pastes are text")
    func content() {
        let png = "public.png"
        let url = URL(filePath: "/a.pdf")
        func content(_ types: Set<String>, _ urls: [URL] = [], _ text: String? = nil)
            -> Intake.Content
        {
            Intake.content(typeIdentifiers: types, fileURLs: urls, plainText: text)
        }
        #expect(content(["public.file-url", png], [url], "a.pdf") == .files([url]))
        #expect(content([png, "public.tiff"]) == .picture(typeIdentifier: png))
        #expect(content(["public.tiff"]) == .picture(typeIdentifier: "public.tiff"))
        #expect(content([png], [], "https://x.dev/a.png") == .picture(typeIdentifier: png))
        #expect(content([png], [], "Copied cells") == .other)
        #expect(content(["public.utf8-plain-text"], [], "/a/path.png") == .other)
        #expect(content([]) == .other)
    }

    @Test("A pasteboard gives files, a picture, or nothing for a message")
    func pasteboard() throws {
        let picture = ChatAttachmentTestFolder.picture()
        let urls = [URL(filePath: "/a b.pdf"), URL(filePath: "/c.png")]
        let files = ChatAttachmentTestFolder.pasteboard { $0.writeObjects(urls as [NSURL]) }
        #expect(ChatPasteboard.item(in: files) == .files(urls))
        let image = ChatAttachmentTestFolder.pasteboard { $0.setData(picture, forType: .png) }
        #expect(ChatPasteboard.item(in: image) == .picture(picture))
        let text = ChatAttachmentTestFolder.pasteboard { $0.setString("/a.png", forType: .string) }
        #expect(ChatPasteboard.item(in: text) == nil)
        let web = ChatAttachmentTestFolder.pasteboard {
            $0.writeObjects([URL(string: "https://x.dev/a.png")! as NSURL])
        }
        #expect(ChatPasteboard.item(in: web) == nil)
        for pasteboard in [files, image, text, web] { pasteboard.releaseGlobally() }
    }

    @Test("Each file keeps its place and its path, and each refusal has a reason")
    func check() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let picture = try folder.file("a b.png", ChatAttachmentTestFolder.picture())
        let text = try folder.file("notes.md", Data(count: 12))
        let quote = try folder.file("a \"b\".txt")
        let closed = try folder.file("closed.txt")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0], ofItemAtPath: closed.path)
        let link = folder.url.appending(path: "link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: text)
        let gone = folder.url.appending(path: "gone.txt")
        let checked = await Intake.check(
            [picture, folder.url, gone, link, quote, closed, picture, text], existing: [])
        #expect(checked.refs.map(\.path) == [picture.path, link.path, text.path])
        #expect(checked.refs.map(\.kind) == [.image, .file, .file])
        #expect(checked.refs.last?.byteCount == 12)
        #expect(
            checked.problems == [
                .folder, .missing(name: "gone.txt"), .pathCharacter(name: "a \"b\".txt"),
                .missing(name: "closed.txt"),
            ])
        // Rafu does not copy or change a file of the user.
        #expect(!FileManager.default.fileExists(atPath: folder.url.path + "/Attachments"))
        #expect(await Intake.check([text], existing: checked.refs) == Intake.Checked())
    }

    @Test("The first ten files stay, and the number of the others is told")
    func limit() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let urls = try (0..<12).map { try folder.file("\($0).txt") }
        let checked = await Intake.check(urls, existing: [])
        #expect(checked.refs.map(\.path) == urls.prefix(10).map(\.path))
        #expect(checked.problems == [.tooMany(count: 2)])
        #expect(
            Intake.notice(checked.problems)
                == "2 files are not added. One message can have 10 files.")
    }

    @Test("A notice is short, has each reason one time, and shows no line break")
    func notice() {
        #expect(Intake.notice([]) == nil)
        #expect(Intake.notice([.folder, .folder]) == "Add files, not folders.")
        let missing = (0..<5).map { Intake.Problem.missing(name: "\($0)") }
        #expect(Intake.notice(missing)?.hasSuffix(" 2 more files are not added.") == true)
        #expect(Intake.shownName(ofPath: "/a/b\nc") == "b\u{FFFD}c")
        #expect(Intake.shownName(ofPath: "/" + String(repeating: "n", count: 200)).count == 60)
    }

    @Test("A chip warns only above 10 MB")
    func large() throws {
        func ref(_ bytes: Int64?) throws -> ChatAttachmentRef {
            try #require(ChatAttachmentRef(path: "/a", kind: .file, byteCount: bytes))
        }
        #expect(try Intake.isLarge(ref(Intake.largeByteCount + 1)))
        #expect(try !Intake.isLarge(ref(Intake.largeByteCount)))
        #expect(try !Intake.isLarge(ref(nil)))
    }

    @Test("A pasted picture becomes a private PNG, and one in use is known")
    func savesPicture() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let tiff = ChatAttachmentTestFolder.picture(type: .tiff)
        let ref = try await folder.files.save(picture: tiff)
        #expect(ref.kind == .image)
        let data = try Data(contentsOf: URL(filePath: ref.path))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(ref.byteCount == Int64(data.count))
        #expect(ChatAttachmentRef.problem(inPath: ref.path) == nil)
        await #expect(throws: MarkdownImageAssetError.unreadableImage) {
            try await folder.files.save(picture: Data("no picture".utf8))
        }
        #expect(
            ChatAttachmentFiles.reason(RafuAttachmentError.unsafeFolder)
                == "Rafu could not save the pasted picture.")
        #expect(folder.files.pathsInUse.isEmpty)
        let model = ChatScreenModel(files: folder.files)
        await model.addFiles([URL(filePath: ref.path)]).value
        #expect(folder.files.pathsInUse == [ref.path])
    }

    @Test("Small pictures: a limit, a changed file, a large one and a missing one")
    func thumbnails() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let thumbnails = ChatAttachmentThumbnails()
        func ref(_ url: URL, _ kind: ChatAttachmentRef.Kind = .image) throws -> ChatAttachmentRef {
            try #require(ChatAttachmentRef(path: url.path, kind: kind))
        }
        let wide = try folder.file(
            "wide.png", ChatAttachmentTestFolder.picture(width: 1_000, height: 500))
        guard case .picture(let picture) = await thumbnails.preview(of: try ref(wide)) else {
            Issue.record("There is no small picture")
            return
        }
        #expect(picture.width == 192 && picture.height == 96)
        guard
            case .unchanged = await ChatAttachmentThumbnails.load(
                path: wide.path, isPicture: true, known: stamp(wide))
        else {
            Issue.record("The file was read again")
            return
        }
        try ChatAttachmentTestFolder.picture(width: 10, height: 10).write(to: wide)
        guard case .picture(let new) = await thumbnails.preview(of: try ref(wide)) else {
            Issue.record("There is no small picture")
            return
        }
        #expect(new.width == 10)
        try FileManager.default.removeItem(at: wide)
        guard case .missing = await thumbnails.preview(of: try ref(wide)) else {
            Issue.record("The file is not missing")
            return
        }
        #expect(thumbnails.count == 0)
        for url in [try folder.file("bad.png"), try folder.file("text.txt")] {
            guard case .icon = await thumbnails.preview(of: try ref(url)) else {
                Issue.record("The file has no icon")
                return
            }
        }
        for index in 0...ChatAttachmentThumbnails.limit {
            let url = try folder.file("\(index).png", ChatAttachmentTestFolder.picture())
            _ = await thumbnails.preview(of: try ref(url))
        }
        #expect(thumbnails.count == ChatAttachmentThumbnails.limit)
        #expect(thumbnails.cached(try ref(folder.url.appending(path: "0.png"))) == nil)
    }

    private func stamp(_ url: URL) -> ChatAttachmentThumbnails.Stamp? {
        var info = Darwin.stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return .init(
            byteCount: info.st_size, seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec)
    }
}
