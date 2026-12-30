import CoreGraphics
import Foundation
import Observation

/// The size and the place of the drawing in the panel. Pure.
nonisolated enum ChatFrameGeometry {
    /// At least this much of the drawing area (screen points) stays in view.
    static let panMargin = 40.0
    static let fitMargin = 10.0

    /// The drawing area of a frame that opens: the frame, and at least the
    /// space of an empty one. The board fits a frame around its members, so a
    /// frame with one small item has no space to draw beside it.
    static func extent(opening frame: CanvasRect) -> CanvasRect {
        let least = CanvasBoardState.emptyFrameSize
        var result = frame
        result.width = max(frame.width, Double(least.width))
        result.height = max(frame.height, Double(least.height))
        result.x = frame.x - (result.width - frame.width) / 2
        result.y = frame.y - (result.height - frame.height) / 2
        return result
    }

    static func union(_ first: CanvasRect, _ second: CanvasRect) -> CanvasRect {
        let x = min(first.x, second.x)
        let y = min(first.y, second.y)
        return CanvasRect(
            x: x, y: y, width: max(first.x + first.width, second.x + second.width) - x,
            height: max(first.y + first.height, second.y + second.height) - y)
    }

    /// `rect` with the space between an item and the outline.
    static func padded(_ rect: CanvasRect) -> CanvasRect {
        CanvasRect(
            x: rect.x - 16, y: rect.y - 16, width: rect.width + 32, height: rect.height + 32)
    }

    static func fitted(
        _ extent: CanvasRect, in size: CGSize, maximum: Double = 2,
        margin: Double = fitMargin
    ) -> CanvasViewport {
        CanvasZoomMetrics.viewport(
            fitting: extent.cgRect, in: size, maximumScale: maximum, horizontalMargin: margin,
            verticalMargin: margin)
    }

    /// The full width of `extent`, from its top.
    static func fittedWidth(_ extent: CanvasRect, in size: CGSize, maximum: Double)
        -> CanvasViewport
    {
        let space = max(Double(size.width) - 2 * fitMargin, 1)
        let scale = CanvasZoomMetrics.clamped(min(maximum, space / max(extent.width, 1)))
        var result = CanvasViewport()
        result.scale = scale
        result.x = (Double(size.width) - extent.width * scale) / 2 - extent.x * scale
        result.y = fitMargin - extent.y * scale
        return result
    }

    /// `viewport` moved so that a part of `extent` stays in a pane of `size`.
    static func limited(_ viewport: CanvasViewport, extent: CanvasRect, in size: CGSize)
        -> CanvasViewport
    {
        guard size.width > 0, size.height > 0 else { return viewport }
        func limit(_ value: Double, origin: Double, length: Double, pane: Double) -> Double {
            let start = origin * viewport.scale
            let shown = length * viewport.scale
            let margin = min(panMargin, shown, pane)
            return min(pane - margin - start, max(margin - start - shown, value))
        }
        var result = viewport
        result.x = limit(
            viewport.x, origin: extent.x, length: extent.width, pane: Double(size.width))
        result.y = limit(
            viewport.y, origin: extent.y, length: extent.height, pane: Double(size.height))
        return result
    }
}

/// One frame in the side panel: its own selection, tool and viewport. The
/// board's are not changed. View state only, nothing here is saved.
@Observable
@MainActor
final class ChatFrameSurfaceState {
    private(set) var selection: Set<CanvasCardID> = []
    @ObservationIgnored let tool = CanvasWhiteboardTool()
    private(set) var viewport = CanvasViewport()
    private(set) var visibleSize: CGSize = .zero
    /// The drawing area, in board points. The board makes a frame smaller and
    /// larger with its members. This area only grows while the user works in
    /// it, so the outline, the grid and the viewport stay where they are.
    private(set) var extent: CanvasRect?
    /// The item whose text the user edits in the panel.
    var editing: CanvasCardID?
    /// A new frame opens with its name selected.
    var wantsName = false
    /// The board's rect of the frame when the panel saw it last.
    @ObservationIgnored private var lastFrame: CanvasRect?
    /// True until the user scrolls or zooms: a new pane size then shows the
    /// full drawing area again.
    @ObservationIgnored private var showsAll = true

    nonisolated enum FitRule: Equatable, Sendable {
        case all
        /// The full picture, at this scale at most.
        case picture(maximum: Double)
        /// The full width of a tall picture, from its top.
        case width(maximum: Double)
    }

    @ObservationIgnored private var fitRule = FitRule.all

    func select(_ ids: Set<CanvasCardID>) {
        if selection != ids { selection = ids }
    }

    func toggle(_ id: CanvasCardID) { selection.formSymmetricDifference([id]) }

    // MARK: Drawing area

    /// The panel shows the frame again. It can have a new place on the board.
    func open(frame: CanvasRect, content: CanvasRect) {
        guard let extent, let lastFrame else {
            lastFrame = frame
            reset(to: frame)
            return
        }
        let isMoved = lastFrame.x != frame.x || lastFrame.y != frame.y
        if isMoved, lastFrame.width == frame.width, lastFrame.height == frame.height {
            let dx = frame.x - lastFrame.x
            let dy = frame.y - lastFrame.y
            self.lastFrame = frame
            self.extent = CanvasFrameLayout.moved(extent, dx: dx, dy: dy)
            var next = viewport
            next.x -= dx * viewport.scale
            next.y -= dy * viewport.scale
            show(next)
        } else {
            follow(frame: frame, content: content)
        }
    }

