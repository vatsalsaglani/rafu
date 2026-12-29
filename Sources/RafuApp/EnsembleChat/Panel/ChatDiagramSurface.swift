import AppKit
import SwiftUI

/// A diagram in the side panel, with its own zoom and place. The picture of the
/// full diagram has a pixel limit, so a large one is not sharp when it is near.
/// When the view rests, the part in view is drawn again at the size it has.
struct ChatDiagramSurface: View {
    @Environment(\.displayScale) private var displayScale
    let diagram: MermaidDiagram
    let theme: MermaidThemeSpec
    let raster: MermaidRenderService.Raster
    let board: CanvasBoardState
    let state: ChatFrameSurfaceState

    @State private var part: MermaidRenderService.Raster?
    @State private var keys = ChatFrameKeyFocus()
    @State private var magnifyStart: CanvasViewport?
    @State private var dragStart: CanvasViewport?

    private struct PartKey: Equatable {
        let diagram: MermaidDiagram
        let theme: MermaidThemeSpec
        let viewport: CanvasViewport
        let size: CGSize
        let displayScale: CGFloat
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            picture(raster)
            if let part { picture(part) }
        }
        .canvasCardFill(alignment: .topLeading)
        .clipped()
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) {
            $0.size
        } action: {
            state.resized(to: $0)
        }
        .background(
            CanvasScrollBridge(
                isEnabled: true, pan: { dx, dy in state.pan(dx: -dx, dy: -dy) },
                zoom: { factor, point in
                    let start = state.viewport
                    state.zoom(toScale: start.scale * factor, from: start, anchor: point)
                }, hidden: {})
        )
        .background(
            ChatFrameKeys(
                focus: keys, label: "Diagram", canUndo: board.canUndo, canRedo: board.canRedo,
                hasKeys: { _ in }, perform: perform)
        )
        .gesture(
            MagnifyGesture().onChanged { value in
                let start = magnifyStart ?? state.viewport
                magnifyStart = start
                state.zoom(
                    toScale: start.scale * value.magnification, from: start,
                    anchor: value.startLocation)
            }.onEnded { _ in magnifyStart = nil }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                if value.translation == .zero { keys.take() }
                guard
                    dragStart != nil || abs(value.translation.width) > 2
                        || abs(value.translation.height) > 2
                else { return }
                let start = dragStart ?? state.viewport
                dragStart = start
                state.pan(
                    from: start, dx: value.translation.width, dy: value.translation.height)
            }.onEnded { _ in dragStart = nil }
        )
        .overlay(alignment: .bottomTrailing) { ChatZoomControls(state: state) }
        .onChange(of: raster.pointSize, initial: true) { _, size in state.show(size: size) }
        // The old part has the old text or the old colours.
        .onChange(of: diagram) { _, _ in part = nil }
        .onChange(of: theme) { _, _ in part = nil }
        .task(
            id: PartKey(
                diagram: diagram, theme: theme, viewport: state.viewport, size: state.visibleSize,
                displayScale: displayScale)
        ) { await drawPart() }
    }

    private func picture(_ raster: MermaidRenderService.Raster) -> some View {
        let scale = state.viewport.scale
        let origin = state.project(raster.origin)
        return Image(decorative: raster.image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: raster.pointSize.width * scale, height: raster.pointSize.height * scale)
            .offset(x: origin.x, y: origin.y)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(raster.accessibilityLabel)
            .accessibilityHidden(raster.origin != .zero)
    }

    /// The part in view, in points of the diagram.
    static func visiblePart(of size: CGSize, viewport: CanvasViewport, pane: CGSize) -> CGRect {
        CGRect(
            x: -viewport.x / viewport.scale, y: -viewport.y / viewport.scale,
            width: pane.width / viewport.scale, height: pane.height / viewport.scale
        ).intersection(CGRect(origin: .zero, size: size))
    }

    private func drawPart() async {
        let wanted = state.viewport.scale * displayScale
        guard wanted > raster.scale * 1.05 else {
            part = nil
            return
        }
        // Only when the view rests. A new move cancels this task.
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        let region = Self.visiblePart(
            of: raster.pointSize, viewport: state.viewport, pane: state.visibleSize)
        guard !region.isNull, region.width > 1, region.height > 1 else { return }
        let next = try? await MermaidRenderService.shared.raster(
            for: diagram, theme: theme, scale: wanted, region: region)
        if let next, !Task.isCancelled { part = next }
    }

    private func perform(_ key: ChatFrameKey) {
        switch key {
        case .fit: state.fit()
        case .zoomIn: state.zoom(by: ChatZoomControls.step)
        case .zoomOut: state.zoom(by: 1 / ChatZoomControls.step)
        // The arrow keys move the view.
        case .move(let dx, let dy): state.pan(dx: -dx * 5, dy: -dy * 5)
        case .undo: board.performUndo()
        case .redo: board.performRedo()
        case .tool, .icons, .escape, .delete, .selectAll, .boardOnly: break
        }
    }
}
