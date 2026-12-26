import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The seams that let the Customize page draw the real views with sample values.
/// Each default must keep what the app does. Nothing here writes outside a
/// temporary folder.
@Suite("Seams for the live preview")
@MainActor
struct PreviewSeamsTests {
    // MARK: The board store

    @Test("A store with no disk makes no folder, no lock file and no board file")
    func storeWithoutDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "rafu-preview-seams-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appending(path: "state")
        let workspace = root.appending(path: "workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        let persistence = CanvasPersistenceStore(directory: state)

        let store = WorkspaceCanvasStore(persistence: persistence, usesDisk: false)
        #expect(await store.configure(root: workspace) == false)
        await store.refreshLibrary()
        #expect(await store.create(title: "Orb redesign") == nil)
        #expect(await store.open(CanvasID()) == nil)
        #expect(await store.openFile(atRelativePath: "board.rafuensemble") == nil)
        #expect(await store.flushAll())
        // The Ensemble bar asks for the list when it shows.
        let session = Self.session(at: workspace, store: store)
        #expect(session.rootURL != nil)
        await session.prepareCanvasLibrary()
        #expect(await session.createCanvas(named: "Orb redesign") == false)
        #expect(!FileManager.default.fileExists(atPath: state.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.path).isEmpty)

        // The default is a store on the disk, as before.
        let normal = WorkspaceCanvasStore(persistence: persistence)
        #expect(await normal.configure(root: workspace))
        #expect(await normal.create(title: "Orb redesign") != nil)
        #expect(FileManager.default.fileExists(atPath: state.path))
    }

    // MARK: Defaults

