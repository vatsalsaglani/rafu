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
