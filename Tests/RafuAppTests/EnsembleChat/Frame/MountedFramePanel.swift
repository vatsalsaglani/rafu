import AppKit
import RafuCore
import SwiftUI

@testable import RafuApp

/// The real side panel with one frame, in a window of the test process that is
/// never on the screen. SwiftUI gives a drag only to a window that is ordered
/// in, so `takesMouse` orders it in, far outside of each display.
@MainActor
final class MountedFramePanel {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let panel: ChatPanelSelection
    let window: NSWindow
    private(set) var asked: [CanvasCardID] = []

    var state: ChatFrameSurfaceState {
        guard case .frame(let id) = panel.item else { fatalError("No frame") }
        return EnsembleChatViewStates.shared.state(for: board).frames.state(for: id)
    }

    init(
        _ board: CanvasBoardState, session: WorkspaceSession, item: ChatPanelItem,
        theme: String = "indigo", size: CGSize = CGSize(width: 420, height: 716),
        isFullSize: Bool = false, takesMouse: Bool = false
    ) {
        self.board = board
        self.session = session
        panel = ChatPanelSelection(item: item, width: size.width, isFullSize: isFullSize)
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
        window.backgroundColor = NSColor(resolved.palette.editorBackground)
        window.contentView = NSHostingView(
            rootView: EnsembleChatPanel(board: board, session: session, selection: panel)
                .environment(\.chatShowOnBoard) { _ in }
                .environment(\.chatAskAboutFrame) { [weak self] in self?.asked.append($0) }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .rafuTheme(resolved)
                .rafuTypeScope()
                .rafuMotionScope())
        if takesMouse { window.orderBack(nil) }
        // The panel reads its stored width when it appears.
        window.contentView?.layoutSubtreeIfNeeded()
        panel.width = size.width
    }

    func settle(until condition: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            window.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    func rest(_ steps: Int = 6) async {
        for _ in 0..<steps {
            window.contentView?.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView?) -> [View] {
            guard let view else { return [] }
            return ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { all($0) }
        }
        return all(window.contentView)
    }

    /// The window point of a board point.
    func point(_ x: Double, _ y: Double) -> CGPoint {
        let surface = views(ChatFrameKeys.Host.self)[0]
        let origin = surface.convert(surface.bounds, to: nil)
        let shown = state.project(CGPoint(x: x, y: y))
        return CGPoint(x: origin.minX + shown.x, y: origin.maxY - shown.y)
    }

    func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) {
        let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: clicks, pressure: 1)!
        window.sendEvent(event)
    }

    /// A drag through board points.
    func drag(_ points: [(Double, Double)]) async {
        mouse(.leftMouseDown, point(points[0].0, points[0].1))
        await rest(1)
        for (x, y) in points.dropFirst() {
            mouse(.leftMouseDragged, point(x, y))
            await rest(1)
        }
        if let last = points.last { mouse(.leftMouseUp, point(last.0, last.1)) }
        await rest(2)
    }

    func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        window.sendEvent(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        session.teardownTerminalGroups()
    }
}
