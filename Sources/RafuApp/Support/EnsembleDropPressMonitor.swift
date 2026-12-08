import AppKit

/// Diagnostics only (`ensemble-drop`): logs a press in a workspace window's
/// navigator sidebar column that moved and was held like a drag, but that
/// started no board drag (`press no lift`). The rule is
/// `EnsembleDropPressRule`.
///
/// One local monitor for left mouse down and up, installed once at app
/// start. It is a read-only tap: it returns every event unchanged, so it
/// cannot change a click, a drag or a context menu. It reads the event's own
/// window (`event.window`), never the key window, because several workspace
/// windows can be open. It logs no path, title or text.
@MainActor
final class EnsembleDropPressMonitor {
    static let shared = EnsembleDropPressMonitor()

    /// A mouse down in a sidebar column, kept until the next mouse up.
    private struct Press {
        var timestamp: TimeInterval
        var screenPoint: NSPoint
        var locationInWindow: NSPoint
        var windowNumber: Int
        var dragStartCount: Int
    }

    private var monitor: Any?
    private var press: Press?

    private init() {}

    /// Installs the monitor. A second call does nothing.
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) {
            [weak self] event in
            self?.handle(event)
            return event
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            press = Self.sidebarPress(event)
        case .leftMouseUp:
            guard let press else { return }
            self.press = nil
            finish(press, upEvent: event)
        default:
            break
        }
    }

    /// The press, when `event` is a mouse down in a workspace window's
    /// navigator sidebar column; else `nil`.
    private static func sidebarPress(_ event: NSEvent) -> Press? {
        guard let window = event.window,
            let session = WorkspaceWindowRegistry.shared.entries.values
                .first(where: { $0.window === window })?.session
        else { return nil }
        let columnWidth: Double? =
            session.showsSidebarPane
            ? Double(WorkspaceActivityRail.width)
                + WorkbenchSidebarResize.clamp(session.sidebarWidth)
            : nil
        let inColumn = EnsembleDropPressRule.isInSidebarColumn(
            x: event.locationInWindow.x, windowWidth: window.frame.width,
            columnWidth: columnWidth, edge: WorkbenchLayoutPreferences.sidebarEdge())
        guard inColumn else { return nil }
        return Press(
            timestamp: event.timestamp, screenPoint: screenPoint(event),
            locationInWindow: event.locationInWindow, windowNumber: window.windowNumber,
            dragStartCount: EnsembleDropLogState.dragStartCount)
    }

    private func finish(_ press: Press, upEvent: NSEvent) {
        let up = Self.screenPoint(upEvent)
        let moved = hypot(up.x - press.screenPoint.x, up.y - press.screenPoint.y)
        let heldMs = Int(((upEvent.timestamp - press.timestamp) * 1_000).rounded())
        let dragStarted = EnsembleDropLogState.dragStartCount != press.dragStartCount
        guard
            EnsembleDropPressRule.shouldLog(
                movedPoints: Double(moved), heldMilliseconds: heldMs, dragStarted: dragStarted,
                inSidebarColumn: true)
        else { return }
        let window = NSApp?.window(withWindowNumber: press.windowNumber)
        EnsembleDropLog.logPressNoLift(
            heldMs: heldMs, movedPt: Int(moved.rounded()),
            window: EnsembleDropWindowState(window),
            hitClass: Self.hitClass(in: window, at: press.locationInWindow))
    }

    /// The pointer in screen coordinates for `event`.
    private static func screenPoint(_ event: NSEvent) -> NSPoint {
        guard let window = event.window else { return NSEvent.mouseLocation }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    /// The class name of the view below `locationInWindow`, or `none`.
    private static func hitClass(in window: NSWindow?, at locationInWindow: NSPoint) -> String {
        guard let content = window?.contentView else { return "none" }
        let point = content.superview?.convert(locationInWindow, from: nil) ?? locationInWindow
        return content.hitTest(point).map { String(describing: type(of: $0)) } ?? "none"
    }
}
