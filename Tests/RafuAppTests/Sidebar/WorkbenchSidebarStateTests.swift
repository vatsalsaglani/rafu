import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The Float, Grow and Top sidebars in a real window view, off the screen. Nothing
/// here writes to the real defaults or to the disk.
@Suite("Sidebar styles in a window", .serialized)
@MainActor
struct WorkbenchSidebarStateTests {
    // MARK: The toggle

    @Test("The toggle pins a closed or floating sidebar, and closes a pinned one")
    func toggle() throws {
        try withWindow(style: .float, isPinned: false) { host in
            #expect(host.presentation == .closed)
            host.session.toggleSidebar()
            #expect(host.presentation == .pinned && host.settings.effective.sidebarPinned)
            host.session.toggleSidebar()
            #expect(host.presentation == .closed)

            // An icon opens it the way it was open last.
            host.settings.set(.sidebarPinned, to: .flag(false))
            host.session.selectNavigatorRailIcon(.search)
            #expect(host.presentation == .peek && host.session.navigatorMode == .search)
            host.session.selectNavigatorRailIcon(.terminals)
            #expect(host.presentation == .peek && host.session.navigatorMode == .terminals)
            host.session.toggleSidebar()
            #expect(host.presentation == .pinned)
            host.session.selectNavigatorRailIcon(.terminals)
            #expect(host.presentation == .closed)
        }
    }

    @Test("In a small window the toggle opens and closes a peek, and changes no setting")
    func toggleInSmallWindow() throws {
        try withWindow(style: .float, isPinned: true, size: CGSize(width: 774, height: 480)) {
            host in
            host.session.toggleSidebar()
            #expect(!host.session.isSidebarCollapsed)
            host.layOut()
            #expect(host.frames[.sidebar]?.width == 300)
            #expect(host.frames[.editor].map { $0.width >= 472 } ?? true)
            host.session.toggleSidebar()
            #expect(host.session.isSidebarCollapsed)
            #expect(host.settings.effective.sidebarPinned)
        }
    }

