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
        let actions = ChatReplyActions()
        await actions.openFile("Sources/a b.swift", in: session).value
        #expect(actions.notice?.message == ChatFileOpening.Refusal.noProject.message)

        session.descriptor = WorkspaceDescriptor(
            displayName: "Project", location: .local(.init(path: project.root.path)))
        await actions.openFile("up/secret.txt", in: session).value
        #expect(actions.notice?.message == ChatFileOpening.Refusal.link.message)
        #expect(session.openDocuments.isEmpty)

        await actions.openFile("Sources/a b.swift", in: session).value
        #expect(actions.notice == nil)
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
