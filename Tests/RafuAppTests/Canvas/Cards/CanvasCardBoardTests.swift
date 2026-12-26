import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The real board view with real `/bin/sh` terminal cards, in a window of the
/// test process that is never on the screen.
@MainActor
final class MountedCardBoard {
    static let cardSize = CGSize(width: 480, height: 320)

    let folder: URL
    let session: WorkspaceSession
    let board: CanvasBoardState
    let window: NSWindow
    private weak var target: NSView?

    init(
        _ appearance: CanvasCardAppearance, count: Int, theme: String = "indigo",
        size: CGSize = CGSize(width: 1400, height: 900)
    ) async throws {
        folder = FileManager.default.temporaryDirectory.appending(
            path: "card-board-\(UUID().uuidString)")
        let workspace = folder.appending(path: "workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.card-board-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: folder.appending(path: "boards"))))
        session.descriptor = WorkspaceDescriptor(
            displayName: "Cards",
            location: .local(LocalWorkspaceReference(path: workspace.path)))
        _ = await session.canvas.configure(root: workspace)
        board = try #require(await session.canvas.create(title: "Cards"))
        session.presentCanvasBoard(board)
        for index in 0..<count {
            let id = try #require(
                session.addCanvasStoppedTerminal(
                    board.id, shell: TerminalShell(path: "/bin/sh", name: "sh", isDefault: true)))
            board.setRect(
                CanvasRect(
                    x: Double(index) * (Self.cardSize.width + 40), y: 0,
                    width: Self.cardSize.width, height: Self.cardSize.height), for: id)
        }
        board.selection = []
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(
            rootView: WorkspaceCanvasView(board: board, session: session)
                .environment(\.canvasCardAppearance, appearance)
                .rafuTheme(resolved)
                .rafuTypeScope()
                .rafuMotionScope()
                .frame(width: size.width, height: size.height))
    }

    func settle(until condition: () throws -> Bool) async rethrows -> Bool {
        for _ in 0..<600 {
            // A window that is not on the screen pauses the board and its
            // terminal views go away. The test is its own viewer.
            if let resources = session.canvasResources[board.id], !resources.isWindowAvailable {
                resources.windowBecameAvailable()
            }
            window.contentView?.layoutSubtreeIfNeeded()
            if try condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return try condition()
    }

    func start() async throws {
        #expect(await settle { board.visibleSize.width > 0 })
        var viewport = CanvasViewport()
        viewport.scale = 0.8
        viewport.x = 20
        viewport.y = 60
        board.setViewport(viewport)
        for card in board.cards { session.startCanvasTerminalCard(card.id, on: board.id) }
        if let first = board.cards.first { board.focus(first.id) }
        #expect(
            await settle {
                board.cards.allSatisfy { view($0)?.getTerminal().getCursorLocation().x ?? 0 > 0 }
            })
    }

    static func terminalViews(in view: NSView?) -> [RafuTerminalView] {
        guard let view else { return [] }
        if let terminal = view as? RafuTerminalView { return [terminal] }
        return view.subviews.flatMap { terminalViews(in: $0) }
    }

    /// The card's terminal, found by its place on the board.
    func view(_ card: CanvasCard) -> RafuTerminalView? {
        let middle = point(card, x: card.rect.width / 2, y: card.rect.height / 2)
        return Self.terminalViews(in: window.contentView).first {
            $0.convert($0.bounds, to: nil).contains(middle)
        }
    }

    /// Window coordinates of a point in the card (card points, top-left).
    func point(_ card: CanvasCard, x: Double, y: Double) -> CGPoint {
        let height = window.contentView!.bounds.height
        let bar = height - board.visibleSize.height
        let viewport = board.viewport
        return CGPoint(
            x: (card.rect.x + x) * viewport.scale + viewport.x,
            y: height - ((card.rect.y + y) * viewport.scale + viewport.y + bar))
    }

    /// Puts the middle of `card` in the middle of the board, at `scale`.
    func show(_ card: CanvasCard, scale: Double) {
        var next = CanvasViewport()
        next.scale = scale
        next.x = board.visibleSize.width / 2 - (card.rect.x + card.rect.width / 2) * scale
        next.y = board.visibleSize.height / 2 - (card.rect.y + card.rect.height / 2) * scale
        board.setViewport(next)
    }

