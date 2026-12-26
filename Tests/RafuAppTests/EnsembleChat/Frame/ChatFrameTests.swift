import AppKit
import RafuCore
import Testing

@testable import RafuApp

@Suite("A frame in the side panel: scene, keys and viewport")
@MainActor
struct ChatFrameTests {
    private func shape(_ x: Double, _ y: Double, _ w: Double = 120, _ h: Double = 80) -> CanvasCard
    {
        CanvasCard(
            title: "Rectangle", rect: CanvasRect(x: x, y: y, width: w, height: h),
            content: .shape(CanvasShape(kind: .rectangle)))
    }

    private func stroke(_ rect: CanvasRect) -> CanvasCard {
        CanvasCard(
            title: "Line", rect: rect,
            content: .stroke(
                CanvasStroke(
                    kind: .line, points: [CanvasUnitPoint(x: 0, y: 0), CanvasUnitPoint(x: 1, y: 1)])
            ))
    }

    private func frame(_ members: [CanvasCard]) -> CanvasCard {
        CanvasCard(
            title: "F", rect: CanvasRect(x: -100, y: -100, width: 900, height: 700),
            content: .frame(CanvasFrame(title: "F", memberIDs: members.map(\.id))))
    }

    // MARK: Scene

    @Test("The scene has the members, also of an inner frame, and only the links between them")
    func members() throws {
        let a = shape(0, 0)
        let b = shape(400, 0)
        let inner = frame([b])
        let outer = frame([a, inner])
        let other = shape(2_000, 0)
        let inside = CanvasConnection(from: a.id, to: b.id)
        let outside = CanvasConnection(from: a.id, to: other.id)
        let scene = try #require(
            ChatFrameScene(
                frame: outer.id, cards: [outer, a, inner, b, other], connections: [inside, outside])
        )
        #expect(scene.items.map(\.id) == [a.id, inner.id, b.id])
        #expect(scene.links.map(\.id) == [inside.id])
        #expect(ChatFrameScene(frame: a.id, cards: [a], connections: []) == nil)
        // A live rect moves the item and its link, not the bounds.
        let moved = try #require(
            ChatFrameScene(
                frame: outer.id, cards: [outer, a, inner, b], connections: [inside],
                live: [b.id: CanvasRect(x: 400, y: 900, width: 120, height: 80)]))
        #expect(moved.links[0].curve.end != scene.links[0].curve.end)
        #expect(moved.bounds == scene.bounds)
    }

    @Test("A link does not bend around a stroke, but it does around a shape")
    func strokeIsNoObstacle() throws {
        let a = shape(0, 200)
        let b = shape(600, 200)
        let link = CanvasConnection(from: a.id, to: b.id)
        let place = CanvasRect(x: 200, y: 100, width: 300, height: 300)
        func routed(_ extra: [CanvasCard]) throws -> CanvasEdgeCurve {
            let cards = [a, b] + extra
            let outer = frame(cards)
            return try #require(
                ChatFrameScene(frame: outer.id, cards: [outer] + cards, connections: [link])?
                    .links.first?.curve)
        }
        let free = try routed([])
        #expect(try routed([stroke(place)]) == free)
        #expect(try routed([shape(200, 100, 300, 300)]) != free)
    }

    @Test("A click takes the front item; a stroke only near its line, a frame only at its edge")
    func hitTest() {
        let below = shape(0, 0, 400, 300)
        let line = stroke(CanvasRect(x: 0, y: 0, width: 400, height: 300))
        let inner = frame([below])
        let items = [inner, below, line].map { ChatFrameScene.Item(card: $0, rect: $0.rect) }
        func hit(_ x: Double, _ y: Double) -> CanvasCardID? {
            ChatFrameScene.hit(CGPoint(x: x, y: y), items: items, tolerance: 6)
        }
        #expect(hit(200, 150) == line.id)
        #expect(hit(300, 40) == below.id)
        #expect(hit(600, 500) == nil)
        #expect(hit(-98, 500) == inner.id)
        #expect(hit(600, -90) == inner.id)
    }

    @Test("A new frame goes to a free place near the middle, or to the right of a full board")
    func freePlace() {
        let size = CanvasBoardState.emptyFrameSize
        #expect(ChatFramePlacement.center(for: size, near: .zero, cards: []) == .zero)
        let cards = [shape(-60, -40), shape(500, 0)]
        let center = ChatFramePlacement.center(for: size, near: .zero, cards: cards)
        let rect = CGRect(x: center.x - 320, y: center.y - 200, width: 640, height: 400)
        #expect(!cards.contains { $0.rect.cgRect.intersects(rect) })
        #expect(hypot(center.x, center.y) < 600)
        let wall = (0..<9).map { index in
            shape(
                Double(index % 3) * 2_000 - 3_000, Double(index / 3) * 2_000 - 3_000, 2_000, 2_000)
        }
        #expect(ChatFramePlacement.center(for: size, near: .zero, cards: wall).x > 3_000 + 320)
    }

    // MARK: Keys

    private func key(
        _ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []
    ) -> ChatFrameKey? {
        ChatFrameKey.match(keyCode: code, characters: characters, flags: flags)
    }

    @Test("Undo, Redo and the other command keys, also with Caps Lock and other layouts")
    func commandKeys() {
        #expect(key("z", 6, .command) == .undo)
        #expect(key("Z", 6, [.command, .shift]) == .redo)
        #expect(key("Z", 6, [.command, .capsLock]) == .undo)
        // The Z of an AZERTY keyboard has the key code of W.
        #expect(key("Z", 13, [.command, .shift]) == .redo)
        // A layout with no Latin letters goes by the key code.
        #expect(key("я", 6, .command) == .undo)
        #expect(key("a", 0, .command) == .selectAll)
        #expect(key("0", 29, .command) == .fit)
        #expect(key("s", 1, .command) == nil)
        #expect(key("z", 6, [.command, .option]) == nil)
    }

    @Test("Tool letters choose tools; the add letters of the board do nothing here")
    func letters() {
        #expect(key("r", 15) == .tool(.rectangle))
        #expect(key("P", 35, .capsLock) == .tool(.pen))
        #expect(key("s", 1) == .icons)
        for (letter, code) in [("n", 45), ("t", 17), ("f", 3), ("w", 13), ("g", 5)] {
            #expect(key(letter, UInt16(code)) == .boardOnly)
        }
        #expect(key("r", 15, .shift) == nil)
        #expect(key("\u{7F}", 51) == .delete)
        #expect(key("\u{1B}", 53) == .escape)
        #expect(key("\u{F703}", 124, [.function, .numericPad]) == .move(dx: 8, dy: 0))
        #expect(key("\u{F700}", 126, [.shift, .function]) == .move(dx: 0, dy: -40))
        #expect(key("\t", 48) == nil)
    }

    // MARK: Viewport

    @Test("Fit shows the full drawing area, and the user's own edits do not move the view")
    func areaKeepsItsPlace() throws {
        let state = ChatFrameSurfaceState()
        state.resized(to: CGSize(width: 390, height: 500))
        let empty = CanvasRect(x: 100, y: 100, width: 640, height: 400)
        state.open(frame: empty, content: empty)
        #expect(state.extent == empty)
        let start = state.viewport
        #expect(state.project(CGPoint(x: 100, y: 100)).x >= 0)
        #expect(state.project(CGPoint(x: 740, y: 500)).x <= 390)
        // The first item makes the board's frame small.
        state.follow(
            frame: CanvasRect(x: 300, y: 200, width: 184, height: 180),
            content: CanvasRect(x: 300, y: 200, width: 184, height: 180), byUser: true)
        #expect(state.extent == empty)
        #expect(state.viewport == start)
        // An item over the edge makes the area larger, not the view.
        state.follow(
            frame: CanvasRect(x: 300, y: 200, width: 700, height: 180),
            content: CanvasRect(x: 300, y: 200, width: 700, height: 180), byUser: true)
        #expect(state.extent == CanvasRect(x: 100, y: 100, width: 916, height: 400))
        #expect(state.viewport == start)
        // A new pane size shows all of it, until the user scrolls.
        state.resized(to: CGSize(width: 900, height: 700))
        #expect(state.viewport.scale > start.scale)
        state.pan(dx: 30, dy: 0)
        let own = state.viewport
        state.follow(
            frame: CanvasRect(x: 0, y: 0, width: 1_200, height: 900),
            content: CanvasRect(x: 0, y: 0, width: 1_200, height: 900))
        #expect(state.viewport == own)
        state.fit()
        #expect(state.viewport != own)
    }

    @Test("A small frame opens with the space of an empty one; an edit by others fits again")
    func openAndFollow() throws {
        let state = ChatFrameSurfaceState()
        state.resized(to: CGSize(width: 390, height: 500))
        state.open(
            frame: CanvasRect(x: 0, y: 0, width: 160, height: 160),
            content: CanvasRect(x: 0, y: 0, width: 160, height: 160))
        #expect(state.extent == CanvasRect(x: -240, y: -120, width: 640, height: 400))
        let start = state.viewport
        state.follow(
            frame: CanvasRect(x: 0, y: 0, width: 1_500, height: 160),
            content: CanvasRect(x: 0, y: 0, width: 1_500, height: 160))
        #expect(state.viewport.scale < start.scale)
        // Moved on the board while the panel did not show it: the view goes along.
        let before = state.project(CGPoint(x: 10, y: 10))
        state.open(
            frame: CanvasRect(x: 5_000, y: 0, width: 1_500, height: 160),
            content: CanvasRect(x: 5_000, y: 0, width: 1_500, height: 160))
        let after = state.project(CGPoint(x: 5_010, y: 10))
        #expect(abs(before.x - after.x) < 0.01 && abs(before.y - after.y) < 0.01)
    }

    @Test("Scroll keeps a part of the drawing in view, and zoom keeps the point below the pointer")
    func limits() {
        let state = ChatFrameSurfaceState()
        state.resized(to: CGSize(width: 390, height: 500))
        state.open(
            frame: CanvasRect(x: 0, y: 0, width: 640, height: 400),
            content: CanvasRect(x: 0, y: 0, width: 640, height: 400))
        let anchor = CGPoint(x: 120, y: 200)
        let below = state.unproject(anchor)
        state.zoom(toScale: 1.5, from: state.viewport, anchor: anchor)
        #expect(state.viewport.scale == 1.5)
        #expect(abs(state.unproject(anchor).x - below.x) < 0.01)
        state.pan(dx: 100_000, dy: -100_000)
        #expect(abs(state.project(.zero).x - 390 + ChatFrameGeometry.panMargin) < 0.01)
        #expect(
            abs(state.project(CGPoint(x: 640, y: 400)).y - ChatFrameGeometry.panMargin) < 0.01)
    }

    @Test("The grid moves with the view and always covers the pane")
    func grid() {
        for value in [-500.0, -22, -3, 0, 5, 21.9, 1_000] {
            let shift = ChatFrameGrid.shift(value)
            #expect(shift >= -ChatFrameGrid.spacing && shift < 0)
            let rest = (value - shift) / ChatFrameGrid.spacing
            #expect(abs(rest - rest.rounded()) < 0.001)
        }
    }
}

