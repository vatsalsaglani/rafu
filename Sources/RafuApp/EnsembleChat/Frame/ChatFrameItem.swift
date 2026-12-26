import SwiftUI

/// The members of the frame and their links, in board points. The surface
/// moves and scales this view as one, so a scroll draws no item again. It
/// takes no clicks: `ChatFrameSurface` has one gesture for all items.
struct ChatFrameItems: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    let state: ChatFrameSurfaceState
    let frame: CanvasCardID

    var body: some View {
        if let scene = ChatFrameScene(
            frame: frame, cards: board.cards, connections: board.connections,
            live: board.liveGeometry.rects)
        {
            ZStack(alignment: .topLeading) {
                ForEach(scene.links) { link in
                    CanvasEdgeCurveShape(curve: link.curve)
                        .stroke(
                            color(link),
                            style: StrokeStyle(
                                lineWidth: 1.5, lineCap: .round,
                                dash: link.isMessageLink ? [] : [5, 4]))
                }
                .accessibilityHidden(true)
                ForEach(scene.items) { item in
                    ChatFrameItem(
                        item: item, isSelected: state.selection.contains(item.id),
                        isEditing: state.editing == item.id, board: board, session: session,
                        actions: ChatFrameActions(
                            board: board, session: session, state: state, frame: frame))
                }
                ForEach(scene.links) { link in
                    CanvasDiagramArrowhead(curve: link.curve).fill(color(link))
                    if let label = link.label {
                        CanvasDiagramEdgeLabel(
                            text: label, maximumWidth: link.labelPlacement.maximumWidth
                        )
                        .position(link.labelPlacement.center)
                    }
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Items")
            .accessibilityRotor("Frame Items", entries: scene.items, entryLabel: \.label)
        }
    }

    private func color(_ link: ChatFrameScene.Link) -> Color {
        link.isMessageLink ? theme.palette.textPrimary : theme.palette.textSecondary
    }
}

/// One item: its face, its place and its selection outline.
private struct ChatFrameItem: View {
    @Environment(\.rafuTheme) private var theme
    let item: ChatFrameScene.Item
    let isSelected: Bool
    let isEditing: Bool
    let board: CanvasBoardState
    let session: WorkspaceSession
    let actions: ChatFrameActions

    var body: some View {
        ChatFrameItemFace(card: shown, board: board, session: session)
            .equatable()
            .overlay { if isSelected { outline } }
            .frame(width: item.rect.width, height: item.rect.height)
            .offset(x: item.rect.x, y: item.rect.y)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.label)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "Select") { actions.state.select([item.id]) }
            .accessibilityAction(named: "Delete") { actions.delete([item.id]) }
            .accessibilityIdentifier(item.id.rawValue.uuidString)
    }

    /// The text field takes the place of the old text.
    private var shown: CanvasCard {
        guard isEditing else { return item.card }
        var card = item.card
        switch card.content {
        case .shape(var shape):
            shape.label = nil
            card.content = .shape(shape)
        case .text(var text):
            text.text = ""
            card.content = .text(text)
        default: break
        }
        return card
    }

    @ViewBuilder private var outline: some View {
        let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [4, 3])
        switch item.card.content {
        case .shape(let shape):
            CanvasShapeOutline(kind: shape.kind).strokeBorder(theme.palette.accent, style: style)
        case .stroke(let stroke):
            CanvasStrokePath(stroke: stroke).stroke(theme.palette.accent, style: style)
        default:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.palette.accent, style: style)
        }
    }
}

/// The picture of one item. It is equal while its card is equal, so a move of
/// one item draws no other item, and no item draws again for a new viewport.
struct ChatFrameItemFace: View, Equatable {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card.id == rhs.card.id && lhs.card.title == rhs.card.title
            && lhs.card.content == rhs.card.content && lhs.card.rect.width == rhs.card.rect.width
            && lhs.card.rect.height == rhs.card.rect.height
    }

    var body: some View {
        face
            // The drawing has the scale of the surface, not the text size of
            // the interface.
            .rafuTypeScope(1)
            .environment(\.rafuWindowSurface, .solid)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var face: some View {
        switch card.content {
        case .image(let path):
            CanvasDiagramStaticChrome(card: card) {
                CanvasImageContent(path: path, session: session, pixels: 640).padding(8)
            }
        case .mermaid:
            CanvasDiagramStaticChrome(card: card) { CanvasMermaidCard(card: card, board: board) }
        default:
            CanvasDiagramStaticCard(
                card: card, board: board, rootURL: session.rootURL ?? URL(filePath: "/"))
        }
    }
}