    @Test("The window's closure does not keep the session")
    func closureHoldsNoSession() throws {
        weak var session: WorkspaceSession?
        try autoreleasepool {
            try withWindow(style: .float, isPinned: false) { host in
                session = host.session
                #expect(host.session.keepSidebarOpen != nil)
                host.empty()
            }
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        #expect(session == nil)
    }

    @Test("Dock keeps the plain toggle")
    func dockToggle() throws {
        try withWindow(style: .dock, isPinned: false) { host in
            host.session.toggleSidebar()
            #expect(!host.session.isSidebarCollapsed)
            host.session.toggleSidebar()
            #expect(host.session.isSidebarCollapsed)
            #expect(!host.settings.effective.sidebarPinned)
        }
    }

    @Test("Zen mode hides the pill and the panel, and the toggle leaves it")
    func zen() throws {
        try withWindow(style: .grow, isPinned: false) { host in
            host.session.isSidebarCollapsed = false
            host.session.toggleZenMode()
            #expect(!host.session.showsNavigatorRail && host.presentation == .closed)
            host.session.toggleSidebar()
            #expect(!host.session.isZenMode && host.presentation == .peek)
            #expect(!host.settings.effective.sidebarPinned)
        }
    }

    // MARK: Places

    /// The panels that start no process and read no folder of the user. The
    /// Agents panel looks for the installed agent CLIs, and History and
    /// Meetings read their stores.
    private static let quietModes: [WorkspaceNavigatorMode] = [
        .files, .search, .terminals, .ensemble,
    ]

    @Test(
        "The pill is in the vertical centre and the panel beside it, on each side",
        arguments: [AppearanceSidebarStyle.float, .grow], WorkbenchSidebarEdge.allCases)
    func places(style: AppearanceSidebarStyle, edge: WorkbenchSidebarEdge) throws {
        try withWindow(style: style, isPinned: true, edge: edge) { host in
            let width = host.size.width
            let row = CGRect(
                x: 0, y: WindowTitlebarRow.height, width: width,
                height: host.size.height - WindowTitlebarRow.height - RafuMetrics.statusBarHeight)
            func fromEdge(_ frame: CGRect) -> CGFloat {
                edge == .leading ? frame.minX : width - frame.maxX
            }
            let closed = try #require(host.frames[.rail])
            #expect(closed.width == 36 && fromEdge(closed) == 5)
            #expect(abs(closed.midY - row.midY) <= 0.5)

            for mode in Self.quietModes {
                host.session.navigatorMode = mode
                host.session.isSidebarCollapsed = false
                host.layOut()
                let panel = try #require(host.frames[.sidebar])
                #expect(panel.width == 300, "\(mode)")
                #expect(fromEdge(panel) == (style == .float ? 46 : 42), "\(mode)")
                #expect(panel.minY == row.minY + (style == .float ? 2 : 4), "\(mode)")
                #expect(panel.maxY == row.maxY - (style == .float ? 12 : 14), "\(mode)")
                // The icons do not move.
                #expect(host.frames[.rail] == closed)
            }
        }
    }

    @Test(
        "Top: a centred pill, and with the sidebar open a row above a flat panel",
        arguments: [true, false], WorkbenchSidebarEdge.allCases)
    func rowPlaces(isPinned: Bool, edge: WorkbenchSidebarEdge) throws {
        try withWindow(style: .header, isPinned: isPinned, edge: edge) { host in
            let width = host.size.width
            let top = WindowTitlebarRow.height
            let height = host.size.height - top - RafuMetrics.statusBarHeight
            let closed = try #require(host.frames[.rail])
            #expect(closed.width == 36 && closed.height == 285)
            #expect((edge == .leading ? closed.minX : width - closed.maxX) == 5)
            #expect(abs(closed.midY - (top + height / 2)) <= 0.5)

            for (pane, length) in [(300.0, 285.0), (236, 195), (220, 195)] {
                host.session.sidebarWidth = Double(pane)
                for mode in Self.quietModes {
                    host.session.navigatorMode = mode
                    host.session.isSidebarCollapsed = false
                    host.layOut()
                    let panel = try #require(host.frames[.sidebar])
                    #expect(
                        panel
                            == CGRect(
                                x: edge == .leading ? 0 : width - pane, y: top, width: pane,
                                height: height), "\(mode)")
                    #expect(
                        host.frames[.rail]
                            == CGRect(
                                x: panel.minX + 8, y: top + 8, width: length, height: 36),
                        "\(mode)")
                }
            }
            host.session.isSidebarCollapsed = true
            host.layOut()
            #expect(host.frames[.rail] == closed)
        }
    }

    @Test("Top in a small window is a peek, and the editor keeps its minimum")
    func rowInSmallWindow() throws {
        try withWindow(style: .header, isPinned: true, size: CGSize(width: 774, height: 480)) {
            host in
            for (pane, start) in [(CGFloat(300), CGFloat(46)), (288, 294), (236, 242)] {
                host.session.sidebarWidth = Double(pane)
                host.session.isSidebarCollapsed = false
                host.layOut()
                #expect(host.frames[.sidebar]?.width == pane)
                let editor = 774 - start - RafuMetrics.deckInsetTrailing
                #expect(editor >= 472)
                if let frame = host.frames[.editor] { #expect(frame.width == editor) }
            }
        }
    }

    @Test("With the standard values the rail and the sidebar are at the edge, as before")
    func dockPlaces() throws {
        try withWindow(style: nil, isPinned: true) { host in
            host.session.isSidebarCollapsed = false
            host.layOut()
            #expect(host.frames[.rail]?.width == 38 && host.frames[.rail]?.minX == 0)
            #expect(host.frames[.sidebar]?.minX == 38)
        }
    }

    // MARK: Peek

    @Test("Escape closes a peek, but first a text field in the panel gets the key")
    func escape() throws {
        let fixture = PeekWindow()
        defer { fixture.close() }
        var closed = 0
        let peek = fixture.peek
        #expect(!peek.closeOnEscape(in: fixture.window, isTabSwitcherOpen: false))
        peek.update(isPeek: true, edge: .leading) { closed += 1 }
        #expect(!peek.closeOnEscape(in: fixture.window, isTabSwitcherOpen: true))
        fixture.window.makeFirstResponder(fixture.panelText)
        #expect(!peek.closeOnEscape(in: fixture.window, isTabSwitcherOpen: false))
        #expect(closed == 0)
        fixture.window.makeFirstResponder(fixture.editor)
        #expect(peek.closeOnEscape(in: fixture.window, isTabSwitcherOpen: false))
        #expect(closed == 1)
    }

    @Test("The focus goes back to where it was, but not after a click somewhere else")
    func focusReturns() throws {
        let fixture = PeekWindow()
        defer { fixture.close() }
        let (window, peek) = (fixture.window, fixture.peek)
        window.makeFirstResponder(fixture.editor)
        peek.update(isPeek: true, edge: .leading) {}
        window.makeFirstResponder(fixture.panelText)
        peek.update(isPeek: false, edge: .leading) {}
        #expect(window.firstResponder === fixture.editor)

        peek.update(isPeek: true, edge: .leading) {}
        window.makeFirstResponder(fixture.other)
        peek.update(isPeek: false, edge: .leading) {}
        #expect(window.firstResponder === fixture.other)
    }

    /// A window with an editor, another view and the panel of a peek.
    @MainActor
    private final class PeekWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled],
            backing: .buffered, defer: true)
        let peek = WorkbenchSidebarPeek()
        let editor = NSTextView(frame: CGRect(x: 400, y: 50, width: 300, height: 300))
        let other = NSTextView(frame: CGRect(x: 400, y: 380, width: 300, height: 50))
        let panelText = NSTextView(frame: CGRect(x: 60, y: 200, width: 200, height: 30))

        init() {
            window.isReleasedWhenClosed = false
            let marker = WorkbenchSidebarPeekMarker.Marker()
            marker.peek = peek
            marker.frame = CGRect(x: 46, y: 36, width: 300, height: 420)
            peek.window = window
            for view in [editor, other, marker, panelText] as [NSView] {
                window.contentView?.addSubview(view)
            }
        }

        func close() {
            peek.stop()
            window.close()
        }
    }

    // MARK: The window

    @MainActor
    private final class Host {
        let session: WorkspaceSession
        let settings: AppearanceSettings
        let frames = RafuPreviewPartFrames()
        let size: CGSize
        private let view: NSHostingView<AnyView>
        private let window: NSWindow

        init(size: CGSize, defaults: UserDefaults) {
            self.size = size
            settings = AppearanceSettings(defaults: defaults)
            session = WorkspaceSession(
                restorationStore: WorkspaceRestorationStore(
                    defaultsSuiteName: TestDefaultsSuite.name("sidebar-window"),
                    bookmarkMaker: { _ in throw CancellationError() }),
                closeSaveTracker: WorkspaceCloseSaveTracker(),
                canvasStore: WorkspaceCanvasStore(usesDisk: false))
            session.descriptor = WorkspaceDescriptor(
                displayName: "rafu", location: .local(.init(path: "/nonexistent/rafu")))
            session.isSidebarCollapsed = true
            view = NSHostingView(
                rootView: AnyView(
                    WorkspaceWindowView(session: session)
                        .coordinateSpace(.named(RafuPreviewPartFrames.space))
                        .environment(frames)
                        .environment(settings)
                        .defaultAppStorage(defaults)
                        .transaction { $0.disablesAnimations = true }))
            view.sizingOptions = []
            view.frame = CGRect(origin: .zero, size: size)
            window = NSWindow(
                contentRect: view.frame, styleMask: [.borderless], backing: .buffered,
                defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            layOut()
        }

        var presentation: WorkbenchSidebarLayout.Presentation {
            WorkbenchSidebarLayout(
                session: session, appearance: .init(settings.effective), widestPinned: .infinity
            ).presentation
        }

        func layOut() {
            for _ in 0..<3 {
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            }
        }

        /// Takes the window view away.
        func empty() {
            view.rootView = AnyView(EmptyView())
            layOut()
        }

        func close() { window.close() }
    }

    private func withWindow(
        style: AppearanceSidebarStyle?, isPinned: Bool, edge: WorkbenchSidebarEdge = .leading,
        size: CGSize = CGSize(width: 1100, height: 700), _ body: (Host) throws -> Void
    ) throws {
        _ = NSApplication.shared
        let suite = TestDefaultsSuite.name("sidebar-styles")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        if let style {
            defaults.set(style.rawValue, forKey: AppearanceOption.sidebarStyle.key)
            defaults.set(isPinned, forKey: AppearanceOption.sidebarPinned.key)
        }
        defaults.set(edge.rawValue, forKey: WorkbenchLayoutPreferences.sidebarEdgeKey)
        let host = Host(size: size, defaults: defaults)
        defer { host.close() }
        try body(host)
    }
}
