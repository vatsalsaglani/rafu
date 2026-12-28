import AppKit
import RafuCore
import SwiftUI
import Synchronization
import Testing

@testable import RafuApp

/// What a step of a pan or a zoom may do to the state of a board.
@Suite("Viewport steps: the board state")
@MainActor
struct CanvasViewportStepStateTests {
    private func board() -> CanvasBoardState {
        var document = CanvasDocument(title: "Steps")
        document.cards = [CanvasCard(title: "Note", content: .note(snapshot: "one"))]
        return CanvasBoardState(document: document)
    }

    @Test("A pan moves only the viewport stamp, and a zoom also the scale stamp")
    func stamps() {
        let board = board()
        for step in 1...20 { board.setViewport(.init(scale: 1, x: Double(step), y: 0)) }
        #expect(board.changeStamp == 0)
        #expect(board.viewportStamp == 20)
        #expect(board.scaleStamp == 0)
        #expect(board.isDirty)
        for step in 1...20 { board.setViewport(.init(scale: 1 + Double(step) / 100, x: 0, y: 0)) }
        #expect(board.changeStamp == 0)
        #expect(board.scaleStamp == 20)
        #expect(board.viewportScale == 1.2)
    }

    @Test("A step that changes nothing writes nothing and asks for no save")
    func equalStep() {
        let board = board()
        var saves = 0
        board.requestSave = { saves += 1 }
        board.setViewport(board.viewport)
        #expect(board.stamp == CanvasBoardStamp(content: 0, viewport: 0))
        #expect(!board.isDirty)
        #expect(saves == 0)
    }

    private func changes<Value>(
        _ read: @autoclosure () -> Value, when work: () throws -> Void
    ) rethrows -> Bool {
        let changed = Mutex(false)
        withObservationTracking {
            _ = read()
        } onChange: {
            changed.withLock { $0 = true }
        }
        try work()
        return changed.withLock { $0 }
    }

    @Test("A pan tells the readers of the viewport, and no reader of the scale or the cards")
    func observers() throws {
        let board = board()
        #expect(changes(board.viewport) { board.setViewport(.init(scale: 1, x: 1, y: 0)) })
        #expect(
            !changes((board.viewportScale, board.cards, board.title, board.isDirty)) {
                board.setViewport(.init(scale: 1, x: 2, y: 0))
            })
        #expect(
            changes(board.viewportScale) { board.setViewport(.init(scale: 2, x: 2, y: 0)) })
    }

    @Test("Undo and the first view of a board tell the readers of the viewport and the scale")
    func restoredViewport() throws {
        let board = board()
        try board.edit { $0.title = "Next" }
        board.setViewport(.init(scale: 2, x: 5, y: 5))
        #expect(changes(board.viewportScale) { board.performUndo() })
        #expect(board.viewport == CanvasViewport())
        #expect(changes(board.viewport) { board.performRedo() })

        var far = CanvasDocument(title: "Far")
        far.cards = [
            CanvasCard(
                title: "Far", rect: .init(x: 9_000, y: 9_000, width: 300, height: 200),
                content: .note(snapshot: ""))
        ]
        let opened = CanvasBoardState(document: far)
        opened.visibleSize = CGSize(width: 800, height: 600)
        #expect(changes(opened.viewport) { opened.arriveIfNeeded() })
        #expect(!opened.isDirty)
    }

    @Test("A pan during a save stays, and the board stays dirty until it is saved")
    func panDuringSave() throws {
        let board = board()
        try board.edit { $0.title = "Next" }
        var saved = try board.snapshot()
        saved.revision = 1
        let stamp = board.changeStamp
        let live = CanvasViewport(scale: 1.5, x: 40, y: 50)
        board.setViewport(live)
        board.acceptSaved(saved, stamp: stamp)
        #expect(board.viewport == live)
        #expect(board.revision == 1)
        #expect(board.isDirty)
        board.acceptSaved(try board.snapshot(), stamp: board.changeStamp)
        #expect(board.viewport == live)
        #expect(!board.isDirty)
    }

    @Test("A pan during a marquee reads the links again")
    func marquee() {
        let board = board()
        var drag = CanvasMarqueeDrag(start: .zero)
        var reads = 0
        func move() {
            _ = drag.update(to: CGPoint(x: 10, y: 10), on: board) {
                reads += 1
                return []
            }
        }
        move()
        move()
        #expect(reads == 1)
        board.setViewport(.init(scale: 1, x: 30, y: 0))
        move()
        #expect(reads == 2)
    }

    @Test("A reply that was read tells the view that shows it as unread")
    func readReply() {
        let suite = TestDefaultsSuite.name("dev.rafu.viewport-steps")
        defer { TestDefaultsSuite.remove(suite) }
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(
                root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)),
            defaults: UserDefaults(suiteName: suite) ?? .standard)
        let reply = UUID()
        #expect(
            changes(store.isReplyAcknowledged(replyEventID: reply)) {
                store.markReplyRead(replyEventID: reply)
            })
    }
}

