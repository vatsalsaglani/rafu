import AppKit
import SwiftUI

/// The drawing area of one frame, with its own viewport. It writes nothing to
/// the board's viewport, selection or links.
struct ChatFrameSurface: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    let state: ChatFrameSurfaceState
    let actions: ChatFrameActions
    let keys: ChatFrameKeyFocus
    let title: String
    /// Opens the item in its own tab of the panel.
    let open: (CanvasCard) -> Void
    @Binding var hasKeys: Bool

    @State private var drag: Drag?
    @State private var resizeStart: CanvasRect?
    @State private var magnifyStart: CanvasViewport?

    private enum Drag {
        case press
        case pan(CanvasViewport)
        case move([CanvasCardID: CanvasRect])
        case marquee(CGRect, kept: Set<CanvasCardID>)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ChatFrameGrid(viewport: state.viewport, size: state.visibleSize)
            outline
            ChatFrameItems(board: board, session: session, state: state, frame: actions.frame)
                .modifier(ChatFrameTransform(viewport: state.viewport))
                .allowsHitTesting(false)
            if !state.tool.kind.drawsOnBoard { pressLayer }
            CanvasWhiteboardCreationLayer(
                board: board, tool: state.tool, viewportProject: state.project,
                unproject: state.unproject, surfaceScale: state.viewport.scale,
                place: actions.place)
            if case .marquee(let rect, _) = drag { marquee(rect) }
            if state.tool.kind == .select, state.editing == nil { resizeZones }
            if let item = editedItem { textEditor(item) }
        }
        // Exactly the size of the pane: a scaled child reports its own size.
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
                isEnabled: true,
                pan: { dx, dy in
                    ChatFrameSignpost.untilShown("PanePan")
                    state.pan(dx: -dx, dy: -dy)
                },
                zoom: { factor, point in
                    ChatFrameSignpost.untilShown("PaneZoom")
                    let start = state.viewport
                    state.zoom(toScale: start.scale * factor, from: start, anchor: point)
                },
                hidden: {})
        )
        .background(
            ChatFrameKeys(
                focus: keys, label: "Frame \(title)", canUndo: board.canUndo,
                canRedo: board.canRedo, hasKeys: { hasKeys = $0 }, perform: actions.perform)
        )
        .gesture(
            MagnifyGesture().onChanged { value in
                ChatFrameSignpost.untilShown("PaneZoom")
                let start = magnifyStart ?? state.viewport
                magnifyStart = start
                state.zoom(
                    toScale: start.scale * value.magnification, from: start,
                    anchor: value.startLocation)
            }.onEnded { _ in magnifyStart = nil }
        )
        // A press anywhere in the drawing gives it the keys.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).onChanged { value in
                if value.translation == .zero, state.editing == nil { keys.take() }
            }
        )
        .onChange(of: state.tool.kind) { _, _ in keys.takeBack() }
        .onChange(of: state.editing) { _, editing in if editing == nil { keys.takeBack() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Frame \(title)")
    }

    // MARK: Layers

    @ViewBuilder private var outline: some View {
        if let extent = state.extent {
            let scale = state.viewport.scale
            RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                .strokeBorder(
                    ChatFrameColors.line(theme.palette),
                    style: StrokeStyle(
                        lineWidth: 1.5 * scale, lineCap: .round, dash: [5 * scale, 4 * scale])
                )
                .frame(
                    width: max(1, (extent.width - 12) * scale),
                    height: max(1, (extent.height - 12) * scale)
                )
                .offset(
                    x: (extent.x + 6) * scale + state.viewport.x,
                    y: (extent.y + 6) * scale + state.viewport.y
                )
                .accessibilityHidden(true)
        }
    }

    private func marquee(_ rect: CGRect) -> some View {
        Rectangle()
            .fill(theme.palette.accent.opacity(0.08))
            .overlay { Rectangle().strokeBorder(theme.palette.accent.opacity(0.7)) }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: Select, move and pan

    private var pressLayer: some View {
        Color.clear
            .contentShape(.rect)
            .gesture(press)
            .pointerStyle(state.tool.kind == .hand ? .grabIdle : .default)
            .accessibilityHidden(true)
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged(dragChanged)
            .onEnded(dragEnded)
    }

    private func dragChanged(_ value: DragGesture.Value) {
        if state.tool.kind == .hand {
            guard case .pan(let start) = drag else {
                drag = .pan(state.viewport)
                return
            }
            state.pan(
                from: start, dx: Double(value.translation.width),
                dy: Double(value.translation.height))
            return
        }
        switch drag {
        case nil: drag = .press
        case .press:
            guard hypot(value.translation.width, value.translation.height) >= 3 else { return }
            startDrag(at: value.startLocation)
            dragChanged(value)
        case .move(let origins):
            let dx = Double(value.translation.width) / state.viewport.scale
            let dy = Double(value.translation.height) / state.viewport.scale
            board.showLiveRects(origins.mapValues { CanvasFrameLayout.moved($0, dx: dx, dy: dy) })
        case .marquee(_, let kept):
            let rect = CanvasMarquee.rect(from: value.startLocation, to: value.location)
            drag = .marquee(rect, kept: kept)
            let start = state.unproject(rect.origin)
            let end = state.unproject(CGPoint(x: rect.maxX, y: rect.maxY))
            let members = actions.scene?.items ?? []
            state.select(
                kept.union(
                    CanvasMarquee.cards(
                        in: CanvasMarquee.rect(from: start, to: end),
                        rects: members.map { ($0.id, $0.rect.cgRect) })))
        case .pan: break
        }
    }

    private func startDrag(at point: CGPoint) {
        guard let hit = hit(point) else {
            let adds = !NSEvent.modifierFlags.isDisjoint(with: [.shift, .command])
            drag = .marquee(CGRect(origin: point, size: .zero), kept: adds ? state.selection : [])
            return
        }
        if !state.selection.contains(hit) { state.select([hit]) }
        let moving = board.cardIDsMovingTogether(with: state.selection)
        board.beginGesture()
        drag = .move(
            Dictionary(
                uniqueKeysWithValues: board.cards.filter { moving.contains($0.id) }
                    .map { ($0.id, $0.rect) }))
    }

    private func dragEnded(_ value: DragGesture.Value) {
        defer { drag = nil }
        switch drag {
        case .move(let origins):
            // As on the board: the items land on the 8 pt grid, in one step.
            var rects = origins
            for (id, origin) in origins {
                var rect = board.liveGeometry.rect(for: id) ?? origin
                rect.x = (rect.x / 8).rounded() * 8
                rect.y = (rect.y / 8).rounded() * 8
                rects[id] = rect
            }
            actions.edit {
                board.commitLiveRects(rects)
                board.endGesture()
            }
        case nil, .press: if state.tool.kind == .select { click(value.startLocation) }
        case .marquee, .pan: break
        }
    }

    private func click(_ point: CGPoint) {
        let clicks = EventClickCount.current()
        let flags = NSEvent.modifierFlags
        guard let hit = hit(point) else {
            if flags.isDisjoint(with: [.shift, .command]) { state.select([]) }
            return
        }
        if !flags.isDisjoint(with: [.shift, .command]) {
            state.toggle(hit)
            return
        }
        state.select([hit])
        guard clicks >= 2, let card = board.cards.first(where: { $0.id == hit }) else { return }
        switch card.content {
        case .shape, .text: state.editing = hit
        case .serviceIcon:
            CanvasDiagramPanels.editLabel(card: card, board: board, session: session)
        case .stroke: break
        default: open(card)
        }
    }

    private func hit(_ point: CGPoint) -> CanvasCardID? {
        ChatFrameScene.hit(
            state.unproject(point), items: actions.scene?.items ?? [],
            tolerance: 6 / state.viewport.scale)
    }

    // MARK: Resize

    @ViewBuilder private var resizeZones: some View {
        if state.selection.count == 1,
            let card = board.cards.first(where: { state.selection.contains($0.id) }),
            !card.content.hasDerivedSize
        {
            let rect = board.shownRect(of: card.id) ?? card.rect
            CanvasResizeZones(
                size: rect.cgRect.size, scale: state.viewport.scale, showsHandles: true,
                changed: { edges, value in resize(card, edges, value) }, ended: { endResize(card) }
            )
            .offset(x: rect.x, y: rect.y)
            .modifier(ChatFrameTransform(viewport: state.viewport))
        }
    }

    private func resize(
        _ card: CanvasCard, _ edges: CanvasResizeEdges, _ value: DragGesture.Value
    ) {
        if resizeStart == nil {
            resizeStart = card.rect
            board.beginGesture()
        }
        guard let start = resizeStart else { return }
        let scale = state.viewport.scale
        let outcome = CanvasLayoutMath.resize(
            start, edges: edges, dx: Double(value.translation.width) / scale,
            dy: Double(value.translation.height) / scale, minimum: card.content.minimumSize,
            aspect: card.content.keepsAspect ? start.width / start.height : nil,
            allowsResistance: false)
        board.showLiveRects([card.id: outcome.rect])
    }

    private func endResize(_ card: CanvasCard) {
        guard resizeStart != nil else { return }
        resizeStart = nil
        actions.edit {
            if let rect = board.shownRect(of: card.id) { board.commitLiveRects([card.id: rect]) }
            board.endGesture()
        }
    }

    // MARK: Text

    private var editedItem: CanvasCard? {
        guard let id = state.editing else { return nil }
        return board.cards.first { $0.id == id }
    }

    @ViewBuilder private func textEditor(_ card: CanvasCard) -> some View {
        let scale = state.viewport.scale
        let origin = state.project(CGPoint(x: card.rect.x, y: card.rect.y))
        Group {
            if case .text(let text) = card.content {
                editor(
                    card, text: text.text, size: text.size.points,
                    color: text.ink.color(in: theme.palette),
                    limit: CanvasLimits.whiteboardTextBytes, label: "Text")
            } else if case .shape(let shape) = card.content {
                editor(
                    card, text: shape.label ?? "", size: 15, color: theme.palette.textPrimary,
                    limit: CanvasLimits.shapeLabelBytes, label: "Shape label")
            }
        }
        .frame(
            width: max(80, card.rect.width * scale), height: max(28, card.rect.height * scale)
        )
        .offset(x: origin.x, y: origin.y)
    }

    private func editor(
        _ card: CanvasCard, text: String, size: Double, color: Color, limit: Int, label: String
    ) -> some View {
        CanvasWhiteboardTextEditor(
            initialText: text, fontSize: CGFloat(size * state.viewport.scale),
            textColor: NSColor(color), byteLimit: limit, accessibilityLabel: label,
            onCommit: { actions.setText($0, of: card.id) }, onCancel: { state.editing = nil })
    }
}

/// Board points to the points of the pane.
private struct ChatFrameTransform: ViewModifier {
    let viewport: CanvasViewport

    func body(content: Content) -> some View {
        content
            .scaleEffect(viewport.scale, anchor: .topLeading)
            .offset(x: viewport.x, y: viewport.y)
    }
}

/// The dots of the surface: one picture with a constant distance that only
/// moves. The grid of the board draws again for each scroll step, and holds
/// about 90 MB of drawing buffers until some seconds after the scroll.
struct ChatFrameGrid: View {
    static let spacing = 22.0
    @Environment(\.rafuTheme) private var theme
    let viewport: CanvasViewport
    let size: CGSize

    var body: some View {
        ChatFrameDots()
            .fill(ChatFrameColors.line(theme.palette))
            .frame(
                width: size.width + 2 * Self.spacing, height: size.height + 2 * Self.spacing
            )
            .offset(x: Self.shift(viewport.x), y: Self.shift(viewport.y))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// From one distance before the edge to the edge.
    static func shift(_ value: Double) -> Double {
        let rest = value.truncatingRemainder(dividingBy: spacing)
        return (rest < 0 ? rest + spacing : rest) - spacing
    }
}

private nonisolated struct ChatFrameDots: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: 11.0, through: rect.width, by: 22) {
            for y in stride(from: 11.0, through: rect.height, by: 22) {
                path.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
            }
        }
        return path
    }
}

enum ChatFrameColors {
    /// The stronger hairline of the chat: the outline, the dots, a separator.
    static func line(_ palette: RafuThemePalette) -> Color {
        palette.borderSubtle.mix(with: palette.borderStrong, by: 0.3)
    }
}
