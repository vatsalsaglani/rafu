import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("A file that a reply names")
@MainActor
struct ChatFileOpeningTests {
    private struct Project: ~Copyable {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-chat-file-\(UUID().uuidString)", directoryHint: .isDirectory)
        var root: URL { folder.appending(path: "project", directoryHint: .isDirectory) }

        init() throws {
            let files = FileManager.default
            try files.createDirectory(
                at: root.appending(path: "Sources"), withIntermediateDirectories: true)
            try Data("a".utf8).write(to: root.appending(path: "Sources/a b.swift"))
            try Data("s".utf8).write(to: folder.appending(path: "secret.txt"))
            for (link, target) in [
                ("out.txt", folder.appending(path: "secret.txt")), ("up", folder),
                ("inside.swift", root.appending(path: "Sources/a b.swift")),
            ] {
                try files.createSymbolicLink(
                    at: root.appending(path: link), withDestinationURL: target)
            }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    @Test("Only a real file in the project passes, and no link in any part")
    func rule() async throws {
        let project = try Project()
        let root = project.root
        func refusal(_ path: String) async -> ChatFileOpening.Refusal? {
            do {
                _ = try await ChatFileOpening.checked(path, root: root)
                return nil
            } catch { return error as? ChatFileOpening.Refusal }
        }
        #expect(
            try await ChatFileOpening.checked("./Sources//a b.swift", root: root)
                == "Sources/a b.swift")
        for path in [
            "../secret.txt", "Sources/../../secret.txt", "/etc/hosts", "~/.ssh/id", "", ".",
            "a\nb",
        ] {
            #expect(await refusal(path) == .outsideProject, "\(path)")
        }
        for path in ["out.txt", "up/secret.txt", "inside.swift"] {
            #expect(await refusal(path) == .link, "\(path)")
        }
        #expect(await refusal("Sources/none.swift") == .notThere)
        #expect(await refusal("Sources") == .notAFile)
        #expect(await refusal("Sources/a b.swift/x") == .notAFile)
    }

    @Test("A click opens the file in the editor, and a refusal gives a notice")
    func open() async throws {
        let project = try Project()
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-file"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        var refused: String?
        func click(_ path: String) async {
            refused = nil
            await ChatFileOpening.open(
                ChatFileLink(row: path), in: session, reveal: { _ in Issue.record("Finder") },
                refuse: { refused = $0 }
            ).value
        }
        await click("Sources/a b.swift")
        #expect(refused == ChatFileOpening.Refusal.noProject.message)

        session.descriptor = WorkspaceDescriptor(
            displayName: "Project", location: .local(.init(path: project.root.path)))
        await click("up/secret.txt")
        #expect(refused == ChatFileOpening.Refusal.link.message)
        #expect(session.openDocuments.isEmpty)

        await click("Sources/a b.swift")
        #expect(refused == nil)
        #expect(session.openDocuments.map(\.url.lastPathComponent) == ["a b.swift"])
    }

    @Test(
        "A link that an agent writes as a path is a file, with its line",
        arguments: [
            (".rafu/report.md", ".rafu/report.md", nil, nil),
            ("/p/a%20b/README.md:45", "/p/a b/README.md", 45, 1),
            ("README.md:45", "README.md", 45, 1),
            ("Sources/a.swift:12:7", "Sources/a.swift", 12, 7),
            ("Sources/a.swift:12-20", "Sources/a.swift", 12, 1),
            ("Sources/a.swift#L9", "Sources/a.swift", 9, 1),
            ("file:///p/a.md#L3C2", "/p/a.md", 3, 2),
            ("~/notes/a.md", "/home/notes/a.md", nil, nil),
        ] as [(String, String, Int?, Int?)])
    func fileLink(text: String, path: String, line: Int?, column: Int?) throws {
        let url = try #require(URL(string: text))
        let link = try #require(ChatFileLink(url, home: "/home"))
        #expect(link.path == path)
        #expect(link.location?.line == line && link.location?.column == column)
    }

    @Test(
        "A path in a row of a view can have a line, and any other character is the name",
        arguments: [
            ("Sources/a b.swift", "Sources/a b.swift", nil), ("a%20b.md", "a%20b.md", nil),
            ("docs/plan.md:12", "docs/plan.md", 12), ("docs/plan.md#L9", "docs/plan.md", 9),
            ("/p/a.md:12-20", "/p/a.md", 12), ("~/a.md:3:4", "/home/a.md", 3),
            ("file:///p/a%20b.md", "/p/a b.md", nil), ("a#b.md", "a#b.md", nil),
            ("a:b", "a:b", nil),
        ] as [(String, String, Int?)])
    func row(text: String, path: String, line: Int?) {
        let link = ChatFileLink(row: text, home: "/home")
        #expect(link.path == path && link.location?.line == line)
    }

    @Test("A link in a file starts at the folder of that file")
    func linkInFile() throws {
        let folder = URL(filePath: "/p/docs", directoryHint: .isDirectory)
        let link = try #require(URL(string: "../a.swift:9").flatMap { ChatFileLink($0) })
        #expect(link.below(folder).absolutePath(in: nil) == "/p/a.swift")
        #expect(link.below(folder).location?.line == 9)
        #expect(ChatFileLink(path: "/q/a.md").below(folder).path == "/q/a.md")
    }

