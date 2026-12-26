import CoreGraphics
import Foundation

/// Why an edit of a frame did not occur. The text is for the user.
nonisolated enum CanvasFrameEditError: Error, LocalizedError, Equatable, Sendable {
    case notAFrame
    case boardFull
    case linksFull

    var errorDescription: String? {
        switch self {
        case .notAFrame: "The frame is not in this Ensemble."
        case .boardFull: "This Ensemble is full (\(CanvasLimits.cards) items)."
        case .linksFull: "This Ensemble has the maximum of \(CanvasLimits.connections) links."
        }
    }
}

/// Edits of a frame from the side panel of the chat and from an agent. Each
/// one is one undo step, and none of them selects a card on the board.
extension CanvasBoardState {
    nonisolated static let emptyFrameSize = CGSize(width: 640, height: 400)

    /// Adds a frame with no members, centred on `center` (board points) and
    /// behind the other cards. It keeps its size until it has a member.
    @discardableResult
    func createEmptyFrame(title: String, center: CGPoint) throws -> CanvasCardID {
        guard cards.count < CanvasLimits.cards else { throw CanvasFrameEditError.boardFull }
        let name = Self.frameTitle(title)
        let size = Self.emptyFrameSize
        let rect = CanvasRect(
            x: CanvasFrameLayout.clampCoordinate((center.x - size.width / 2).rounded()),
            y: CanvasFrameLayout.clampCoordinate((center.y - size.height / 2).rounded()),
            width: size.width, height: size.height)
        let card = CanvasCard(title: name, rect: rect, content: .frame(CanvasFrame(title: name)))
        try edit { $0.cards.insert(card, at: 0) }
        return card.id
    }

    /// Adds new cards to the board and to the frame, in front of the cards
    /// that are there. `connections` can join them to cards on the board.
    func appendToFrame(
        _ frameID: CanvasCardID, cards newCards: [CanvasCard],
        connections newConnections: [CanvasConnection] = []
    ) throws {
        guard var frame = cards.first(where: { $0.id == frameID })?.content.diagramFrame else {
            throw CanvasFrameEditError.notAFrame
        }
        guard cards.count + newCards.count <= CanvasLimits.cards else {
            throw CanvasFrameEditError.boardFull
        }
        guard connections.count + newConnections.count <= CanvasLimits.connections else {
            throw CanvasFrameEditError.linksFull
        }
        // A removed card stays in the list of its frame. The list has a limit,
        // and a drawing with many removed strokes would reach it.
        let present = Set(cards.map(\.id))
        frame.memberIDs = frame.memberIDs.filter(present.contains) + newCards.map(\.id)
        try edit { value in
            guard let index = value.cards.firstIndex(where: { $0.id == frameID }) else { return }
            value.cards[index].content = .frame(frame)
            value.cards += newCards
            value.connections += newConnections
        }
    }

    /// Removes these cards and their links, whatever the board has selected.
    /// It does not stop the process of a terminal: remove a terminal card
    /// through `WorkspaceSession`.
    func removeFromBoard(_ ids: Set<CanvasCardID>) throws {
        try edit { value in
            value.cards.removeAll { ids.contains($0.id) }
            value.connections.removeAll { ids.contains($0.from) || ids.contains($0.to) }
        }
        if let focusedCardID, ids.contains(focusedCardID) { backToBoard() }
        // No card stays selected after it is gone; the others stay selected.
        if !selection.isDisjoint(with: ids) { selection.subtract(ids) }
    }

    /// A title that the board can save: one line, 120 Unicode scalars.
    private static func frameTitle(_ title: String) -> String {
        let line = title.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(
            String.UnicodeScalarView(line.unicodeScalars.prefix(CanvasDiagramLimits.textScalars)))
        return name.isEmpty ? "Frame" : name
    }
}
