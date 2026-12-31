import AppKit
import RafuCore
import Testing

@testable import RafuApp

/// An agent in a Git worktree names a file relative to its folder, and the open
/// folder is another checkout.
@Suite("A file in a worktree", .serialized)
@MainActor
struct ChatWorktreeFileTests {
    /// `app` is the project. `fix-login` is beside it, and `agent-1` and `second` are
    /// inside, where programs keep them.
    @MainActor private final class Project {
        let base: String
        let session: WorkspaceSession
        var root: String { base + "/app" }
        var fix: String { base + "/fix-login" }
        var inner: String { root + "/.claude/worktrees/agent-1" }
        var second: String { root + "/.worktrees/second" }

        init() throws {
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "rafu-chat-worktree-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let real = try #require(realpath(folder.path, nil))
            defer { free(real) }
            base = String(cString: real)
            session = WorkspaceSession(
                restorationStore: WorkspaceRestorationStore(
                    defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-worktree"),
                    bookmarkMaker: { _ in throw CancellationError() }),
                closeSaveTracker: WorkspaceCloseSaveTracker(),
                canvasStore: WorkspaceCanvasStore(usesDisk: false))
            try write("app/README.md", "main")
            try write("app/.git/HEAD", "ref: refs/heads/main")
            for path in [fix, inner, second] {
                // As Git writes it: see `ChatWorktreesTests`.
                let entry = "\(root)/.git/worktrees/\(path.split(separator: "/").last ?? "")"
                try write("\(entry)/gitdir", "\(path)/.git\n")
                try write("\(path)/.git", "gitdir: \(entry)\n")
                try write("\(path)/README.md", "main")
            }
            session.descriptor = WorkspaceDescriptor(
                displayName: "app", location: .local(.init(path: root)))
        }

        deinit { try? FileManager.default.removeItem(atPath: base) }

