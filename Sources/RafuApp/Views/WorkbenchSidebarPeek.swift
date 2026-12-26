import AppKit
import Observation
import SwiftUI

/// Closes a sidebar that lies over the editor: Escape, or a click in the
/// editor. The keyboard focus then goes back to where it was before the
/// sidebar opened. One for each window. It returns each click unchanged, so
/// the click also does its normal work in the editor.
@Observable
final class WorkbenchSidebarPeek {
    /// The window of the sidebar.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private weak var marker: NSView?
    /// The frame of a panel that is no longer in the window.
    @ObservationIgnored private var lastPanelFrame = CGRect.null
    @ObservationIgnored private weak var earlierResponder: NSResponder?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored var edge = WorkbenchSidebarEdge.leading
    @ObservationIgnored private var close: (() -> Void)?

    /// Follows the state of the sidebar.
    func update(isPeek: Bool, edge: WorkbenchSidebarEdge, close: @escaping () -> Void) {
        self.edge = edge
        guard isPeek != (monitor != nil) else { return }
        if isPeek {
            self.close = close
            earlierResponder = window?.firstResponder
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                self?.handle(event)
                return event
            }
        } else {
            if let window { giveFocusBack(in: window) }
            stop()
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        close = nil
        earlierResponder = nil
    }

    isolated deinit { stop() }

    /// True when it used the key. A text field in the panel gets the key
    /// first, because Escape can end a rename; `onExitCommand` of the panel
    /// closes the sidebar when the field has no use for it.
    func closeOnEscape(in window: NSWindow, isTabSwitcherOpen: Bool) -> Bool {
        guard let close, window.attachedSheet == nil, !isTabSwitcherOpen else { return false }
        let responder = window.firstResponder
        if let text = responder as? NSTextInputClient, text.hasMarkedText() { return false }
        if responder is NSText, isInPanel(responder) { return false }
        close()
        return true
    }

    private func handle(_ event: NSEvent) {
        guard let window, event.window === window, window.attachedSheet == nil,
            Self.isClickInEditor(event.locationInWindow, panel: panelFrame, edge: edge)
        else { return }
        close?()
    }

    /// Whether a click closes the sidebar. The tabs beside the panel do not
    /// close it, and neither do the title bar, the pill, the status bar and
    /// the split handle. The points are those of the window, with y up.
    nonisolated static func isClickInEditor(
        _ point: CGPoint, panel: CGRect, edge: WorkbenchSidebarEdge
    ) -> Bool {
        guard !panel.isNull, point.y >= panel.minY,
            point.y <= panel.maxY - RafuMetrics.tabShelfHeight
        else { return false }
        let handle: CGFloat = 6 + WorkbenchDeckLane.handleDeckOverlap
        return edge == .leading
            ? point.x > panel.maxX + handle : point.x < panel.minX - handle
    }

    // MARK: The panel

    private var panelFrame: CGRect {
        guard let marker, marker.window != nil else { return lastPanelFrame }
        return marker.convert(marker.bounds, to: nil)
    }

    fileprivate func panelAppeared(_ view: NSView) { marker = view }

    fileprivate func panelWillGo(_ view: NSView) {
        guard marker === view, view.window != nil else { return }
        lastPanelFrame = panelFrame
    }

    // MARK: Focus

    private func isInPanel(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView, view.window != nil else { return false }
        let frame = view.convert(view.bounds, to: nil)
        return !panelFrame.isNull && panelFrame.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Only when the focus was in the panel or fell to the window. A click in
    /// the editor already gave it to the editor.
    private func giveFocusBack(in window: NSWindow) {
        let current = window.firstResponder
        guard current == nil || current === window || isInPanel(current) else { return }
        guard let earlier = earlierResponder, earlier !== current, !isInPanel(earlier),
            (earlier as? NSView).map({ $0.window === window }) ?? true
        else { return }
        window.makeFirstResponder(earlier)
    }
}

/// Tells the peek where the open panel is. It takes no click.
struct WorkbenchSidebarPeekMarker: NSViewRepresentable {
    let peek: WorkbenchSidebarPeek

    func makeNSView(context: Context) -> Marker {
        let view = Marker()
        view.peek = peek
        return view
    }

    func updateNSView(_ view: Marker, context: Context) {}

    final class Marker: NSView {
        weak var peek: WorkbenchSidebarPeek?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { peek?.panelWillGo(self) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { peek?.panelAppeared(self) }
        }
    }
}