    /// The items of the frame changed. `frame` is the rect of the frame, and
    /// `content` that of its items. `byUser` is an edit from this panel: the
    /// view must not move below the pointer.
    func follow(frame: CanvasRect, content: CanvasRect, byUser: Bool = false) {
        guard frame != lastFrame else { return }
        lastFrame = frame
        guard let extent, extent.cgRect.intersects(content.cgRect) else {
            reset(to: frame)
            return
        }
        guard !extent.cgRect.contains(content.cgRect) else { return }
        self.extent = ChatFrameGeometry.union(extent, ChatFrameGeometry.padded(content))
        if !byUser, showsAll { fit() }
    }

    private func reset(to frame: CanvasRect) {
        extent = ChatFrameGeometry.extent(opening: frame)
        fit()
    }

    /// The drawing is a diagram of this size.
    func show(size: CGSize) {
        fitRule = .all
        let area = CanvasRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        guard extent != area else { return }
        extent = area
        if showsAll { fit() } else { show(viewport) }
    }

    /// The drawing is another picture. It always opens in its full view.
    func open(picture size: CGSize, fitting rule: FitRule) {
        fitRule = rule
        extent = CanvasRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        fit()
    }

    // MARK: Viewport

    func fit() {
        showsAll = true
        guard let extent, visibleSize.width > 0, visibleSize.height > 0 else { return }
        switch fitRule {
        case .all: show(ChatFrameGeometry.fitted(extent, in: visibleSize))
        case .picture(let maximum):
            show(
                ChatFrameGeometry.fitted(
                    extent, in: visibleSize, maximum: maximum,
                    margin: 2 * ChatFrameGeometry.fitMargin))
        case .width(let maximum):
            show(ChatFrameGeometry.fittedWidth(extent, in: visibleSize, maximum: maximum))
        }
    }

    /// The pane has a new size. The middle of the view stays in the middle.
    func resized(to size: CGSize) {
        let old = visibleSize
        guard size != old else { return }
        visibleSize = size
        if showsAll || old.width <= 0 || old.height <= 0 {
            if showsAll { fit() }
            return
        }
        guard size.width > 0, size.height > 0 else { return }
        var next = viewport
        next.x += Double(size.width - old.width) / 2
        next.y += Double(size.height - old.height) / 2
        show(next)
    }

    /// Moves the content by a scroll or drag delta (screen points).
    func pan(from start: CanvasViewport? = nil, dx: Double, dy: Double) {
        showsAll = false
        var next = start ?? viewport
        next.x += dx
        next.y += dy
        show(next)
    }

    func zoom(toScale scale: Double, from start: CanvasViewport, anchor: CGPoint) {
        showsAll = false
        show(
            CanvasZoomMetrics.viewport(
                scaling: start, to: CanvasZoomMetrics.interactiveClamped(scale, from: start.scale),
                in: visibleSize, anchor: anchor))
    }

    /// Zooms about the middle of the pane, for a button or a key.
    func zoom(by factor: Double) {
        zoom(
            toScale: viewport.scale * factor, from: viewport,
            anchor: CGPoint(x: visibleSize.width / 2, y: visibleSize.height / 2))
    }

    private func show(_ value: CanvasViewport) {
        let next =
            extent.map { ChatFrameGeometry.limited(value, extent: $0, in: visibleSize) } ?? value
        if next.isValid, next != viewport { viewport = next }
    }

    // MARK: Points

    func project(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: Double(point.x) * viewport.scale + viewport.x,
            y: Double(point.y) * viewport.scale + viewport.y)
    }

    func unproject(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: (Double(point.x) - viewport.x) / viewport.scale,
            y: (Double(point.y) - viewport.y) / viewport.scale)
    }

    /// The middle of the pane, in board points.
    var center: CGPoint {
        if visibleSize.width > 0, visibleSize.height > 0 {
            return unproject(CGPoint(x: visibleSize.width / 2, y: visibleSize.height / 2))
        }
        return extent.map { CGPoint(x: $0.cgRect.midX, y: $0.cgRect.midY) } ?? .zero
    }
}

/// One state for each frame and diagram that the panel of a chat showed. It stays when
/// the chat goes to Board and back.
@MainActor
final class ChatFrameSurfaceStates {
    private var states: [CanvasCardID: ChatFrameSurfaceState] = [:]

    func state(for frame: CanvasCardID) -> ChatFrameSurfaceState {
        if let state = states[frame] { return state }
        let state = ChatFrameSurfaceState()
        states[frame] = state
        return state
    }

    /// Lets go of the frames that are not on the board. Undo can bring a
    /// frame back; it then opens as a new one.
    func prune(keeping ids: Set<CanvasCardID>) {
        if states.keys.contains(where: { !ids.contains($0) }) {
            states = states.filter { ids.contains($0.key) }
        }
    }
}