/// The edits of the surface, on a real session and board.
@Suite("A frame in the side panel: edits")
@MainActor
struct ChatFrameEditTests {
    @MainActor struct Setup {
        let fixture: CanvasTerminalStartFixture
        let note: CanvasCard
        let link: CanvasConnection
        let actions: ChatFrameActions
        var board: CanvasBoardState { fixture.board }
        var state: ChatFrameSurfaceState { actions.state }

        func select(_ ids: Set<CanvasCardID>) { state.select(ids) }
        var members: [CanvasCard] { actions.scene?.items.map(\.card) ?? [] }
    }

    /// A board with a selected note, a link to another card, and a frame.
    private func setup() async throws -> Setup {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let board = fixture.board
        let note = CanvasCard(
            title: "Note", rect: CanvasRect(x: -900, y: 0, width: 200, height: 120),
            content: .note(snapshot: "Text"))
        let other = CanvasCard(
            title: "Other", rect: CanvasRect(x: -900, y: 400, width: 200, height: 120),
            content: .note(snapshot: ""))
        let link = CanvasConnection(from: note.id, to: other.id)
        try board.edit {
            $0.cards += [note, other]
            $0.connections.append(link)
        }
        let frame = try board.addFrameForPanel()
        board.select([note.id])
        let state = ChatFrameSurfaceState()
        state.resized(to: CGSize(width: 390, height: 500))
        let actions = ChatFrameActions(
            board: board, session: fixture.session, state: state, frame: frame)
        let scene = try #require(actions.scene)
        state.open(frame: scene.bounds, content: scene.content)
        return Setup(fixture: fixture, note: note, link: link, actions: actions)
    }

