import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Pictures in notes")
@MainActor
struct CanvasNotePicturesTests {
    // MARK: Markdown

    @Test(
        "A picture line reads and writes the same Markdown",
        arguments: [
            "![](a.png)", "![]()", "![The board](.rafu/ensemble-assets/x.png \"width=small\")",
            "![a \\[b\\] c](x%20y.png \"width=medium\")", "![x](a.png \"Title width=small\")",
        ])
    func roundTrip(line: String) throws {
        #expect(try #require(CanvasNotePicture(line: line)).markdown == line)
    }

    @Test(
        "Other lines are not one picture",
        arguments: [
            "text ![a](b.png)", "![a](b.png) text", "![a](b.png) ![c](d.png)", "[a](b.png)",
            "![a](b.png \"open)", "![a](<b c.png>)", "![[a]](b.png)", "",
        ])
    func notAPicture(line: String) { #expect(CanvasNotePicture(line: line) == nil) }

    @Test("Only a file of the workspace is loaded")
    func files() {
        let root = URL(filePath: "/work/space", directoryHint: .isDirectory)
        func file(_ path: String) -> String? {
            CanvasNotePicture(path: path).file(
                baseURL: CanvasNoteLink.baseURL(for: root), root: root)
        }
        #expect(file("pics/a%20b.png") == "pics/a b.png")
        #expect(file("../out.png") == nil)
        #expect(file("/etc/a.png") == nil)
        #expect(file("https://example.com/a.png") == nil)
        #expect(file("") == nil)
    }

    private func applied(_ result: CanvasNoteFormatResult?, _ source: String) -> String {
        guard let result else { return "<nil>" }
        return (source as NSString).replacingCharacters(
            in: result.range, with: result.replacement)
    }

    @Test("A new picture has a block of its own, and never cuts another block")
    func insertPlaces() {
        let picture = [CanvasNotePicture(path: "p.png")]
        func made(_ place: CanvasNotePictureEdits.Place, _ source: String) -> String {
            applied(CanvasNotePictureEdits.insert(picture, at: place, in: source), source)
        }
        #expect(made(.caret(0), "") == "![](p.png)\n\n")
        #expect(made(.caret(2), "One\n\nTwo") == "One\n\n![](p.png)\n\nTwo")
        #expect(made(.before(5), "One\n\nTwo") == "One\n\n![](p.png)\n\nTwo")
        // The text changed while the file was read: offset 6 is in "Two".
        #expect(made(.before(6), "One\n\nTwo") == "One\n\nTwo\n\n![](p.png)\n\n")
        #expect(made(.before(99), "One") == "One\n\n![](p.png)\n\n")
        // In the empty frame.
        #expect(made(.caret(6), "One\n\n![]()\n\nTwo") == "One\n\n![](p.png)\n\nTwo")
        // Below the whole list.
        #expect(made(.caret(3), "- a\n- b\n\nEnd") == "- a\n\n![](p.png)\n\n- b\n\nEnd")
        let two = [CanvasNotePicture(path: "a.png"), CanvasNotePicture(path: "b.png")]
        #expect(
            applied(CanvasNotePictureEdits.insert(two, at: .caret(0), in: ""), "")
                == "![](a.png)\n\n![](b.png)\n\n")
    }

