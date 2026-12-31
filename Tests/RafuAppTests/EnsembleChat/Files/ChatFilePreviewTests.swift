import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The preview of a file beside the chat")
@MainActor
struct ChatFilePreviewTests {
    private static let files = "Code/app"

    private func read(
        _ request: ChatSharedFileRequest, buffer: String? = nil, known: String? = nil
    ) async throws -> ChatFileContent {
        switch await ChatFileReader.read(request, buffer: buffer, known: known) {
        case .content(let content): return content
        case .refused(let refusal): throw refusal
        case .unchanged, .cancelled: throw CancellationError()
        }
    }

    private func file(_ path: String, line: Int? = nil) throws -> ChatOpenFile {
        try #require(ChatOpenFile(path: path, line: line, sessionID: "s"))
    }

    // MARK: Formats

    @Test("Markdown has its rows with their lines, and its text")
    func markdown() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let text = """
            ---
            title: Plan
            ---
            # Plan

            First words.

            | A | B |
            | - | - |
            | 1 | 2 |

            ```mermaid
            flowchart LR
              A --> B
            ```

            Last words.
            """
        try folder.write("\(Self.files)/a.md", Data(text.utf8))
        let content = try await read(folder.request("\(Self.files)/a.md"))
        guard case .markdown(let items, let lines, let isCut) = content.drawing else {
            Issue.record("No Markdown")
            return
        }
        #expect(!isCut && lines.count == items.count)
        #expect(lines.first == 1 && lines.contains(4) && lines.contains(8) && lines.last == 17)
        #expect(lines == lines.sorted())
        #expect(content.source?.text == text && content.detail == "17 lines")
    }

    @Test("A long file shows its first part, up to the end of a line, and says so")
    func cut() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let line = String(repeating: "é", count: 49) + "\n"
        let count = 25_000
        try folder.write(
            "\(Self.files)/a.txt", Data(String(repeating: line, count: count).utf8))
        let long = try await read(folder.request("\(Self.files)/a.txt"))
        let source = try #require(long.source)
        #expect(source.isCut && !source.text.contains("\u{FFFD}"))
        #expect(source.text.split(separator: "\n").allSatisfy { $0.count == 49 })
        #expect(source.lineCount == ChatFileLimits.textBytes / 99)
        let words = try #require(long.cutText(isSource: true))
        #expect(words.contains("first 2 MB of") && long.detail == nil)

        try folder.write(
            "\(Self.files)/a.md",
            Data(String(repeating: "Some words.\n\n", count: 25_000).utf8))
        let markdown = try await read(folder.request("\(Self.files)/a.md"))
        #expect(markdown.cutText(isSource: false)?.contains("first 256") == true)
        #expect(markdown.cutText(isSource: true) == nil)
    }

    @Test("A file with a zero byte has no preview, and an empty one is text")
    func binary() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("\(Self.files)/a.bin", Data([1, 0, 2]))
        try folder.write("\(Self.files)/b", Data())
        let binary = try await read(folder.request("\(Self.files)/a.bin"))
        guard case .none = binary.drawing else {
            Issue.record("A binary file shows as text")
            return
        }
        #expect(binary.source == nil)
        #expect(try await read(folder.request("\(Self.files)/b")).source?.lineCount == 0)
    }

    @Test("A picture comes from the bytes, and the same bytes are no change")
    func picture() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("\(Self.files)/a.png", ChatSharedArt.png(.window, 300, 200))
        let content = try await read(folder.request("\(Self.files)/a.png"))
        #expect(content.pixels == CGSize(width: 300, height: 200))
        guard
            case .unchanged = await ChatFileReader.read(
                try folder.request("\(Self.files)/a.png"), known: content.checksum)
        else {
            Issue.record("The same bytes are new")
            return
        }
    }

    // MARK: The rule

    @Test("A missing file, a link and a place outside the project say why")
    func refusals() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Documents/secret.md", Data("secret".utf8))
        try folder.write(".keys/a.md", Data("key".utf8))
        try FileManager.default.createSymbolicLink(
            at: folder.project.appending(path: "up"),
            withDestinationURL: folder.home.appending(path: "Documents"))
        func refusal(_ request: ChatSharedFileRequest) async -> ChatSharedRefusal? {
            if case .refused(let refusal) = await ChatFileReader.read(request) { return refusal }
            return nil
        }
        #expect(await refusal(try folder.request("\(Self.files)/none.md")) == .gone)
        #expect(await refusal(try folder.request("\(Self.files)/up/secret.md")) == .link)
        #expect(await refusal(try folder.request("Documents/secret.md")) == .needsClick)
        #expect(await refusal(try folder.request("Documents/secret.md", isGranted: true)) == nil)
        #expect(await refusal(try folder.request(".keys/a.md", isGranted: true)) == .hidden)
        // The user allowed the pictures of a folder, and no other file.
        let allowed = folder.places(allowed: ["Documents/x"])
        let home = folder.home.path(percentEncoded: false)
        #expect(allowed.place(of: "\(home)Documents/x/a.png") == .allowed)
        #expect(allowed.place(of: "\(home)Documents/x/a.md") == .home)
    }

    @Test("No picture of a Markdown file comes from the web or from a place with a click")
    func markdownPictures() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let provider = ChatFilePictureProvider(places: folder.places())
        let project = folder.project
        #expect(provider.request(project.appending(path: "a.png")) != nil)
        for url in [
            URL(string: "https://example.com/a.png")!, URL(string: "file://server/a.png")!,
            project.appending(path: "a.svg"), project.appending(path: "a.md"),
            folder.home.appending(path: "Documents/a.png"),
            project.appending(path: "../../Documents/a.png"),
        ] {
            #expect(provider.request(url) == nil, "\(url)")
        }
    }

    // MARK: Changes

    @Test("The preview follows the file: a write, a new file in its place, and its end")
    func follows() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let path = "\(Self.files)/a.txt"
        try folder.write(path, Data("one".utf8))
        let model = ChatFilePreviewModel()
        let request = try folder.request(path)
        let task = Task { await model.follow(request, isSource: false) }
        defer { task.cancel() }
        func waits(_ text: String?) async throws {
            try await until("\(text ?? "no file")") {
                text == nil
                    ? model.state == .refused(.gone)
                    : model.content(of: request.file)?.source?.text == text
            }
        }
        try await waits("one")
        try folder.write(path, Data("two".utf8))
        try await waits("two")
        try Data("three".utf8).write(to: folder.home.appending(path: path), options: .atomic)
        try await waits("three")
        try FileManager.default.removeItem(at: folder.home.appending(path: path))
        try await waits(nil)
        #expect(model.content == nil)
        try folder.write(path, Data("four".utf8))
        try await waits("four")
    }

    @Test("A view that asks before the model has the file gets the change")
    func asksEarly() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let path = "\(Self.files)/a.txt"
        try folder.write(path, Data("one".utf8))
        let request = try folder.request(path)
        let model = ChatFilePreviewModel()
        let changes = AsyncStream.makeStream(of: Void.self)
        withObservationTracking {
            #expect(model.content(of: request.file) == nil)
        } onChange: {
            changes.continuation.yield()
        }
        let task = Task { await model.follow(request, isSource: false) }
        defer { task.cancel() }
        try await until("the content") { model.content(of: request.file) != nil }
        // The change came before the content, so the stream has its value now.
        changes.continuation.finish()
        var count = 0
        for await _ in changes.stream { count += 1 }
        #expect(count == 1)
    }

    @Test("The text of an open editor wins over the disk")
    func buffer() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("\(Self.files)/a.md", Data("# Disk".utf8))
        let content = try await read(
            folder.request("\(Self.files)/a.md"), buffer: "# Not saved")
        #expect(content.source?.text == "# Not saved")
    }

    @Test(
        "Only the changed part of a text changes",
        arguments: [
            ("abc", "abc", nil, nil), ("", "a", NSRange(location: 0, length: 0), "a"),
            ("one\ntwo\n", "one\n2\n", NSRange(location: 4, length: 3), "2"),
            ("aa", "aaa", NSRange(location: 2, length: 0), "a"),
            ("a😀b", "a😁b", NSRange(location: 1, length: 2), "😁"),
            ("abc", "", NSRange(location: 0, length: 3), ""),
        ] as [(String, String, NSRange?, String?)])
    func edit(old: String, new: String, range: NSRange?, text: String?) {
        let edit = ChatFileEdit(from: old, to: new)
        #expect(edit?.range == range && edit?.text == text)
    }

    // MARK: Back and forward

    @Test("Back shows the last file, and another line of the open file is no new file")
    func trail() throws {
        var trail = ChatFileTrail()
        #expect(trail.current == nil)
        trail.open(try file("/a.md"))
        trail.open(try file("/b.md"))
        trail.open(try file("/b.md", line: 9))
        #expect(trail.files.map(\.file.name) == ["a.md", "b.md"] && trail.current?.line == 9)
        trail.step(1)
        #expect(trail.current?.file.name == "b.md")
        trail.step(-1)
        #expect(trail.current?.file.name == "a.md" && trail.neighbour(1)?.file.name == "b.md")
        trail.open(try file("/c.md"))
        #expect(trail.files.map(\.file.name) == ["a.md", "c.md"])
        for index in 0..<30 { trail.open(try file("/\(index)")) }
        #expect(trail.files.count == ChatFileTrail.limit && trail.neighbour(1) == nil)
    }

    @Test("The tab shows the opened file, and to close it forgets the files")
    func tab() throws {
        let panel = ChatPanelSelection()
        panel.openFile(try file("/a.md"))
        let id = try #require(panel.files.current).id
        panel.filePlaces.setLine(12, for: id)
        panel.openFile(try file("/b.md", line: 3))
        #expect(panel.item == .file && panel.fileKeysRequest == 0)
        panel.stepFile(-1)
        #expect(panel.files.current?.id == id && panel.filePlaces[id]?.line == 12)
        let items = ChatPanelTabs.items(cards: [], terminal: nil, hasFile: true)
        #expect(items == [.links, .file])
        #expect(ChatPanelFace.resolve(.file, card: nil) == .openFile)
        panel.closeTabs([.file], in: items)
        #expect(panel.item == .links && panel.files.files.isEmpty && panel.filePlaces[id] == nil)
    }

    @Test("The first visit goes to the line of the link, and the next one to the last place")
    func jump() throws {
        let file = try file("/a.swift", line: 40)
        let first = ChatFileJump(file, place: nil)
        #expect(first.line == 40 && first.isMarked)
        #expect(ChatFileJump(file, place: .init(isSource: true)).isMarked)
        let back = ChatFileJump(file, place: .init(line: 7))
        #expect(back.line == 7 && !back.isMarked)
    }

    // MARK: The text view

    private func words(_ text: String) -> ChatFileWords {
        ChatFileWords(text: text, lineCount: 0, isPlain: false, isCut: false)
    }

    private func lines(_ range: ClosedRange<Int>) -> String {
        range.map { "let value\($0) = \($0)\n" }.joined()
    }

    @Test("The line of the link is in view with its mark, and a change keeps the place")
    func text() throws {
        let theme = RafuThemeCatalog.resolved(identifier: "indigo", systemScheme: .dark)
        let view = ChatFileTextScrollView(name: "a.swift", theme: theme)
        defer { view.close() }
        view.isMotionAllowed = false
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.show(words(lines(1...500)), revision: 1)
        let open = try file("/a.swift", line: 300)
        view.go(to: ChatFileJump(open, place: nil))
        view.layoutSubtreeIfNeeded()
        let seen = try #require(view.visibleLines)
        #expect(seen.best == 300 && (280..<300).contains(seen.top))
        #expect(view.mark?.superview === view.textView && !view.textView.isEditable)
        #expect(view.textView.isSelectable)

        // Lines above the place, and a selection below them.
        let start = (view.textView.string as NSString).range(of: "value300").location
        view.textView.setSelectedRange(NSRange(location: start, length: 8))
        view.show(words("// new\n// new\n" + lines(1...500)), revision: 2)
        #expect(view.visibleLines?.top == seen.top + 2)
        let selected = view.textView.selectedRange()
        #expect((view.textView.string as NSString).substring(with: selected) == "value300")

        var kept: Int?
        view.keepLine = { line, _ in kept = line }
        view.close()
        #expect(kept == seen.top + 2 && view.textView.string.isEmpty)
    }

    @Test("A line after the end of the file moves nothing")
    func noLine() throws {
        let theme = RafuThemeCatalog.resolved(identifier: "khadi", systemScheme: .dark)
        let view = ChatFileTextScrollView(name: "a.txt", theme: theme)
        defer { view.close() }
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.show(words("a\nb\n"), revision: 1)
        view.go(to: ChatFileJump(try file("/a.txt", line: 900), place: nil))
        view.layoutSubtreeIfNeeded()
        #expect(view.mark == nil && view.visibleLines?.top == 1)
    }
}
