import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Two notes on a board that saves to a temporary folder, in the real board
/// view or in the real side panel of the chat. The window is never shown.
@MainActor
final class MountedNotes {
    enum Place: CaseIterable { case board, chatPanel }

    let session: WorkspaceSession
    let board: CanvasBoardState
    let notes: [CanvasNoteBuffer]
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let window: NSWindow
    private var savedRevision: UInt64

    init(_ place: Place, text: String = "") async throws {
        let store = WorkspaceCanvasStore(persistence: CanvasPersistenceStore(directory: folder))
        session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.note-menu-stays"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(), canvasStore: store)
        #expect(await store.configure(root: folder))
        var document = CanvasDocument(title: "Notes")
        document.cards = (0..<2).map {
            CanvasCard(
                title: "Note \($0)",
                rect: .init(x: 40 + Double($0) * 440, y: 80, width: 400, height: 300),
                content: .note(snapshot: text))
        }
        board = try #require(await store.create(title: "Notes", copying: document))
        savedRevision = board.revision
        session.installCanvasResources(for: board)
        let resources = try #require(session.canvasResources[board.id])
        notes = try board.cards.map { try #require(resources.note(for: $0)) }

        let theme = RafuThemeCatalog.indigo
        let size = CGSize(width: 960, height: 640)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root: AnyView =
            switch place {
            case .board:
                AnyView(
                    WorkspaceCanvasView(
                        board: board, session: session,
                        services: .fixture(
                            directory: ChatFixtureDirectory([]),
                            conversations: ChatFixtureConversations([:]),
                            sender: ChatFixtureSender())))
            case .chatPanel:
                AnyView(
                    EnsembleChatPanel(
                        board: board, session: session,
                        selection: ChatPanelSelection(
                            item: .card(board.cards[0].id), isFullSize: true)))
            }
        window.contentView = NSHostingView(
            rootView: root.frame(width: size.width, height: size.height)
                .rafuTheme(theme).rafuTypeScope())
        await rest()
    }

    /// The updates, the tasks and the observation that are on their way.
    func rest() async {
        for _ in 0..<12 {
            window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Edit mode, with the caret at the end.
    func edit(_ index: Int = 0) async throws -> CanvasNoteBuffer {
        let note = notes[index]
        #expect(note.model.beginEditing())
        for _ in 0..<100
        where note.textView.window !== window || window.firstResponder !== note.textView {
            await rest()
        }
        try #require(window.firstResponder === note.textView)
        note.textView.setSelectedRange(
            NSRange(location: (note.markdown as NSString).length, length: 0))
        return note
    }

    func type(_ text: String, in note: CanvasNoteBuffer) {
        for character in text {
            note.textView.insertText(
                String(character), replacementRange: note.textView.selectedRange())
        }
    }

    /// Waits until each edit is saved. A save starts by itself, and can end
    /// before this call.
    func saved() async throws {
        while board.revision == savedRevision || board.isDirty || board.saveTask != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        savedRevision = board.revision
        await rest()
    }

    func close() {
        window.contentView = nil
        session.teardownTerminalGroups()
        try? FileManager.default.removeItem(at: folder)
    }
}

@Suite("The menus of a note stay open", .serialized)
@MainActor
struct CanvasNoteMenuStaysTests {
    @Test(
        "A menu stays over its own edit and the save of it", .timeLimit(.minutes(5)),
        arguments: MountedNotes.Place.allCases, ["/", "@"])
    fileprivate func editAndSave(place: MountedNotes.Place, sign: String) async throws {
        let mounted = try await MountedNotes(place)
        defer { mounted.close() }
        let note = try await mounted.edit()
        mounted.type(sign, in: note)
        #expect(note.tools.menu != nil)
        await mounted.rest()
        #expect(note.tools.menu != nil, "after the edit")
        try await mounted.saved()
        #expect(note.tools.menu != nil, "after the save")
    }

    @Test(
        "The menu, the bar and the icon list stay over a change of another card",
        .timeLimit(.minutes(5)), arguments: MountedNotes.Place.allCases)
    fileprivate func otherCard(place: MountedNotes.Place) async throws {
        let mounted = try await MountedNotes(place, text: "one\n\ntwo ")
        defer { mounted.close() }
        let note = try await mounted.edit()
        let tools = note.tools
        tools.pressedMouseButtons = { 0 }
        let board = mounted.board
        func change() async throws {
            // An agent writes the other note, moves it, and adds a card.
            mounted.notes[1].replace(NSRange(location: 0, length: 0), with: "agent ")
            try board.edit { $0.cards[1].rect.x += 10 }
            try board.add(title: "New", content: .note(snapshot: "new"), animated: false)
            board.focus(board.cards[0].id)
            await mounted.rest()
        }

        mounted.type("/", in: note)
        try await change()
        #expect(tools.menu?.kind == .slash)
        tools.closeAll()

        tools.showBlockMenu(0, anchor: .zero)
        try await change()
        #expect(tools.menu?.kind == .block)
        tools.closeAll()

        note.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(
            tools.bar != nil,
            "keys \(mounted.window.firstResponder === note.textView), edits \(note.model.isEditing)"
        )
        try await change()
        #expect(tools.bar != nil)
        note.perform(.bold)
        try await mounted.saved()
        #expect(tools.bar != nil)
        tools.closeAll()

        for picker in [CanvasNoteTools.Picker.icons, .covers] {
            tools.openPicker(picker, nil)
            #expect(tools.picker == picker)
            try await change()
            #expect(tools.picker == picker)
            tools.closePicker()
        }
    }

    @Test(
        "The filter works over a save, and Return writes the block", .timeLimit(.minutes(5)),
        arguments: MountedNotes.Place.allCases)
    fileprivate func filterAndPick(place: MountedNotes.Place) async throws {
        let mounted = try await MountedNotes(place)
        defer { mounted.close() }
        let note = try await mounted.edit()
        mounted.type("/", in: note)
        try await mounted.saved()
        mounted.type("h", in: note)
        await mounted.rest()
        mounted.type("e", in: note)
        try await mounted.saved()
        #expect(note.tools.menu?.items.map(\.title) == ["Heading 1", "Heading 2", "Heading 3"])
        #expect(note.tools.handleKey(125, hasModifiers: false))
        #expect(note.tools.handleKey(36, hasModifiers: false))
        #expect(note.markdown == "## ")
        #expect(note.tools.menu == nil)
    }

    fileprivate enum Move: CaseIterable { case pan, zoom, card, drag }

    private func move(_ move: Move, _ board: CanvasBoardState) throws {
        var viewport = board.viewport
        switch move {
        case .pan:
            viewport.x += 5
            board.setViewport(viewport)
        case .zoom:
            viewport.scale *= 1.1
            board.setViewport(viewport)
        case .card: try board.edit { $0.cards[0].rect.y += 10 }
        case .drag:
            var rect = board.cards[0].rect
            rect.x += 10
            board.showLiveRects([board.cards[0].id: rect])
        }
    }

    @Test(
        "Each of them closes when the board or its own card moves", .timeLimit(.minutes(5)),
        arguments: Move.allCases)
    fileprivate func boardMoves(_ step: Move) async throws {
        let mounted = try await MountedNotes(.board, text: "one ")
        defer { mounted.close() }
        let note = try await mounted.edit()
        let tools = note.tools
        for sign in ["/", "@"] {
            mounted.type(sign, in: note)
            await mounted.rest()
            #expect(tools.menu != nil)
            try move(step, mounted.board)
            await mounted.rest()
            #expect(tools.menu == nil, "\(sign)")
            mounted.board.endGesture()
            mounted.type(" ", in: note)
        }
        tools.showBlockMenu(0, anchor: .zero)
        try move(step, mounted.board)
        await mounted.rest()
        #expect(tools.menu == nil)
        mounted.board.endGesture()

        note.textView.setSelectedRange(NSRange(location: 0, length: 3))
        #expect(tools.bar != nil)
        try move(step, mounted.board)
        await mounted.rest()
        #expect(tools.bar == nil)
        mounted.board.endGesture()

        for picker in [CanvasNoteTools.Picker.icons, .covers] {
            tools.openPicker(picker, nil)
            #expect(tools.picker == picker)
            try move(step, mounted.board)
            await mounted.rest()
            #expect(tools.picker == nil)
            mounted.board.endGesture()
        }
    }

    @Test("A move of the board leaves a menu in the side panel", .timeLimit(.minutes(5)))
    func panelStays() async throws {
        let mounted = try await MountedNotes(.chatPanel)
        defer { mounted.close() }
        let note = try await mounted.edit()
        mounted.type("/", in: note)
        for step in Move.allCases {
            try move(step, mounted.board)
            await mounted.rest()
            #expect(note.tools.menu != nil, "\(step)")
        }
    }

    @Test("The watch of a closed menu does not close the next one", .timeLimit(.minutes(5)))
    func oldWatch() async throws {
        let mounted = try await MountedNotes(.board)
        defer { mounted.close() }
        let note = try await mounted.edit()
        mounted.type("/", in: note)
        #expect(note.tools.handleKey(53, hasModifiers: false))
        // The board moves with no menu. The next one opens in the same turn.
        try move(.pan, mounted.board)
        mounted.type(" /", in: note)
        await mounted.rest()
        #expect(note.tools.menu != nil)
        // Also when the first menu was open during the move.
        try move(.pan, mounted.board)
        note.tools.closeMenu()
        mounted.type(" /", in: note)
        await mounted.rest()
        #expect(note.tools.menu != nil)
        // The new one has its own watch.
        try move(.pan, mounted.board)
        await mounted.rest()
        #expect(note.tools.menu == nil)
    }

    @Test("Two notes: each has its own menu", .timeLimit(.minutes(5)))
    func twoNotes() async throws {
        let mounted = try await MountedNotes(.board)
        defer { mounted.close() }
        let first = try await mounted.edit(0)
        mounted.type("/", in: first)
        await mounted.rest()
        let second = try await mounted.edit(1)
        #expect(first.tools.menu == nil)
        mounted.type("/", in: second)
        try move(.card, mounted.board)
        first.replace(NSRange(location: 0, length: 0), with: "agent ")
        try await mounted.saved()
        #expect(second.tools.menu != nil)
        #expect(first.tools.menu == nil)
    }
}