    private func stroke(_ x: Double, _ y: Double) -> CanvasCard {
        CanvasCard(
            title: "Pen", rect: CanvasRect(x: x, y: y, width: 120, height: 80),
            content: .stroke(
                CanvasStroke(
                    kind: .freehand,
                    points: [CanvasUnitPoint(x: 0, y: 0), CanvasUnitPoint(x: 1, y: 1)])))
    }

    @Test("Each stroke is one step, Redo brings it back, and the board keeps its selection")
    func strokes() async throws {
        let setup = try await setup()
        let (board, state) = (setup.board, setup.state)
        let (extent, viewport, boardViewport) = (state.extent, state.viewport, board.viewport)
        let start = try #require(state.extent)
        for index in 0..<3 {
            setup.actions.place(stroke(start.x + 40 + Double(index) * 60, start.y + 60))
        }
        #expect(setup.members.count == 3)
        #expect(state.selection == [setup.members[2].id])
        #expect(board.selection == [setup.note.id])
        #expect(board.connections == [setup.link])
        #expect(board.viewport == boardViewport)
        // The board made its frame small; the drawing area is as before.
        #expect(state.extent == extent)
        #expect(state.viewport == viewport)
        let cards = board.cards
        for count in [2, 1, 0] {
            setup.actions.perform(.undo)
            #expect(setup.members.count == count)
        }
        #expect(state.selection.isEmpty)
        for _ in 0..<3 { setup.actions.perform(.redo) }
        #expect(board.cards == cards)
        #expect(state.viewport == viewport)
        #expect(board.selection == [setup.note.id])
    }