/// Time that moves only when the test moves it.
private final class HandClock: Clock {
    struct Instant: InstantProtocol {
        var offset = Duration.zero
        func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
        func duration(to other: Self) -> Duration { other.offset - offset }
        static func < (left: Self, right: Self) -> Bool { left.offset < right.offset }
    }
    private struct State {
        var now = Instant()
        var sleepers: [UUID: (deadline: Instant, wake: CheckedContinuation<Void, any Error>)] = [:]
        var cancelled: Set<UUID> = []
    }
    private let state = Mutex(State())
    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }
    var isAwaited: Bool { state.withLock { !$0.sleepers.isEmpty } }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                let error: (any Error)?? = state.withLock {
                    if $0.cancelled.remove(id) != nil { return .some(CancellationError()) }
                    if deadline <= $0.now { return .some(nil) }
                    $0.sleepers[id] = (deadline, wake)
                    return nil
                }
                guard let error else { return }
                if let error { wake.resume(throwing: error) } else { wake.resume() }
            }
        } onCancel: {
            let wake = state.withLock {
                let sleeper = $0.sleepers.removeValue(forKey: id)
                if sleeper == nil { $0.cancelled.insert(id) }
                return sleeper?.wake
            }
            wake?.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due = state.withLock { value in
            value.now = value.now.advanced(by: duration)
            let due = value.sleepers.filter { $0.value.deadline <= value.now }
            for id in due.keys { value.sleepers[id] = nil }
            return due.values.map(\.wake)
        }
        for wake in due { wake.resume() }
    }
}

/// How a pan is saved. Real files in a temporary folder, time by hand.
@Suite("Viewport steps: the saves")
@MainActor
struct CanvasViewportStepSaveTests {
    @MainActor private struct Fixture {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let clock = HandClock()
        let disk: CanvasPersistenceStore
        let store: WorkspaceCanvasStore

        init() {
            disk = CanvasPersistenceStore(directory: folder)
            store = WorkspaceCanvasStore(persistence: disk, clock: clock)
        }
        func board() async throws -> CanvasBoardState {
            #expect(await store.configure(root: folder))
            return try #require(await store.create(title: "Pan"))
        }
        func savedViewport(_ board: CanvasBoardState) async throws -> CanvasViewport? {
            try await disk.load(
                board.id, workspace: TerminalGroupWorkspaceKey(standardizedRoot: folder))?.viewport
        }
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    /// The save task waits for the time, or it is done.
    private func idle(_ board: CanvasBoardState, _ clock: HandClock) async {
        while !clock.isAwaited, board.saveTask != nil { await Task.yield() }
    }

    @Test("A pan of one second makes at most four saves", .timeLimit(.minutes(1)))
    func bounded() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let board = try await fixture.board()
        let first = board.revision
        for step in 1...120 {
            board.setViewport(.init(scale: 1, x: Double(step), y: 0))
            await idle(board, fixture.clock)
            fixture.clock.advance(by: .microseconds(8_333))
        }
        await idle(board, fixture.clock)
        let saves = board.revision - first
        #expect((1...4).contains(saves), "\(saves) saves")
        #expect(await fixture.store.save(board.id))
        #expect(!board.isDirty)
        #expect(try await fixture.savedViewport(board)?.x == 120)
    }

    @Test(
        "A flush right after a pan does not wait and saves the last viewport",
        .timeLimit(.minutes(1)))
    func flush() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let board = try await fixture.board()
        // The time stands still: a wait would never end.
        for step in 1...20 { board.setViewport(.init(scale: 1, x: Double(step), y: 0)) }
        await idle(board, fixture.clock)
        #expect(await fixture.store.flushAll())
        #expect(!board.isDirty)
        #expect(board.saveTask == nil)
        #expect(try await fixture.savedViewport(board)?.x == 20)
        // A flush before the save task runs for the first time.
        board.setViewport(.init(scale: 1, x: 21, y: 0))
        #expect(await fixture.store.flushAll())
        #expect(try await fixture.savedViewport(board)?.x == 21)
    }

    @Test("A reload during the wait ends the save task", .timeLimit(.minutes(1)))
    func reload() async throws {
        let fixture = Fixture()
        defer { fixture.remove() }
        let board = try await fixture.board()
        board.setViewport(.init(scale: 1, x: 20, y: 0))
        await idle(board, fixture.clock)
        #expect(await fixture.store.reload(board.id))
        #expect(fixture.store.boards[board.id]?.viewport.x == 0)
    }
}

