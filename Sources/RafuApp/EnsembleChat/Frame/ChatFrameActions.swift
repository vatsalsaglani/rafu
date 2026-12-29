import CoreGraphics
import Foundation
import OSLog
import QuartzCore

/// The edits of the frame surface. Each one is one undo step of the board, and
/// none of them changes what the board has selected.
@MainActor
struct ChatFrameActions {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let state: ChatFrameSurfaceState
    let frame: CanvasCardID

    var scene: ChatFrameScene? {
        ChatFrameScene(frame: frame, cards: board.cards, connections: board.connections)
    }

    /// Runs an edit. The drawing area takes a larger frame at once, so the
    /// view does not move below the pointer.
    @discardableResult
    func edit(_ operation: () throws -> Void) -> Bool {
        do {
            try operation()
        } catch {
            board.showNotice(error.localizedDescription)
            return false
        }
        follow()
        return true
    }

    private func follow() {
        guard let scene else { return }
        state.follow(frame: scene.bounds, content: scene.content, byUser: true)
    }

    // MARK: Add

    func place(_ card: CanvasCard) {
        ChatFrameSignpost.untilShown("PaneStrokeCommit")
        if edit({ try board.appendToFrame(frame, cards: [card]) }) { state.select([card.id]) }
    }

    func place(_ icon: CanvasServiceIcon) {
        edit {
            let card = try CanvasBoardState.serviceIconCard(icon, center: state.center)
            try add(card)
        }
    }

    func chooseImage() {
        session.chooseCanvasFile(board.id, imageOnly: true) { title, content in
            try add(
                CanvasCard(
                    title: title,
                    rect: CanvasBoardDropGeometry.defaultRect(
                        for: content, centeredAt: state.center), content: content))
            follow()
        }
    }

    func showIconLibrary() {
        let title = board.cards.first { $0.id == frame }?.title ?? "Frame"
        CanvasDiagramPanels.showLibrary(
            board: board, session: session,
            place: CanvasIconLibraryPlace(title: title) { place($0) })
    }

    /// A second item in the same place goes 24 pt down and right.
    private func add(_ card: CanvasCard) throws {
        var card = card
        while board.cards.contains(where: {
            abs($0.rect.x - card.rect.x) < 1 && abs($0.rect.y - card.rect.y) < 1
        }) {
            card.rect.x += 24
            card.rect.y += 24
        }
        try board.appendToFrame(frame, cards: [card])
        state.select([card.id])
    }

    // MARK: Change

    /// Only the items of this frame, with the normal question of the board for
    /// a terminal and for a note with text.
    func delete(_ ids: Set<CanvasCardID>) {
        session.closeCanvasCards(ids, on: board)
        follow()
    }

    func move(_ ids: Set<CanvasCardID>, dx: Double, dy: Double) {
        let moving = board.cardIDsMovingTogether(with: ids)
        guard !moving.isEmpty else { return }
        edit {
            try board.edit { value in
                for index in value.cards.indices where moving.contains(value.cards[index].id) {
                    value.cards[index].rect = CanvasFrameLayout.moved(
                        value.cards[index].rect, dx: dx, dy: dy)
                }
            }
        }
    }

    /// The new text of a shape or a text item. An empty text keeps the old one.
    func setText(_ text: String, of id: CanvasCardID) {
        state.editing = nil
        guard let card = board.cards.first(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch card.content {
        case .shape(var shape):
            shape.label = trimmed.isEmpty ? nil : trimmed
            CanvasWhiteboardEdit.replace(id, in: board, with: .shape(shape))
        case .text(var value) where !trimmed.isEmpty:
            value.text = text
            CanvasWhiteboardEdit.replace(
                id, in: board, with: .text(value),
                title: CanvasWhiteboardEdit.title(from: text, fallback: "Text"))
        default: break
        }
    }

    func rename(_ draft: String) {
        guard let card = board.cards.first(where: { $0.id == frame }),
            let name = CanvasInlineRename.committedTitle(draft: draft, current: card.title)
        else { return }
        edit {
            try board.edit { value in
                guard let index = value.cards.firstIndex(where: { $0.id == frame }) else { return }
                value.cards[index].title = name
            }
        }
    }

    // MARK: Tools and keys

    func choose(_ kind: CanvasWhiteboardToolKind) {
        if kind == .image {
            state.tool.kind = .select
            chooseImage()
        } else {
            state.tool.kind = kind
            if kind != .select { state.select([]) }
        }
    }

    func perform(_ key: ChatFrameKey) {
        switch key {
        case .tool(let kind): choose(kind)
        case .icons: showIconLibrary()
        case .escape:
            if state.tool.kind != .select {
                state.tool.kind = .select
            } else {
                state.select([])
            }
        case .delete: delete(state.selection)
        case .move(let dx, let dy): move(state.selection, dx: dx, dy: dy)
        case .selectAll:
            state.select(ChatFrameScene.members(of: frame, in: board.cards) ?? [])
        case .undo: history { board.performUndo() }
        case .redo: history { board.performRedo() }
        case .fit: state.fit()
        case .zoomIn: state.zoom(by: ChatZoomControls.step)
        case .zoomOut: state.zoom(by: 1 / ChatZoomControls.step)
        case .boardOnly: break
        }
    }

    private func history(_ step: () -> Void) {
        step()
        state.select(
            state.selection.intersection(ChatFrameScene.members(of: frame, in: board.cards) ?? []))
        follow()
    }
}

extension CanvasBoardState {
    static let newDiagramSource = "flowchart LR\n  A[Start] --> B[End]"

    /// The `+` of the side panel: an empty frame on a free place, as near to
    /// the middle of the visible board as possible.
    func addFrameForPanel() throws -> CanvasCardID {
        try createEmptyFrame(
            title: "Untitled frame",
            center: ChatFramePlacement.center(
                for: Self.emptyFrameSize, near: visibleCenter, cards: cards))
    }

    /// The `+` of the side panel: a small Mermaid diagram on a free place.
    func addDiagramForPanel() throws -> CanvasCardID {
        guard cards.count < CanvasLimits.cards else { throw CanvasFrameEditError.boardFull }
        let size = CGSize(width: 420, height: 300)
        let center = ChatFramePlacement.center(for: size, near: visibleCenter, cards: cards)
        let card = CanvasCard(
            title: "Untitled diagram",
            rect: CanvasWhiteboardGeometry.clamped(
                x: Double(center.x) - 210, y: Double(center.y) - 150, width: 420, height: 300),
            content: .mermaid(source: Self.newDiagramSource))
        try edit { $0.cards.append(card) }
        return card.id
    }
}

/// Instruments evidence for the surface: subsystem `dev.vatsalsaglani.rafu`,
/// category `ChatFrame`. From the change to the end of the Core Animation
/// transaction that shows it. It has no titles and no text.
enum ChatFrameSignpost {
    private static let signposter = OSSignposter(
        subsystem: InteractionSignpost.subsystem, category: "ChatFrame")

    static func untilShown(_ name: StaticString) {
        guard signposter.isEnabled else { return }
        let state = signposter.beginInterval(name)
        CATransaction.setCompletionBlock { signposter.endInterval(name, state) }
    }
}