    @Test("Without a value, each view reads what it read before")
    func defaults() {
        let session = Self.session()
        #expect(
            WindowTitlebarRow(session: session, isFullScreen: false).workspaces
                === SavedWorkspacesModel.shared)
        #expect(
            WindowTitlebarRow(session: session, isFullScreen: false, workspaces: nil).workspaces
                == nil)
        #expect(WorkspaceStatusBar(session: session).showsAppItems)
        #expect(RafuModelPickerPopover(content: Self.picker()) { _ in }.takesFocus)
    }

    // MARK: The card

    @Test("A terminal card draws the content, agent, status and time of the environment")
    func cardValues() throws {
        var card = CanvasCard(
            title: "Codex", rect: .init(x: 0, y: 0, width: 320, height: 160),
            content: .terminal(groupID: TerminalGroupID()))
        var shown = 0
        func picture(
            _ cli: ConductorCLIID? = nil, _ status: AgentCardStatus = .done,
            _ elapsed: String? = nil
        ) throws -> Data {
            let board = Self.board([card])
            let content = AnyView(Color.red.onAppear { shown += 1 })
            let standIns = cli.map {
                CanvasCardStandIns([
                    card.id: .init(cli: $0, status: status, elapsed: elapsed, content: content)
                ])
            }
            let view = CanvasCardShell(card: card, board: board, session: Self.session())
                .frame(width: card.rect.width, height: card.rect.height)
                .environment(CanvasInteractionState())
                .environment(standIns)
                .rafuTheme(RafuThemeCatalog.indigo)
            let mounted = Mounted(view, size: CGSize(width: card.rect.width, height: 160))
            defer { mounted.close() }
            return try mounted.picture()
        }

        let without = try picture()
        #expect(shown == 0)
        let done = try picture(.codex)
        #expect(shown == 1)
        #expect(done != without)
        #expect(try picture(.codex) == done)
        #expect(try picture(.claudeCode) != done)
        #expect(try picture(.codex, .failed) != done)
        #expect(try picture(.codex, .done, "2m") != done)
        // A narrow header drops the time first, as for a live terminal.
        card.rect.width = 236
        #expect(try picture(.codex, .done, "2m") == picture(.codex))
    }

    // MARK: The model picker

    @Test("The picker takes the keys, and with takesFocus false it does not")
    func pickerFocus() throws {
        for hasSearch in [true, false] {
            let content = Self.picker(rows: hasSearch ? 40 : 3)
            #expect(content.values.hasSearch == hasSearch)
            // SwiftUI focuses a text field only in the active app, which a test is
            // not: the long list has no counter-check.
            for takesFocus in hasSearch ? [false] : [true, false] {
                let mounted = Mounted(
                    RafuModelPickerPopover(content: content, takesFocus: takesFocus) { _ in },
                    size: CGSize(width: 248, height: 420))
                defer { mounted.close() }
                #expect(
                    (mounted.window.firstResponder !== mounted.window) == takesFocus,
                    "search \(hasSearch), takesFocus \(takesFocus)")
            }
        }
    }

    // MARK: The editor tab strip

    @Test("The tab strip draws from a group and a session, without the editor")
    func tabStrip() throws {
        func picture(_ names: [String]) throws -> Data {
            let session = Self.session()
            session.openDocuments = names.map {
                EditorDocument(url: Self.root.appending(path: $0))
            }
            var group = EditorGroupState()
            for document in session.openDocuments {
                group.insert(EditorTabState(resource: .file(document.url)))
            }
            let mounted = Mounted(
                EditorGroupTabBar(group: group, terminalIdentities: [:], session: session)
                    .rafuTheme(RafuThemeCatalog.indigo),
                size: CGSize(width: 480, height: 40))
            defer { mounted.close() }
            return try mounted.picture()
        }
        #expect(try picture(["OrbView.swift"]) != picture([]))
    }

    // MARK: Parts

    @Test("A part reports its frame only in a preview")
    func partFrame() {
        let frames = RafuPreviewPartFrames()
        var asked = 0
        let view = VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 30).previewPart(.titleRow)
            Color.clear.frame(width: 50, height: 70).previewPart(.rail)
            Color.clear.previewPart(.links) {
                asked += 1
                return CGRect(x: 10, y: 20, width: 30, height: 40)
            }
            Color.clear.previewPart(.emptyBoard) { .null }
        }
        .frame(width: 200, height: 300)
        .coordinateSpace(.named(RafuPreviewPartFrames.space))

        let app = Mounted(view, size: CGSize(width: 200, height: 300))
        defer { app.close() }
        #expect(asked == 0)

        let preview = Mounted(view.environment(frames), size: CGSize(width: 200, height: 300))
        defer { preview.close() }
        #expect(asked > 0)
        #expect(frames[.titleRow] == CGRect(x: 0, y: 0, width: 200, height: 30))
        #expect(frames[.rail] == CGRect(x: 0, y: 30, width: 50, height: 70))
        #expect(frames[.links] == CGRect(x: 10, y: 120, width: 30, height: 40))
        #expect(frames[.emptyBoard] == nil)
        #expect(frames[.editor] == nil)
    }

    @Test("The real views name all the parts")
    func realParts() throws {
        let suite = TestDefaultsSuite.name("preview-seams")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let frames = RafuPreviewPartFrames()
        let interaction = CanvasInteractionState()
        let session = Self.session()
        let claude = CanvasCard(
            title: "Claude", rect: .init(x: 16, y: 16, width: 236, height: 120),
            content: .terminal(groupID: TerminalGroupID()))
        let codex = CanvasCard(
            title: "Codex", rect: .init(x: 16, y: 160, width: 236, height: 120),
            content: .terminal(groupID: TerminalGroupID()))
        let note = CanvasCard(
            title: "Brief", rect: .init(x: 320, y: 16, width: 200, height: 200),
            content: .note(snapshot: "Three states."))
        let board = Self.board(
            [claude, codex, note], links: [CanvasConnection(from: claude.id, to: note.id)])
        board.focusedCardID = claude.id
        session.canvasResources[board.id] = CanvasBoardResources(board: board, session: session)
        let empty = Self.board([])
        empty.visibleSize = CGSize(width: 800, height: 500)
        let standIns = CanvasCardStandIns(
            Dictionary(
                uniqueKeysWithValues: [claude, codex].map {
                    ($0.id, .init(cli: .codex, status: .done, content: AnyView(Color.red)))
                }))

        func preview(_ view: some View) -> Mounted {
            Mounted(
                view.frame(width: 800, height: 500, alignment: .topLeading)
                    .coordinateSpace(.named(RafuPreviewPartFrames.space))
                    .environment(frames).environment(interaction).environment(standIns)
                    .environment(\.ensembleViewModes, CanvasViewModeStore(defaults: defaults))
                    .rafuTheme(RafuThemeCatalog.indigo),
                size: CGSize(width: 800, height: 500))
        }
        func expect(_ parts: Set<RafuPreviewPart>, _ comment: Comment) {
            #expect(Set(RafuPreviewPart.allCases.filter { frames[$0] != nil }) == parts, comment)
        }

        let window = preview(
            VStack(spacing: 0) {
                WindowTitlebarRow(session: session, isFullScreen: false, workspaces: nil)
                HStack(spacing: 0) {
                    WorkbenchNavigatorColumn(
                        session: session, edge: .leading, showsShortcutHints: false)
                    EditorCanvasView(session: session, openFolder: {})
                }
                WorkspaceStatusBar(session: session, showsAppItems: false)
            })
        expect([.titleRow, .rail, .sidebar, .editor], "the window")
        #expect(frames[.rail]?.width == WorkspaceActivityRail.width)
        #expect(frames[.titleRow]?.height == WindowTitlebarRow.height)
        #expect(frames[.editor]?.maxX == 800)
        window.close()
        expect([], "a view that goes takes its part with it")

        let shown = preview(
            VStack(spacing: 0) {
                CanvasBar(board: board, session: session, interaction: interaction)
                ZStack(alignment: .topLeading) {
                    CanvasDotGrid(viewport: board.viewport)
                    CanvasEdgeLayer(board: board, session: session)
                    ForEach(board.cards) { card in
                        CanvasCardShell(card: card, board: board, session: session)
                            .modifier(
                                CanvasCardPlacement(
                                    id: card.id, rect: card.rect, viewport: board.viewport,
                                    live: board.liveGeometry))
                    }
                }
            })
        expect([.boardBar, .links, .terminalCard, .otherCard, .noteCard], "the board")
        let top = try #require(frames[.boardBar]).maxY
        #expect(frames[.terminalCard] == CGRect(x: 16, y: 16 + top, width: 236, height: 120))
        #expect(frames[.otherCard] == CGRect(x: 16, y: 160 + top, width: 236, height: 120))
        #expect(frames[.noteCard] == CGRect(x: 320, y: 16 + top, width: 200, height: 200))
        // The lines, not the layer that fills the board.
        #expect(try #require(frames[.links]).width < 150)
        // The two terminals change their parts with the focus.
        board.focusedCardID = codex.id
        shown.settle()
        #expect(frames[.terminalCard]?.minY == 160 + top)
        #expect(frames[.otherCard]?.minY == 16 + top)
        shown.close()

        let seeds = preview(
            CanvasSeedLayer(board: empty, session: session, interaction: interaction))
        expect([.emptyBoard], "an empty board")
        #expect(try #require(frames[.emptyBoard]).width > 100)
        seeds.close()

        let picker = preview(
            RafuModelPickerPopover(content: Self.picker(), takesFocus: false) { _ in })
        expect([.modelPicker], "the model picker")
        #expect(frames[.modelPicker]?.width == RafuModelPickerPopover.width)
        picker.close()

        let chat = preview(
            EnsembleChatScreen(
                board: board, session: session, panel: ChatPanelSelection(), services: .fixture()))
        expect([.chatRows, .composer], "the chat")
        chat.close()
    }

    // MARK: Helpers

    private static let root = URL(filePath: "/rafu-preview-seams", directoryHint: .isDirectory)

    /// A session that saves nothing. Its folder does not exist, and the file
    /// tree has its rows here.
    private static func session(
        at root: URL = PreviewSeamsTests.root,
        store: WorkspaceCanvasStore = WorkspaceCanvasStore(usesDisk: false)
    ) -> WorkspaceSession {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("preview-seams-session"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(), canvasStore: store)
        session.descriptor = WorkspaceDescriptor(
            displayName: "rafu", location: .local(LocalWorkspaceReference(path: root.path)))
        session.loadedChildren = [
            "": [
                WorkspaceFileNode(
                    url: root.appending(path: "README.md"), relativePath: "README.md",
                    isDirectory: false)
            ]
        ]
        return session
    }

    private static func board(_ cards: [CanvasCard], links: [CanvasConnection] = [])
        -> CanvasBoardState
    {
        var document = CanvasDocument(title: "Orb redesign")
        document.cards = cards
        document.connections = links
        return CanvasBoardState(document: document)
    }

    private static func picker(rows: Int = 3) -> RafuModelPickerPopover.Content {
        .init(
            headline: "Claude changes now", tint: .orange,
            values: ModelPickerValues(
                rows: (0..<rows).map {
                    ModelPickerRow(
                        id: "\($0)", name: "Model \($0)",
                        variants: [.init(id: "\($0)", effort: nil)])
                },
                currentModel: "1", currentEffort: "high", efforts: ["low", "medium", "high"]))
    }
}

/// A view in a window that never shows on the screen. SwiftUI gives the focus
/// only in a key window, so this one says that it is.
@MainActor
private final class Mounted {
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    let window: NSWindow
    private let host: NSHostingView<AnyView>

    init(_ view: some View, size: CGSize) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: AnyView(view))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window = KeyWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        settle()
    }

    /// Runs the work that SwiftUI put on the main run loop. It does not wait.
    func settle() {
        for _ in 0..<8 {
            RunLoop.main.run(until: Date())
            host.layoutSubtreeIfNeeded()
        }
    }

    func picture() throws -> Data {
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return try #require(image.tiffRepresentation)
    }

    func close() {
        host.rootView = AnyView(EmptyView())
        settle()
        window.close()
    }
}