/// How many bodies a step runs on the real board view, and that a card that a
/// step leaves out still shows each change.
@Suite("Viewport steps: the cards", .serialized)
@MainActor
struct CanvasViewportStepCardTests {
    private static let agents = (0..<6).map { index in
        MountedFieldBoard.Agent(
            name: "Agent \(index)", cli: .claudeCode, status: .working,
            rect: .init(
                x: Double(index % 3) * 380 + 20, y: Double(index / 3) * 240 + 60, width: 340,
                height: 200))
    }
    private static let note = CanvasCard(
        title: "Plan", rect: .init(x: 20, y: 540, width: 340, height: 160),
        content: .note(snapshot: "One line"))

    private static let shape = CanvasCard(
        title: "Box", rect: .init(x: 400, y: 540, width: 200, height: 120),
        content: .shape(CanvasShape(kind: .rectangle, stroke: .info)))

    private struct Runs: Equatable {
        var cards = 0
        var boards = 0
    }

    private func mount(standsIn: Bool = false) async -> MountedFieldBoard {
        let mounted = MountedFieldBoard(
            .init(), Self.agents, extra: [Self.note, Self.shape], standsIn: standsIn)
        await mounted.rest()
        return mounted
    }

    private func runs(_ mounted: MountedFieldBoard, _ work: () async throws -> Void) async rethrows
        -> Runs
    {
        let id = mounted.board.id
        let cards = CanvasCardShell.bodyRuns[id] ?? 0
        let boards = WorkspaceCanvasView.bodyRuns[id] ?? 0
        try await work()
        await mounted.rest()
        return Runs(
            cards: (CanvasCardShell.bodyRuns[id] ?? 0) - cards,
            boards: (WorkspaceCanvasView.bodyRuns[id] ?? 0) - boards)
    }

    /// Twenty steps of a pan that run nothing. A test of another suite can change
    /// a shared store at the same time, which runs each card one time; a pan
    /// that runs a card itself does so in each try.
    private func panRunsNothing(_ mounted: MountedFieldBoard, by distance: Double) async -> Bool {
        for _ in 1...3 where await steps(mounted, { $0.x += distance }) == Runs() { return true }
        return false
    }

    private func steps(
        _ mounted: MountedFieldBoard, _ change: (inout CanvasViewport) -> Void
    ) async -> Runs {
        await runs(mounted) {
            for _ in 1...20 {
                var next = mounted.board.viewport
                change(&next)
                mounted.board.setViewport(next)
                mounted.window.contentView?.layoutSubtreeIfNeeded()
                await Task.yield()
            }
        }
    }