    func close() {
        session.teardownTerminalGroups()
        window.orderOut(nil)
        window.contentView = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
        // The application runs the event monitors (the board's body click). A
        // window that is not on the screen then delivers nothing, so the view
        // that the hit test gives gets the event, as AppKit does it.
        NSApplication.shared.sendEvent(event)
        switch type {
        case .leftMouseDown:
            target = window.contentView?.hitTest(point)
            target?.mouseDown(with: event)
        case .leftMouseDragged: target?.mouseDragged(with: event)
        default: target?.mouseUp(with: event)
        }
    }
}

@Suite("Clicks and selection through the card layers", .serialized)
@MainActor
struct CanvasCardBoardTests {
    nonisolated static let looks = [
        CanvasCardAppearance(),
        CanvasCardAppearance(cards: .stateEdge, focus: .glow, unfocused: .glassSlab),
        CanvasCardAppearance(cards: .stateEdge, focus: .spotlight, unfocused: .glassSlab),
    ]

    @Test(
        "Hit test, focus by click, drag selection and double click at 50, 100 and 200 %",
        arguments: looks)
    func pointer(_ appearance: CanvasCardAppearance) async throws {
        let mounted = try await MountedCardBoard(appearance, count: 2)
        defer { mounted.close() }
        try await mounted.start()
        let card = mounted.board.cards[1]
        let inset = CanvasCardMetrics.terminalInset
        for scale in [0.5, 1.0, 2.0] {
            mounted.board.backToBoard()
            mounted.board.focus(mounted.board.cards[0].id)
            mounted.show(card, scale: scale)
            #expect(await mounted.settle { mounted.view(card) != nil })
            let terminal = try #require(mounted.view(card))
            terminal.feed(text: "\u{1b}[2J\u{1b}[H" + "alpha bravo charlie delta\r\n")
            #expect(mounted.board.focusedCardID != card.id)

            let cell = terminal.getOptimalFrameSize()
            let size = (terminal.getTerminal().cols, terminal.getTerminal().rows)
            let width = cell.width / Double(size.0)
            let height = cell.height / Double(size.1)
            func at(_ column: Double) -> CGPoint {
                // Measured from the card, not from the view: a moved view fails.
                mounted.point(
                    card, x: inset.leading + column * width,
                    y: CanvasCardMetrics.bodyTop + inset.top + height / 2)
            }
            // Each corner region of the terminal takes the click.
            for (x, y) in [(20.0, 45.0), (468, 45), (20, 306), (468, 306), (240, 160)] {
                let hit = mounted.window.contentView?.hitTest(mounted.point(card, x: x, y: y))
                #expect(
                    hit is RafuTerminalView,
                    "\(appearance) \(scale) \(x),\(y) \(String(describing: hit))")
            }
            // One click in an unfocused card focuses it, and the same drag selects.
            mounted.mouse(.leftMouseDown, at(6.2))
            // SwiftTerm starts a selection at the first drag event.
            mounted.mouse(.leftMouseDragged, at(6.4))
            mounted.mouse(.leftMouseDragged, at(11.2))
            mounted.mouse(.leftMouseUp, at(11.2))
            let selected = terminal.getSelection()?.trimmingCharacters(in: .whitespaces)
            #expect(selected == "bravo", "\(appearance) \(scale): \(selected ?? "none")")
            #expect(mounted.window.firstResponder === terminal)
            #expect(await mounted.settle { mounted.board.focusedCardID == card.id })
            // The look changes now; the selection and the text size survive that.
            mounted.window.contentView?.layoutSubtreeIfNeeded()
            #expect(mounted.view(card) === terminal)
            #expect(terminal.getTerminal().cols == size.0)
            #expect(terminal.getTerminal().rows == size.1)
            #expect(
                terminal.getSelection()?.trimmingCharacters(in: .whitespaces) == "bravo",
                "\(appearance) \(scale) after focus")
            mounted.mouse(.leftMouseDown, at(14), clicks: 2)
            mounted.mouse(.leftMouseUp, at(14), clicks: 2)
            #expect(terminal.getSelection() == "charlie")
        }
    }

    @Test("A shell that exits starts no other shell until Restart")
    func exit() async throws {
        let mounted = try await MountedCardBoard(CanvasCardAppearance(), count: 1)
        defer { mounted.close() }
        try await mounted.start()
        let card = mounted.board.cards[0]
        guard case .terminal(let id) = card.content else { return }
        func pane() -> TerminalPaneSnapshot? {
            mounted.session.terminal.terminalGroup(id)?.panes.first
        }
        let paneID = try #require(pane()?.id)
        let controller = try #require(mounted.session.terminal.terminalController(for: paneID))
        let first = try #require(mounted.view(card))
        first.send(txt: "exit 3\n")
        #expect(await mounted.settle { pane()?.status == .exited })
        // A later draw of the board must not mount a new terminal.
        mounted.board.selection = []
        mounted.board.focusedCardID = nil
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        #expect(controller.shellExitCode == 3)
        #expect(mounted.view(card) === first, "The last text stays")

        mounted.board.terminalStartRequest = card.id
        #expect(
            await mounted.settle {
                pane()?.status != .exited && controller.status == .running
                    && mounted.view(card) != nil && mounted.view(card) !== first
            })
    }

    @Test("The slab adds no mask and no blur of what lies behind")
    func layers() async throws {
        func counts(_ appearance: CanvasCardAppearance) async throws -> (blurs: Int, masks: Int) {
            let mounted = try await MountedCardBoard(appearance, count: 2)
            defer { mounted.close() }
            try await mounted.start()
            mounted.window.displayIfNeeded()
            let layers = Self.all(mounted.window.contentView?.layer)
            return (
                layers.count { String(describing: Swift.type(of: $0)) == "CABackdropLayer" },
                layers.count { $0.mask != nil }
            )
        }
        let flat = try await counts(Self.looks[0])
        let slab = try await counts(Self.looks[1])
        #expect(slab.blurs == flat.blurs)
        #expect(slab.masks == flat.masks)
    }

    /// Layers with a bitmap at 50, 100 and 200 %, and their size in bytes.
    @Test("The slab adds no bitmap", arguments: [0.5, 1, 2])
    func bitmaps(scale: Double) async throws {
        func bitmaps(_ appearance: CanvasCardAppearance) async throws -> [Int] {
            let mounted = try await MountedCardBoard(
                appearance, count: 12, size: CGSize(width: 1600, height: 1000))
            defer { mounted.close() }
            // All 12 cards are in view at each zoom.
            for (index, card) in mounted.board.cards.enumerated() {
                mounted.board.setRect(
                    CanvasRect(
                        x: Double(index % 4) * 190, y: Double(index / 4) * 150, width: 480,
                        height: 320), for: card.id)
            }
            #expect(await mounted.settle { mounted.board.visibleSize.width > 0 })
            var viewport = CanvasViewport()
            viewport.scale = scale
            mounted.board.setViewport(viewport)
            for card in mounted.board.cards {
                mounted.session.startCanvasTerminalCard(card.id, on: mounted.board.id)
            }
            #expect(
                await mounted.settle {
                    MountedCardBoard.terminalViews(in: mounted.window.contentView).count == 12
                })
            mounted.board.backToBoard()
            mounted.board.selection = []
            var draws = 0
            _ = await mounted.settle {
                mounted.window.displayIfNeeded()
                CATransaction.flush()
                draws += 1
                return draws > 30
            }
            #expect(
                MountedCardBoard.terminalViews(in: mounted.window.contentView).count == 12,
                "The terminals are on the cards")
            var sizes: [Int] = []
            for layer in Self.all(mounted.window.contentView?.layer) where layer.contents != nil {
                let side = layer.contentsScale
                let bytes = Int(layer.bounds.width * layer.bounds.height * side * side * 4)
                sizes.append(bytes)
            }
            if ProcessInfo.processInfo.environment["RAFU_CARD_LAYERS"] != nil {
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(
                    MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                _ = withUnsafeMutablePointer(to: &info) { pointer in
                    pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                    }
                }
                var kinds: [String: Int] = [:]
                for layer in Self.all(mounted.window.contentView?.layer) {
                    let bitmap = layer.contents == nil ? "" : " bitmap"
                    kinds["\(Swift.type(of: layer))\(bitmap)", default: 0] += 1
                }
                print(
                    "LAYERS \(scale) \(appearance.unfocused) bitmaps \(sizes.count)",
                    "\(sizes.reduce(0, +) / 1_048_576) MB footprint",
                    "\(info.phys_footprint / 1_048_576) MB", kinds.sorted { $0.key < $1.key })
            }
            return sizes
        }
        let flat = try await bitmaps(CanvasCardAppearance())
        let slab = try await bitmaps(CanvasCardAppearance(unfocused: .glassSlab))
        #expect(flat.count > 12, "The test sees the terminals")
        #expect(slab.count == flat.count)
        #expect(slab.reduce(0, +) - flat.reduce(0, +) < 1_048_576)
    }

    private static func all(_ layer: CALayer?) -> [CALayer] {
        guard let layer else { return [] }
        return [layer] + (layer.sublayers ?? []).flatMap { all($0) }
    }
}