    @Test("Width, caption and remove change only the picture")
    func changes() {
        let source = "One\n\n![](p.png)\n\nTwo\n"
        let outline = CanvasNoteOutline(source)
        func made(_ change: CanvasNotePictureEdits.Change) -> String {
            applied(
                CanvasNotePictureEdits.change(change, of: 1, in: source, outline: outline), source)
        }
        #expect(made(.width(.small)) == "One\n\n![](p.png \"width=small\")\n\nTwo\n")
        #expect(made(.caption(" A\nb ")) == "One\n\n![Ab](p.png)\n\nTwo\n")
        #expect(made(.remove) == "One\n\nTwo\n")
        #expect(
            CanvasNotePictureEdits.change(.remove, of: 0, in: source, outline: outline) == nil)
        #expect(CanvasNotePicture.Width.nearest(to: 0.4) == .small)
        #expect(CanvasNotePicture.Width.nearest(to: 0.6) == .medium)
        #expect(CanvasNotePicture.Width.nearest(to: 0.9) == .full)
    }

    @Test("Read mode draws a workspace picture; web and SVG pictures stay with Markdown")
    func rows() {
        let base = URL(filePath: "/work/", directoryHint: .isDirectory)
        func face(_ source: String) -> CanvasNoteRow.Face? {
            CanvasNoteRow.rows(in: source, layout: CanvasNoteLayout(.panel), baseURL: base).first?
                .face
        }
        #expect(face("![a](b.png)") == .picture(CanvasNotePicture(caption: "a", path: "b.png")))
        #expect(face("![]()") == .picture(CanvasNotePicture()))
        #expect(face("![a](https://example.com/b.png)") == .paragraph)
        #expect(face("![a](b.svg)") == .paragraph)
        #expect(face("text ![a](b.png)") == .paragraph)
    }

    // MARK: Files

    private static func png(_ side: Int = 4) throws -> Data {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    private final class Folder {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory
                .appending(path: "rafu-note-pictures-\(UUID())").resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        func has(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: url.appending(path: path).path)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test("Pictures go to the folder of the workspace, and a full folder refuses")
    func store() async throws {
        let folder = try Folder()
        let files = CanvasNotePictureFiles(
            policy: RafuAttachmentPolicy(
                maximumFileBytes: 1_024 * 1_024, maximumTotalBytes: 4 * 1_024 * 1_024,
                maximumFileCount: 2, whenFull: .refuse))
        let note = UUID()
        let png = try Self.png()
        let paths = try await files.save([.imageData(png)], root: folder.url, note: note)
        let path = try #require(paths.first)
        #expect(path.hasPrefix(".rafu/ensemble-assets/") && path.hasSuffix(".png"))
        #expect(folder.has(path))
        // All or none: the second picture does not fit.
        await #expect(throws: (any Error).self) {
            _ = try await files.save(
                [.imageData(png), .imageData(png)], root: folder.url, note: note)
        }
        #expect(folder.has(path))
        #expect(
            try FileManager.default.contentsOfDirectory(
                atPath: folder.url.appending(path: CanvasNotePictureFiles.folder).path
            ).filter { $0.hasSuffix(".png") }.count == 1)
        await #expect(throws: (any Error).self) {
            _ = try await files.save(
                [.imageData(Data("no picture".utf8))], root: folder.url, note: note)
        }
    }

    @Test("A folder that is a link is refused")
    func link() async throws {
        let folder = try Folder()
        let other = try Folder()
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: ".rafu"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appending(path: CanvasNotePictureFiles.folder),
            withDestinationURL: other.url)
        let png = try Self.png()
        await #expect(throws: (any Error).self) {
            _ = try await CanvasNotePictureFiles().save(
                [.imageData(png)], root: folder.url, note: UUID())
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.url.path).isEmpty)
    }

    @Test("Clean-up takes only a picture that nothing can bring back")
    func cleanUp() async throws {
        let folder = try Folder()
        let files = CanvasNotePictureFiles()
        let png = try Self.png()
        func add(_ note: UUID) async throws -> String {
            try #require(
                try await files.save([.imageData(png)], root: folder.url, note: note).first)
        }
        let note = UUID()
        let unused = try await add(note)
        let used = try await add(note)
        let elsewhere = try await add(note)
        let onBoard = try await add(note)
        let exported = try await add(note)
        files.noteHas([elsewhere], note: UUID())
        files.keep(in: ["![](\(exported))"])
        files.noteClosed(note, text: "![](\(used))") { ["![](\(onBoard))"] }
        await files.cleanUp?.value
        #expect(!folder.has(unused))
        for path in [used, elsewhere, onBoard, exported] { #expect(folder.has(path)) }

        // Boards that cannot be read: nothing goes away.
        let second = UUID()
        let unknown = try await add(second)
        files.noteClosed(second, text: "") { nil }
        await files.cleanUp?.value
        #expect(folder.has(unknown))
    }

    @Test("An open note keeps a removed picture for Undo, and gives its last text when it closes")
    func undoKeepsPicture() async {
        var closed: [String] = []
        do {
            let buffer = CanvasNoteBuffer(snapshot: "One\n")
            buffer.closed = { closed.append($1) }
            #expect(buffer.insert([CanvasNotePicture(path: "p.png")], at: .caret(4)))
            #expect(buffer.markdown == "One\n\n![](p.png)\n\n")
            buffer.undo()
            #expect(buffer.markdown == "One\n")
            #expect(closed.isEmpty)
            buffer.redo()
            #expect(buffer.markdown.contains("![](p.png)"))
        }
        #expect(await waitUntil { !closed.isEmpty })
        #expect(closed == ["One\n\n![](p.png)\n\n"])
    }

    @Test("A picture that makes the note too large changes nothing")
    func limit() {
        let full = String(repeating: "x", count: CanvasLimits.noteBytes - 4)
        let buffer = CanvasNoteBuffer(snapshot: full)
        #expect(!buffer.insert([CanvasNotePicture(path: "p.png")], at: .caret(0)))
        #expect(buffer.markdown == full)
        #expect(!buffer.canUndo)
    }

    @Test("More pictures have fewer pixels, and a lease counts the bytes that it uses")
    func pixels() async throws {
        #expect(CanvasNotePictureImages.pixels(count: 1) == 1_024)
        #expect(CanvasNotePictureImages.pixels(count: 20) < 400)
        #expect(CanvasNotePictureImages.pixels(count: 5_000) == 160)
        let folder = try Folder()
        try Self.png(64).write(to: folder.url.appending(path: "a.png"))
        let pool = CanvasImagePool()
        var lease: CanvasImagePool.Lease? = try await pool.load(
            path: "a.png", root: folder.url, pixels: 1_024)
        #expect(pool.reservedBytes > 0 && pool.reservedBytes <= 64 * (64 * 4 + 64))
        #expect(lease != nil)
        lease = nil
        #expect(pool.reservedBytes == 0)
    }

    // MARK: Consent

    @Test("A file from outside the workspace is copied only after the user agrees")
    func consent() async throws {
        let fixture = try await CanvasAgentFixture()
        let root = try Folder()
        let outside = try Folder()
        let picture = outside.url.appending(path: "shot.png")
        try Self.png().write(to: picture)
        let session = fixture.session
        session.descriptor = WorkspaceDescriptor(
            displayName: "Notes",
            location: .local(LocalWorkspaceReference(path: root.url.path)))
        let board = fixture.board
        let card = fixture.cards[1]
        let buffer = try #require(session.canvasResources[board.id]?.note(for: card))
        let before = buffer.markdown
        let suite = TestDefaultsSuite.name("dev.rafu.note-picture-consent")
        let preferences = CanvasAssetImportPreferences(suiteName: suite)
        let target = CanvasNotePictureTarget(card: card.id)
        await session.addNotePictures(
            files: [picture], to: target, on: board.id, preferences: preferences)
        let request = try #require(board.pendingAssetImport)
        #expect(request.note == target)
        #expect(buffer.markdown == before)
        #expect(!root.has(CanvasNotePictureFiles.folder))

        board.pendingAssetImport = nil
        await session.importNotePictures(request)
        #expect(buffer.markdown.contains("](.rafu/ensemble-assets/"))
        let path = try #require(
            CanvasNotePictureEdits.paths(
                in: buffer.markdown, folder: CanvasNotePictureFiles.folder
            ).first)
        #expect(root.has(path))

        // A file of the workspace stays where it is, with no question.
        try Self.png().write(to: root.url.appending(path: "in side.png"))
        await session.addNotePictures(
            files: [root.url.appending(path: "in side.png")], to: target, on: board.id,
            preferences: preferences)
        #expect(board.pendingAssetImport == nil)
        #expect(buffer.markdown.contains("![](in%20side.png)"))

        // Another file is refused with a notice.
        let text = outside.url.appending(path: "a.txt")
        try Data("x".utf8).write(to: text)
        let now = buffer.markdown
        await session.addNotePictures(
            files: [text], to: target, on: board.id, preferences: preferences)
        #expect(buffer.markdown == now)
        #expect(board.notice != nil)
    }

    @Test("Pasted pictures have their own rules, and text stays text")
    func pasteboard() throws {
        let board = NSPasteboard(name: .init("rafu-note-\(UUID())"))
        defer { board.releaseGlobally() }
        board.setString("plain", forType: .string)
        #expect(CanvasNotePasteboard.pictures(board) == nil)
        board.clearContents()
        let png = try Self.png()
        board.setData(png, forType: .png)
        #expect(CanvasNotePasteboard.pictures(board) == .data(png))
        board.clearContents()
        let file = URL(filePath: "/tmp/a.png")
        board.writeObjects([file as NSURL])
        #expect(CanvasNotePasteboard.pictures(board) == .files([file]))
    }

    @Test("The slash menu makes the empty frame, with the caret after it")
    func slashEntry() throws {
        #expect(CanvasNoteMenuItem.filtered("photo").map(\.title) == ["Image"])
        let source = "One\n\n/im"
        let result = try #require(
            CanvasNoteBlockEdits.insert(
                .image, in: source, trigger: NSRange(location: 5, length: 3)))
        let text = applied(result, source)
        #expect(text == "One\n\n![]()")
        // The box is there, so its source needs no selection.
        #expect(result.selection == NSRange(location: 10, length: 0))
    }
}