    @Test("Twenty steps of a pan run no card and no board, and the cards move")
    func pan() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        let stamp = mounted.board.changeStamp
        let before = mounted.bitmap(scale: 1).tiffRepresentation
        #expect(await panRunsNothing(mounted, by: 3))
        #expect(mounted.board.changeStamp == stamp)
        #expect(mounted.bitmap(scale: 1).tiffRepresentation != before)
    }

    @Test("Twenty steps of a zoom run each card at most one time for a step, and no board")
    func zoom() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        let limit = 20 * mounted.board.cards.count
        var zoom = await steps(mounted) { $0.scale *= 0.99 }
        // The same as in `panRunsNothing`.
        for _ in 1...2 where zoom.cards > limit || zoom.boards > 0 {
            zoom = await steps(mounted) { $0.scale *= 0.99 }
        }
        #expect(zoom.cards > 0)
        #expect(zoom.cards <= limit, "\(zoom.cards) runs")
        #expect(zoom.boards == 0)
    }

    @Test("A card that a pan brings into view shows, and one that leaves goes")
    func culling() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        mounted.board.setViewport(.init(scale: 1, x: -5_000, y: 0))
        await mounted.rest()
        #expect(await panRunsNothing(mounted, by: 1))
        let back = await runs(mounted) { mounted.board.setViewport(.init()) }
        #expect(back.cards >= mounted.board.cards.count)
    }

    private func edit(
        _ mounted: MountedFieldBoard, _ id: CanvasCardID, _ change: (inout CanvasCard) -> Void
    ) throws {
        try mounted.board.edit { value in
            guard let index = value.cards.firstIndex(where: { $0.id == id }) else { return }
            change(&value.cards[index])
        }
    }

    /// Each change comes right after a pan that ran no card, and the picture of
    /// the board must be another one.
    private func shows(
        _ name: String, in mounted: MountedFieldBoard, _ change: () async throws -> Void
    ) async throws {
        #expect(await panRunsNothing(mounted, by: 1), "\(name): the pan")
        let before = mounted.bitmap(scale: 1).tiffRepresentation
        let after = try await runs(mounted, change)
        #expect(after.cards > 0, "\(name): no card ran")
        #expect(mounted.bitmap(scale: 1).tiffRepresentation != before, "\(name): same picture")
    }

    @Test("After a pan a card shows a new title, colour, content, size, selection and focus")
    func boardInputs() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        let board = mounted.board
        let id = board.cards[0].id
        try await shows("title", in: mounted) { try edit(mounted, id) { $0.title = "Renamed" } }
        try await shows("colour", in: mounted) {
            try edit(mounted, Self.shape.id) {
                $0.content = .shape(CanvasShape(kind: .rectangle, stroke: .danger))
            }
        }
        try await shows("full access", in: mounted) {
            try edit(mounted, id) { $0.fullAccess = true }
        }
        try await shows("size", in: mounted) { try edit(mounted, id) { $0.rect.height = 150 } }
        try await shows("selection", in: mounted) { board.select([id]) }
        try await shows("focus", in: mounted) { board.focus(id) }
        try await shows("rename field", in: mounted) { board.renamingCardID = board.cards[1].id }
        try await shows("undo", in: mounted) { board.performUndo() }
    }

    @Test("After a pan a card shows a new look, a dim and the focus of the message field")
    func environmentInputs() async throws {
        let mounted = await mount(standsIn: true)
        defer { mounted.close() }
        try await shows("look", in: mounted) { mounted.appearance.value.focus = .spotlight }
        try await shows("focus with a dim", in: mounted) {
            mounted.board.focus(mounted.board.cards[0].id)
        }
        try await shows("message field", in: mounted) {
            mounted.board.backToBoard()
            mounted.appearance.value.showsMessageField = true
        }
    }

    @Test("After a pan a card shows a new terminal, its name and an agent mark")
    func terminalInputs() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        let board = mounted.board
        let terminal = mounted.session.terminal
        let paneID = SavedTerminalPaneID()
        let record = try SavedTerminalGroupRecord(
            id: SavedTerminalGroupID(), name: #require(TerminalGroupName("Terminal")),
            root: .pane(paneID), focusedPaneID: paneID,
            panes: [
                SavedTerminalPaneRecord(
                    id: paneID, explicitUserName: nil, themeColor: nil, kind: .ordinaryShell,
                    launchProfile: mounted.session.newOrdinaryShellLaunchProfile(shell: nil))
            ])
        let group = try terminal.insertStoppedSavedGroup(record, ensemble: true)
        await mounted.rest()
        let id = board.cards[0].id
        try await shows("content", in: mounted) {
            try edit(mounted, id) {
                $0.title = "Terminal"
                $0.content = .terminal(groupID: group.id)
            }
        }
        let pane = try #require(group.panes.first)
        try await shows("pane name", in: mounted) {
            _ = try terminal.perform(
                .setPaneName(paneID: pane.id, name: TerminalPaneName("Logs of the server")))
        }
        try await shows("agent", in: mounted) {
            try edit(mounted, id) { $0.startedBy = .user(.codex) }
        }
    }

    @Test("After a pan a card shows that its agent stopped, and the mark of an agent edit")
    func agentState() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        // Below 50 % no card mounts a terminal, so nothing starts a process.
        mounted.board.setViewport(.init(scale: 0.4, x: 0, y: 0))
        let terminal = mounted.session.terminal
        let controller = terminal.newSession(
            spec: TerminalProcessSpec(
                executableURL: URL(filePath: "/usr/bin/true"), arguments: [],
                currentDirectoryPath: "/tmp", environment: [:], roleBadge: "Codex",
                agentProvider: .codex))
        let group = try terminal.adoptUngroupedSession(controller.id)
        let id = mounted.board.cards[0].id
        try edit(mounted, id) { $0.content = .terminal(groupID: group.id) }
        controller.markRunningForTesting()
        await mounted.rest()
        try await shows("agent state", in: mounted) { controller.processDidTerminate(exitCode: 1) }

        mounted.board.setViewport(.init())
        await mounted.rest()
        try await shows("agent edit", in: mounted) {
            CanvasAgentProvenanceStore.shared.record(
                CanvasAgentProvenanceRecord(
                    boardID: mounted.board.id, cardID: mounted.board.cards[1].id,
                    agentName: "Codex", provider: "codex", action: "Update", verb: "changed",
                    date: Date(), changeStamp: mounted.board.changeStamp))
        }
    }

    @Test("After a pan a message link shows, and its two ends stay on their cards")
    func messageLink() async throws {
        let mounted = await mount()
        defer { mounted.close() }
        let board = mounted.board
        try await shows("message link", in: mounted) {
            try board.edit {
                $0.connections.append(
                    CanvasConnection(
                        from: board.cards[0].id, to: board.cards[1].id, label: "Session link",
                        behavior: .session))
            }
        }
        #expect(await panRunsNothing(mounted, by: 2))
    }

    @Test("A card is unequal for each value that its body takes from its parent")
    func equality() {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.viewport-steps"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        var document = CanvasDocument(title: "Equal")
        document.cards = [Self.note]
        let board = CanvasBoardState(document: document)
        func shell(
            _ board: CanvasBoardState, card: CanvasCard = Self.note, target: Bool = false,
            resources: ObjectIdentifier? = nil
        ) -> CanvasCardShell {
            CanvasCardShell(
                card: card, board: board, session: session, isConnectionTarget: target,
                resources: resources)
        }
        #expect(shell(board) == shell(board))
        #expect(shell(board) != shell(board, target: true))
        #expect(shell(board) != shell(board, resources: ObjectIdentifier(session)))
        // A reload gives a new board with the same id.
        #expect(shell(board) != shell(CanvasBoardState(document: document)))
        var other = Self.note
        other.title = "Other"
        #expect(shell(board) != shell(board, card: other))
    }
}