    @Test(
        "Other links are not files",
        arguments: [
            "https://example.com/a.md", "http://localhost:3000/", "mailto:a@example.com", "#part",
            "rafu-picture:1", "file://server/share/a.md", "//example.com/a", "localhost:3000",
        ])
    func otherLink(text: String) throws {
        let url = try #require(URL(string: text))
        #expect(ChatFileLink(url) == nil)
    }

    @Test("A click on a path opens a project file, and only shows other places in Finder")
    func openLink() async throws {
        let project = try Project()
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-file-link"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        session.descriptor = WorkspaceDescriptor(
            displayName: "Project", location: .local(.init(path: project.root.path)))
        var shown: [String] = []
        var refused: [String] = []
        func click(_ text: String, finder: Bool = false) async throws {
            let url = try #require(URL(string: text))
            let link = try #require(ChatFileLink(url))
            await ChatFileOpening.open(
                link, in: session, showsInFinder: finder,
                reveal: { shown.append($0.lastPathComponent) }, refuse: { refused.append($0) }
            ).value
        }
        let folder = project.folder.path(percentEncoded: false)
        try await click("Sources")
        try await click("\(folder)secret.txt")
        try await click("Sources/a%20b.swift", finder: true)
        #expect(shown == ["Sources", "secret.txt", "a b.swift"] && refused.isEmpty)
        #expect(session.openDocuments.isEmpty)

        try await click("up/secret.txt")
        try await click("Sources/none.swift")
        try await click("\(folder)none.txt")
        #expect(
            refused == [
                ChatFileOpening.Refusal.link.message, ChatFileOpening.Refusal.notThere.message,
                ChatFileOpening.Refusal.missing,
            ])
        #expect(shown.count == 3 && session.openDocuments.isEmpty)

        try await click("\(folder)project/Sources/a%20b.swift:1")
        #expect(session.openDocuments.map(\.url.lastPathComponent) == ["a b.swift"])
        #expect(shown.count == 3 && refused.count == 3)
    }

    @Test("In the chat a click shows a file beside it, and a folder in Finder")
    func openInPanel() async throws {
        let project = try Project()
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-file-panel"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        var finder: [String] = []
        var refused: [String] = []
        var seen: [String] = []
        func click(_ text: String, finder isFinder: Bool = false) async throws {
            let url = try #require(URL(string: text))
            let link = try #require(ChatFileLink(url))
            await ChatFileOpening.openInPanel(
                link, in: session, showsInFinder: isFinder,
                reveal: { finder.append($0.lastPathComponent) }, refuse: { refused.append($0) },
                preview: { seen.append("\($0.path.split(separator: "/").suffix(2)) \($1 ?? 0)") }
            ).value
        }
        try await click("Sources/a%20b.swift")
        #expect(refused == [ChatFileOpening.Refusal.noProject.message] && seen.isEmpty)

        session.descriptor = WorkspaceDescriptor(
            displayName: "Project", location: .local(.init(path: project.root.path)))
        try await click("Sources/a%20b.swift:7")
        // The panel says what is wrong with these.
        try await click("Sources/none.swift")
        try await click("up/secret.txt")
        try await click("Sources/../../secret.txt")
        #expect(
            seen == [
                #"["Sources", "a b.swift"] 7"#, #"["Sources", "none.swift"] 0"#,
                #"["up", "secret.txt"] 0"#,
                "[\"\(project.folder.lastPathComponent)\", \"secret.txt\"] 0",
            ])
        #expect(finder.isEmpty && refused.count == 1)
        try await click("Sources")
        try await click("Sources/a%20b.swift", finder: true)
        #expect(finder == ["Sources", "a b.swift"] && seen.count == 4)
        #expect(session.openDocuments.isEmpty)
    }

    @Test("Edit opens the file of the preview in the editor, and only a file of the project")
    func edit() async throws {
        let project = try Project()
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-file-edit"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        session.descriptor = WorkspaceDescriptor(
            displayName: "Project", location: .local(.init(path: project.root.path)))
        let actions = ChatReplyActions()
        func edit(_ url: URL) async throws {
            let path = url.standardizedFileURL.path(percentEncoded: false)
            let file = try #require(ChatSharedFile(path: path, kind: .file))
            await actions.edit(file, line: 1, in: session).value
        }
        try await edit(project.folder.appending(path: "secret.txt"))
        #expect(actions.notice?.message == ChatFileOpening.Refusal.outsideProject.message)
        try await edit(project.root.appending(path: "Sources/a b.swift"))
        #expect(actions.notice == nil)
        #expect(session.openDocuments.map(\.url.lastPathComponent) == ["a b.swift"])
    }

    @Test("A refusal of the board shows in the chat, and an old notice does not")
    func links() {
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        let actions = ChatReplyActions()
        board.showNotice("Old")
        actions.openLink({}, on: board)
        #expect(actions.notice == nil)
        actions.openLink({ board.showNotice("This Ensemble is full.") }, on: board)
        #expect(actions.notice?.message == "This Ensemble is full.")
    }
}