    @Test("Delete and the arrows act on the selection of the panel only")
    func deleteAndMove() async throws {
        let setup = try await setup()
        let board = setup.board
        let origin = try #require(setup.state.extent)
        for index in 0..<2 {
            setup.actions.place(stroke(origin.x + 40 + Double(index) * 200, origin.y + 60))
        }
        let before = try #require(setup.members.last?.rect)
        setup.actions.perform(.move(dx: 40, dy: 0))
        #expect(setup.members.last?.rect.x == before.x + 40)
        #expect(setup.members.first?.rect.x == origin.x + 40)
        setup.actions.perform(.delete)
        #expect(setup.members.count == 1)
        #expect(board.cards.contains { $0.id == setup.note.id })
        #expect(board.connections == [setup.link])
        #expect(board.selection == [setup.note.id])
        setup.actions.perform(.selectAll)
        #expect(setup.state.selection == Set(setup.members.map(\.id)))
        // Nothing selected: Delete does nothing on the board either.
        setup.select([])
        setup.actions.perform(.delete)
        #expect(setup.members.count == 1)
    }

    @Test("Delete of a note with text asks, and the board has its selection again after it")
    func deleteAsks() async throws {
        let setup = try await setup()
        let (board, session) = (setup.board, setup.fixture.session)
        let note = CanvasCard(
            title: "Plan", rect: CanvasRect(x: 0, y: 0, width: 200, height: 120),
            content: .note(snapshot: "Text"))
        try board.appendToFrame(setup.actions.frame, cards: [note])
        setup.actions.delete([note.id])
        #expect(session.pendingCanvasRemoval == board.id)
        #expect(board.cards.contains { $0.id == note.id })
        #expect(board.removalCards == [note.id])
        #expect(board.selection == [setup.note.id])
        // "Remove from Ensemble", as the popup does it.
        session.pendingCanvasRemoval = nil
        board.restoreSelectionForRemoval()
        session.removeCanvasCards(board.id)
        #expect(!board.cards.contains { $0.id == note.id })
        #expect(board.cards.contains { $0.id == setup.note.id })
        #expect(board.selection == [setup.note.id])
        // The next removal on the board itself leaves no old selection.
        board.select([setup.note.id])
        board.holdSelectionForRemoval()
        board.restoreSelectionForRemoval()
        session.removeCanvasCards(board.id)
        #expect(board.selection.isEmpty)
    }