/// One stroke for all the dots gives the picture of one fill for each dot.
@Suite("Dot grid")
@MainActor
struct CanvasDotGridPictureTests {
    private static let size = CGSize(width: 400, height: 260)

    private static func pixels(_ draw: @escaping (GraphicsContext, CGSize) -> Void) throws
        -> [UInt8]
    {
        let renderer = ImageRenderer(
            content: Canvas { context, size in draw(context, size) }
                .frame(width: size.width, height: size.height).background(Color.black))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let data = try #require(image.dataProvider?.data)
        return [UInt8](data as Data)
    }

    private static func light(_ bytes: [UInt8]) -> Double {
        stride(from: 0, to: bytes.count, by: 4).reduce(0) { $0 + Double(bytes[$1]) }
    }

    @Test(
        "The picture is the same as before",
        arguments: [
            CanvasViewport(), CanvasViewport(scale: 1, x: 7.3, y: -11.6),
            CanvasViewport(scale: 0.25, x: 130.4, y: 80.9),
            CanvasViewport(scale: 0.73, x: -300.2, y: 41.5), CanvasViewport(scale: 2, x: 5, y: 5),
        ])
    func same(viewport: CanvasViewport) throws {
        let dot = GraphicsContext.Shading.color(Color.white.opacity(0.25))
        let old = try Self.pixels { context, size in
            let spacing = max(12, 24 * viewport.scale)
            let ox = viewport.x.truncatingRemainder(dividingBy: spacing)
            let oy = viewport.y.truncatingRemainder(dividingBy: spacing)
            for x in stride(from: ox - spacing, through: size.width, by: spacing) {
                for y in stride(from: oy - spacing, through: size.height, by: spacing) {
                    context.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: dot)
                }
            }
        }
        let new = try Self.pixels { context, size in
            CanvasDotGrid.draw(in: context, size: size, viewport: viewport, dot: dot)
        }
        #expect(old.count == new.count)
        #expect(Set(old).count > 1, "The picture has dots")
        let largest = zip(old, new).map { abs(Int($0) - Int($1)) }.max() ?? 0
        // The edge pixels of a dot differ by a little, because one stroke and
        // many fills smooth an edge in two ways. No eye sees it: a dot has 64
        // here, and the light of all the dots is the same within 4 %.
        #expect(largest <= 12, "A pixel differs by \(largest)")
        let light = (Self.light(old), Self.light(new))
        #expect(abs(light.0 - light.1) <= light.0 * 0.04, "Light \(light)")
    }
}