        func write(_ path: String, _ text: String, age: TimeInterval = 0) throws {
            let url = URL(filePath: path.hasPrefix("/") ? path : base + "/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }

        /// As Rafu writes the path of a file in the temporary folder of macOS.
        func file(_ path: String, _ worktree: ChatWorktree? = nil, isThere: Bool = true)
            -> ChatFoundFile
        {
            .init(path: shown(path), worktree: worktree, isThere: isThere)
        }

        func shown(_ path: String) -> String {
            path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        }

        func find(_ path: String, from folder: String? = nil) async -> ChatFoundFile? {
            await ChatFileFinder.find(ChatFileLink(row: path), folder: folder, projects: [root])
        }
    }

    @Test("The folder of the agent comes first, then the project, then the other checkouts")
    func order() async throws {
        let project = try Project()
        try project.write("\(project.fix)/README.md", "fix")
        let fix = ChatWorktree(root: project.fix)
        #expect(
            await project.find("README.md", from: project.fix)
                == project.file("\(project.fix)/README.md", fix))
        #expect(await project.find("README.md") == project.file("\(project.root)/README.md"))

        // Only one other checkout has it.
        try project.write("\(project.fix)/docs/plan.md", "plan")
        #expect(
            await project.find("docs/plan.md:4")
                == project.file("\(project.fix)/docs/plan.md", fix))
        // The agent went into a folder, and Git names files from the checkout.
        #expect(
            await project.find("docs/plan.md", from: "\(project.fix)/docs")?.path
                == project.shown("\(project.fix)/docs/plan.md"))
        #expect(
            await project.find("plan.md", from: "\(project.fix)/docs")?.path
                == project.shown("\(project.fix)/docs/plan.md"))
        // An absolute path has the name of its checkout too.
        #expect(await project.find("\(project.fix)/docs/plan.md")?.worktree == fix)
        #expect(await project.find("\(project.inner)/README.md")?.worktree?.name == "agent-1")

        // Several have it: the file that changed last.
        try project.write("\(project.inner)/notes.md", "old", age: 100)
        try project.write("\(project.second)/notes.md", "new")
        #expect(await project.find("notes.md")?.worktree?.name == "second")

        // No checkout has it, and a link is no hit.
        try FileManager.default.createSymbolicLink(
            atPath: "\(project.fix)/link.md", withDestinationPath: "\(project.fix)/docs/plan.md")
        for path in ["none.md", "link.md", "docs"] {
            #expect(
                await project.find(path)
                    == project.file("\(project.root)/\(path)", isThere: false), "\(path)")
        }
        #expect(await project.find("../fix-login/README.md")?.worktree == fix)
        #expect(await ChatFileFinder.find(.init(path: "a.md"), folder: nil, projects: []) == nil)
    }

    @Test("A file in a hidden folder of the project opens, also from a worktree")
    func hiddenFolderOfTheProject() async throws {
        let project = try Project()
        try project.write("\(project.root)/.rafu/plan.md", "plan")
        let panel = ChatPanelSelection()
        let actions = ChatReplyActions()
        for folder in [nil, project.root, project.fix, project.inner] {
            await actions.previewFile(
                ChatFileLink(row: ".rafu/plan.md"), from: folder, in: project.session,
                panel: panel, showsInFinder: false
            ).value
            let open = try #require(panel.files.current)
            #expect(
                open.file.path == project.shown("\(project.root)/.rafu/plan.md")
                    && open.worktree == nil)
            #expect(try read(open, project) == "plan")
        }
        #expect(actions.notice == nil && panel.item == .file)
    }

    private func request(_ open: ChatOpenFile, _ project: Project)
        -> ChatSharedFileRequest
    {
        ChatSharedFileRequest(
            file: open.file,
            // The files of a test are in a temporary folder, which has its own rule.
            places: ChatSharedFilePlaces(
                projects: [project.root], worktrees: open.worktree.map { [$0.root] } ?? [],
                attachments: nil, temporaries: [], home: "/Users/none"),
            isGranted: false)
    }

    private func read(_ open: ChatOpenFile, _ project: Project) throws -> String? {
        String(
            data: try ChatSharedFileAccess.open(request(open, project)).data(), encoding: .utf8)
    }

    @Test("The panel reads the file of a worktree beside the project, and names the worktree")
    func panel() async throws {
        let project = try Project()
        try project.write("\(project.fix)/docs/plan.md", "plan")
        try project.write("\(project.inner)/in.md", "in")
        let panel = ChatPanelSelection()
        let actions = ChatReplyActions()
        func open(_ path: String) async throws -> ChatOpenFile {
            await actions.previewFile(
                ChatFileLink(row: path), in: project.session, panel: panel, showsInFinder: false
            ).value
            return try #require(panel.files.current)
        }
        let outside = try await open("docs/plan.md")
        #expect(request(outside, project).place == .worktree)
        #expect(try read(outside, project) == "plan")
        let line = ChatSharedFileText.line(request(outside, project), worktree: outside.worktree)
        #expect(line.hasSuffix("In worktree fix-login"))

        let inside = try await open("in.md")
        #expect(request(inside, project).place == .project)
        #expect(try read(inside, project) == "in" && inside.worktree?.name == "agent-1")
        // The editor can open it, because it is in the open folder.
        await actions.edit(inside.file, line: 1, in: project.session).value
        #expect(actions.notice == nil && project.session.openDocuments.count == 1)
        await actions.edit(outside.file, line: 1, in: project.session).value
        #expect(actions.notice?.message == ChatFileOpening.Refusal.outsideProject.message)
        #expect(project.session.openDocuments.count == 1)
    }

    @Test("A picture that is only in a worktree opens from its tile")
    func tile() async throws {
        let project = try Project()
        try project.write("\(project.fix)/shots/a.png", "x")
        let panel = ChatPanelSelection()
        let file = try #require(ChatSharedFile(path: "\(project.root)/shots/a.png", kind: .image))
        let source = ChatSharedSource(
            shared: .init(callID: nil, caption: nil, files: [file]),
            row: .event(.init(sessionID: "s", line: 1)),
            agent: ChatFixtures.agent(
                "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done),
            panel: panel, session: project.session, actions: ChatReplyActions(),
            folder: project.fix)
        source.open(0)
        #expect(panel.item == .shared)
        try await until("the file of the worktree") { panel.item == .file }
        #expect(panel.files.current?.file.path == project.shown("\(project.fix)/shots/a.png"))
        #expect(panel.files.current?.worktree?.name == "fix-login")
    }

    @Test("A link outside the rows opens the file, or a notice says why not")
    func noSilentLink() async throws {
        let project = try Project()
        try project.write("\(project.root)/.rafu/plan.md", "plan")
        let board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        let state = EnsembleChatViewStates.shared.state(for: board)
        func click(_ text: String, _ session: WorkspaceSession) async throws {
            let link = try #require(URL(string: text).flatMap { ChatFileLink($0) })
            await ChatLinkOpening.open(
                link, on: board, session: session, view: .chat, showsInFinder: false
            ).value
        }
        try await click(".rafu/plan.md:2", project.session)
        #expect(state.actions.notice == nil && state.panel.item == .file)
        #expect(state.panel.files.current?.line == 2)

        // A name that cannot be in a label.
        try await click("/p/a%0Ab.md", project.session)
        #expect(state.actions.notice?.message == "Rafu cannot show a file with this name.")
        // No open folder.
        let empty = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-worktree-empty"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        try await click("a.md", empty)
        #expect(state.actions.notice?.message == ChatFileOpening.Refusal.noProject.message)
        #expect(state.panel.files.files.count == 1)

        // A press on "Show" counts for the conversation whose files are open.
        let file = try #require(ChatSharedFile(path: "/p/a.png", kind: .image))
        state.panel.openShared(
            .init(
                shared: .init(callID: nil, caption: nil, files: [file]), index: 0,
                card: .init(rawValue: UUID()), row: .event(.init(sessionID: "s", line: 1)),
                sessionID: "s", conversation: "c"))
        try await click("README.md", project.session)
        #expect(state.panel.files.current?.sessionID == "s")
        #expect(state.panel.files.current?.conversation == "c")
        #expect(state.actions.notice == nil)
    }

    @Test("A web link that a full Ensemble cannot open gives a notice in the chat")
    func webLinkNotice() throws {
        let project = try Project()
        var document = CanvasDocument(title: "Chat")
        document.cards = (0..<CanvasLimits.cards).map {
            CanvasCard(title: "\($0)", content: .note(snapshot: ""))
        }
        let board = CanvasBoardState(document: document)
        ChatLinkOpening.follow(
            try CanvasWebDestination(typed: "https://example.com/a"), on: board,
            session: project.session, view: .chat)
        let state = EnsembleChatViewStates.shared.state(for: board)
        #expect(state.actions.notice?.message == board.notice?.message)
        #expect(state.actions.notice != nil)
    }

    @Test("The folder of a reply goes to its row")
    func rowFolder() {
        var log = ChatConversationLog()
        log.append(
            [
                ChatEvent(
                    id: .init(sessionID: "s", line: 1), order: 1, timestamp: nil,
                    kind: .agentReply(text: "See docs/plan.md"), folder: "/p/fix")
            ], arrival: nil)
        let events = log.content(with: []).events
        #expect(events.map(\.folder) == ["/p/fix"])
        for program in [ChatProgram.claudeCode, .codex] {
            let rows = ChatRowMapper(
                events: events, capabilities: .verified(for: program), program: program
            ).content().rows
            #expect(rows.map(\.folder) == ["/p/fix"])
        }
    }
}