    @Test("A terminal in the frame gets the question of the board, not a silent removal")
    func deleteTerminalAsks() async throws {
        let setup = try await setup()
        let (board, session) = (setup.board, setup.fixture.session)
        let terminal = CanvasCard(
            title: "Shell", rect: CanvasRect(x: 0, y: 0, width: 400, height: 240),
            content: .terminal(groupID: TerminalGroupID()))
        try board.appendToFrame(setup.actions.frame, cards: [terminal])
        setup.actions.delete([terminal.id])
        #expect(session.pendingCanvasRemoval == board.id)
        #expect(board.cards.contains { $0.id == terminal.id })
    }

    @Test("A full board says so and keeps the drawing")
    func fullBoard() async throws {
        let setup = try await setup()
        let board = setup.board
        try board.edit { value in
            while value.cards.count < CanvasLimits.cards { value.cards.append(stroke(-3_000, 0)) }
        }
        setup.actions.place(stroke(0, 0))
        #expect(board.cards.count == CanvasLimits.cards)
        #expect(board.notice?.message == "This Ensemble is full (100 items).")
        #expect(throws: CanvasFrameEditError.boardFull) { try board.addDiagramForPanel() }
    }

    @Test("Two chats, and two frames in one chat, have their own selection, tool and view")
    func independentStates() async throws {
        let setup = try await setup()
        let states = ChatFrameSurfaceStates()
        let other = try setup.board.addFrameForPanel()
        let first = states.state(for: setup.actions.frame)
        let second = states.state(for: other)
        let otherChat = ChatFrameSurfaceStates().state(for: setup.actions.frame)
        first.tool.kind = .pen
        first.select([setup.note.id])
        first.resized(to: CGSize(width: 300, height: 300))
        for state in [second, otherChat] {
            #expect(state.tool.kind == .select)
            #expect(state.selection.isEmpty)
            #expect(state.visibleSize == .zero)
        }
        #expect(states.state(for: setup.actions.frame) === first)
        states.prune(keeping: [other])
        #expect(states.state(for: setup.actions.frame) !== first)
        #expect(states.state(for: other) === second)
    }

    @Test("Text, name, icon and diagram")
    func content() async throws {
        let setup = try await setup()
        let board = setup.board
        let shape = CanvasCard(
            title: "Rectangle", rect: CanvasRect(x: 0, y: 0, width: 200, height: 100),
            content: .shape(CanvasShape(kind: .rectangle)))
        setup.actions.place(shape)
        setup.actions.setText("  API ", of: shape.id)
        #expect(setup.actions.scene?.items.first?.label == "Rectangle, API")
        setup.actions.rename("Sign-in flow")
        setup.actions.rename("   ")
        #expect(board.cards.first { $0.id == setup.actions.frame }?.title == "Sign-in flow")
        let icon = CanvasServiceIcon(packID: "generic", iconID: "database", label: "Data")
        setup.actions.place(icon)
        setup.actions.place(icon)
        let icons = setup.members.filter { $0.content.diagramServiceIcon != nil }
        #expect(icons.count == 2)
        #expect(icons.first?.rect.x != icons.last?.rect.x)
        let diagram = try board.addDiagramForPanel()
        #expect(
            board.cards.first { $0.id == diagram }?.content
                == .mermaid(source: "flowchart LR\n  A[Start] --> B[End]"))
        #expect(board.selection == [setup.note.id])
    }
}
