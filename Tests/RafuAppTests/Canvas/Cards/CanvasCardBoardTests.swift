import AppKit
import Foundation
import RafuCore
import SwiftTerm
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
        size: CGSize = CGSize(width: 1400, height: 900), yarn: RafuMascotYarnLook? = nil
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
        HostedMac.simulateIfAsked()
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(
            rootView: WorkspaceCanvasView(board: board, session: session)
                .environment(\.canvasCardAppearance, appearance)
                .environment(\.rafuMascotYarnLook, yarn)
                .allowsGlassInTests()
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

    /// Nothing on the board moves, thus Real frost blurs.
    func rest() async throws {
        try await Task.sleep(for: CanvasBoardMotion.restDelay + .milliseconds(60))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func mouse(
        _ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1,
        flags: NSEvent.ModifierFlags = []
    ) {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags,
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
        CanvasCardAppearance(cards: .stateEdge, focus: .glow, unfocused: .bentScreen),
        CanvasCardAppearance(cards: .stateEdge, focus: .glow, unfocused: .realFrost),
    ]

    /// Gets the link that a click opens. No browser starts.
    private final class LinkSpy: TerminalViewDelegate {
        var links: [String] = []
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
            links.append(link)
        }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) {}
        func scrolled(source: TerminalView, position: Double) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    @Test(
        "Hit test, focus by click, selection, links and scroll at 50, 100 and 200 %",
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
            try await mounted.rest()
            let terminal = try #require(mounted.view(card))
            let isFrost = appearance.unfocused == .realFrost
            #expect((terminal.nativeBackgroundColor.alphaComponent < 1) == isFrost)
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
                // Or the scroller of the terminal, from the zoom before.
                #expect(
                    hit is RafuTerminalView || hit?.superview is RafuTerminalView,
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
            #expect(await mounted.settle { terminal.nativeBackgroundColor.alphaComponent == 1 })
            #expect(
                terminal.getSelection()?.trimmingCharacters(in: .whitespaces) == "bravo",
                "\(appearance) \(scale) after focus")
            mounted.mouse(.leftMouseDown, at(14), clicks: 2)
            mounted.mouse(.leftMouseUp, at(14), clicks: 2)
            #expect(terminal.getSelection() == "charlie")

            // A link opens from a card without the keyboard too.
            mounted.board.backToBoard()
            mounted.board.focus(mounted.board.cards[0].id)
            terminal.feed(text: "\u{1b}[2J\u{1b}[Hhttps://example.com/a b\r\n")
            let (spy, before) = (LinkSpy(), terminal.terminalDelegate)
            terminal.terminalDelegate = spy
            mounted.mouse(.leftMouseDown, at(9.5), flags: .command)
            mounted.mouse(.leftMouseUp, at(9.5), flags: .command)
            #expect(spy.links == ["https://example.com/a"], "\(appearance) \(scale)")
            terminal.terminalDelegate = before

            let text = (0..<200).map { "line \($0)" }.joined(separator: "\r\n")
            terminal.feed(text: text)
            #expect(terminal.scrollPosition == 1)
            let wheel = try #require(
                CGEvent(
                    scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 4,
                    wheel2: 0, wheel3: 0))
            let target = mounted.window.contentView?.hitTest(at(4))
            target?.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
            #expect(terminal.scrollPosition < 1, "\(appearance) \(scale)")
            terminal.scroll(toPosition: 1)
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

    @Test("The slab adds no mask and no blur; bent cuts no terminal; frost is one blur")
    func layers() async throws {
        func counts(_ appearance: CanvasCardAppearance) async throws -> (blurs: Int, masks: Int) {
            let mounted = try await MountedCardBoard(appearance, count: 2)
            defer { mounted.close() }
            try await mounted.start()
            // The second card has no keyboard.
            try await mounted.rest()
            mounted.window.displayIfNeeded()
            let layers = Self.all(mounted.window.contentView?.layer)
            for card in mounted.board.cards {
                var layer = mounted.view(card)?.layer
                #expect(layer != nil)
                while let next = layer {
                    #expect(next.mask == nil, "\(appearance.unfocused)")
                    layer = next.superlayer
                }
            }
            return (
                layers.count { String(describing: Swift.type(of: $0)) == "CABackdropLayer" },
                layers.count { $0.mask != nil }
            )
        }
        let flat = try await counts(Self.looks[0])
        let slab = try await counts(Self.looks[1])
        #expect(slab.blurs == flat.blurs)
        #expect(slab.masks == flat.masks)
        let bent = try await counts(CanvasCardAppearance(unfocused: .bentScreen))
        #expect(bent.blurs == flat.blurs)
        #expect(bent.masks > flat.masks)
        #expect(bent.masks - flat.masks <= 6, "One small mask for each gradient")
        let frost = try await counts(CanvasCardAppearance(unfocused: .realFrost))
        #expect(frost.blurs == flat.blurs + 1)
        #expect(frost.masks == flat.masks)
    }

    @Test("Real frost stops for a pan and for a card over a card, and no terminal draws again")
    func frostRules() async throws {
        let mounted = try await MountedCardBoard(
            CanvasCardAppearance(unfocused: .realFrost), count: 3)
        defer { mounted.close() }
        try await mounted.start()
        func blurs() -> Int {
            mounted.window.contentView?.layoutSubtreeIfNeeded()
            return Self.all(mounted.window.contentView?.layer).count {
                String(describing: Swift.type(of: $0)) == "CABackdropLayer"
            }
        }
        try await mounted.rest()
        // The first card has the keyboard.
        #expect(await mounted.settle { blurs() == 2 })
        let terminal = try #require(mounted.view(mounted.board.cards[1]))
        let alpha = terminal.nativeBackgroundColor.alphaComponent
        #expect(alpha < 1)

        var viewport = mounted.board.viewport
        viewport.x += 12
        mounted.board.setViewport(viewport)
        #expect(await mounted.settle { blurs() == 0 })
        #expect(terminal.nativeBackgroundColor.alphaComponent == alpha)
        #expect(await mounted.settle { blurs() == 2 })

        // The third card goes over the second one: it is solid.
        let third = mounted.board.cards[2]
        var rect = mounted.board.cards[1].rect
        rect.x += 100
        rect.y += 60
        mounted.board.setRect(rect, for: third.id)
        #expect(await mounted.settle { blurs() == 1 })
        let front = MountedCardBoard.terminalViews(in: mounted.window.contentView)
            .filter { $0.nativeBackgroundColor.alphaComponent == 1 }
        #expect(front.count == 2, "The card in front and the one with the keyboard")
    }

    @Test("Real frost paints the card's own colour one time at each place")
    func frostPaint() async throws {
        let mounted = try await MountedCardBoard(
            CanvasCardAppearance(unfocused: .realFrost), count: 2)
        defer { mounted.close() }
        try await mounted.start()
        let card = mounted.board.cards[1]
        mounted.show(card, scale: 1)
        try await mounted.rest()
        let terminal = try #require(mounted.view(card))
        terminal.feed(text: "\u{1b}[?25l\u{1b}[2J\u{1b}[H")
        _ = await mounted.settle { mounted.view(card) != nil }
        let view = try #require(mounted.window.contentView)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let side = Double(bitmap.pixelsWide) / view.bounds.width
        // The picture replaces what is below the terminal, so its opacity shows
        // how many times the colour is there. A second paint gives above 0.94.
        func opacity(_ x: Double, _ y: Double) -> Double {
            let point = mounted.point(card, x: x, y: y)
            return bitmap.colorAt(
                x: Int(point.x * side), y: Int((view.bounds.height - point.y) * side)
            )!.alphaComponent
        }
        let wanted = CanvasFrostTint(theme: RafuThemeCatalog.indigo).opacity
        #expect(abs(terminal.nativeBackgroundColor.alphaComponent - wanted) < 0.001)
        // The middle, the right margin and the strip below the last row.
        for (x, y) in [(200.0, 200.0), (470, 200), (476, 200), (300, 311)] {
            #expect(abs(opacity(x, y) - wanted) < 0.08, "\(x),\(y): \(opacity(x, y))")
        }
    }

    @Test("A change of only the alpha keeps the font, the selection and the program's colours")
    func alphaOnly() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/",
            shell: TerminalShell(path: "/bin/sh", name: "sh", isDefault: true))
        let view = RafuTerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let theme = RafuThemeCatalog.indigo
        controller.applyTheme(theme, to: view)
        let own = NSFont.rafuMonospaced(ofSize: 17, weight: .bold)
        view.font = own
        view.feed(text: "alpha")
        view.selectAll(nil)
        controller.applyTheme(theme, backgroundAlpha: 0.7, to: view)
        #expect(view.font == own)
        #expect(view.getSelection()?.contains("alpha") == true)
        #expect(abs(view.nativeBackgroundColor.alphaComponent - 0.7) < 0.001)
        controller.applyTheme(theme, to: view)
        #expect(view.nativeBackgroundColor == NSColor(rafuHex: theme.editor.background))
        #expect(view.font == own)
        controller.applyTheme(RafuThemeCatalog.khadi, to: view)
        #expect(view.font != own)
    }

    /// Layers with a bitmap at 50, 100 and 200 %, and their size in bytes.
    @Test("No style adds a bitmap", arguments: [0.5, 1, 2])
    func bitmaps(scale: Double) async throws {
        func bitmaps(_ appearance: CanvasCardAppearance) async throws -> [Int] {
            // Big enough for the cards side by side: a card over a card has no
            // frost.
            let mounted = try await MountedCardBoard(
                appearance, count: 6,
                size: CGSize(width: 1500 * scale + 20, height: 680 * scale + 80))
            defer { mounted.close() }
            // All cards are in view at each zoom.
            for (index, card) in mounted.board.cards.enumerated() {
                mounted.board.setRect(
                    CanvasRect(
                        x: Double(index % 3) * 500, y: Double(index / 3) * 340, width: 480,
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
                    MountedCardBoard.terminalViews(in: mounted.window.contentView).count == 6
                })
            mounted.board.backToBoard()
            mounted.board.selection = []
            var draws = 0
            _ = await mounted.settle {
                mounted.window.displayIfNeeded()
                CATransaction.flush()
                draws += 1
                return draws > 40
            }
            let blurs = Self.all(mounted.window.contentView?.layer).count {
                String(describing: Swift.type(of: $0)) == "CABackdropLayer"
            }
            #expect(blurs == (appearance.unfocused == .realFrost ? 6 : 0))
            #expect(
                MountedCardBoard.terminalViews(in: mounted.window.contentView).count == 6,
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
        #expect(flat.count > 6, "The test sees the terminals")
        for style in [AppearanceUnfocusedTerminals.glassSlab, .bentScreen, .realFrost] {
            let other = try await bitmaps(CanvasCardAppearance(unfocused: style))
            #expect(other.count == flat.count, "\(style)")
            #expect(other.reduce(0, +) - flat.reduce(0, +) < 1_048_576, "\(style)")
        }
    }

    private static func all(_ layer: CALayer?) -> [CALayer] {
        guard let layer else { return [] }
        return [layer] + (layer.sublayers ?? []).flatMap { all($0) }
    }
}
