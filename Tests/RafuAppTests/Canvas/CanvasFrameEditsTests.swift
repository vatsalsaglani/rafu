import Foundation
import Testing

@testable import RafuApp

@Suite("Edits of a frame from the side panel")
@MainActor
struct CanvasFrameEditsTests {
    private func card(_ title: String, x: Double = 0, y: Double = 0) -> CanvasCard {
        CanvasCard(
            title: title, rect: CanvasRect(x: x, y: y, width: 200, height: 100),
            content: .note(snapshot: title))
    }

    /// A board with a selected note, a linked note and an empty frame.
    private func makeBoard() throws -> (
        board: CanvasBoardState, note: CanvasCard, frame: CanvasCardID
    ) {
        let note = card("Note", x: -900)
        let other = card("Other", x: -900, y: 300)
        var document = CanvasDocument(title: "Orb")
        document.cards = [note, other]
        document.connections = [CanvasConnection(from: note.id, to: other.id)]
        let board = CanvasBoardState(document: document)
        board.select([note.id])
        let frame = try board.createEmptyFrame(title: "Sketch", center: CGPoint(x: 500, y: 300))
        return (board, note, frame)
    }

    private func members(_ frame: CanvasCardID, in board: CanvasBoardState) -> [CanvasCardID]? {
        board.cards.first { $0.id == frame }?.content.diagramFrame?.memberIDs
    }

    /// Undo must restore `before` in one step, and Redo the state now.
    private func expectOneStep(_ board: CanvasBoardState, from before: [CanvasCard]) {
        let cards = board.cards
        let links = board.connections
        board.performUndo()
        #expect(board.cards == before)
        board.performRedo()
        #expect(board.cards == cards)
        #expect(board.connections == links)
    }

    @Test("An empty frame has its size and place, and is one step")
    func emptyFrame() throws {
        let (board, note, id) = try makeBoard()
        let frame = try #require(board.cards.first { $0.id == id })
        #expect(frame.rect == CanvasRect(x: 180, y: 100, width: 640, height: 400))
        #expect(frame.title == "Sketch")
        #expect(frame.content.diagramFrame == CanvasFrame(title: "Sketch"))
        #expect(board.cards.first?.id == id)
        #expect(board.selection == [note.id])
        let without = board.cards.filter { $0.id != id }
        expectOneStep(board, from: without)
        #expect(board.selection == [note.id])
        board.performUndo()
        #expect(!board.canUndo)
    }

    @Test(
        "A frame title is always one that the board can save",
        arguments: [
            ("  Orb\nsketch ", "Orb sketch"), (" \n", "Frame"),
            (String(repeating: "a", count: 200), String(repeating: "a", count: 120)),
            // A flag is one character with two scalars.
            (String(repeating: "🇮🇳", count: 90), String(repeating: "🇮🇳", count: 60)),
        ])
    func frameTitle(title: String, expected: String) throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb"))
        let id = try board.createEmptyFrame(title: title, center: .zero)
        #expect(board.cards.first { $0.id == id }?.title == expected)
    }

    @Test("Cards, links and members go into a frame in one step")
    func append() throws {
        let (board, note, frame) = try makeBoard()
        let first = card("First", x: 400, y: 300)
        try board.appendToFrame(frame, cards: [first])
        let before = board.cards
        let second = card("Second", x: 700, y: 300)
        let third = card("Third", x: 700, y: 500)
        let links = [
            CanvasConnection(from: first.id, to: second.id),
            CanvasConnection(from: second.id, to: third.id),
        ]
        try board.appendToFrame(frame, cards: [second, third], connections: links)
        #expect(members(frame, in: board) == [first.id, second.id, third.id])
        #expect(board.cards.suffix(2) == [second, third])
        #expect(board.connections.suffix(2) == links)
        // The cards that were there are the same, also the member.
        for card in before where card.id != frame { #expect(board.cards.contains(card)) }
        #expect(board.selection == [note.id])
        expectOneStep(board, from: before)
        #expect(board.selection == [note.id])
    }

    @Test("Only a frame takes cards")
    func notAFrame() throws {
        let (board, note, _) = try makeBoard()
        let before = board.cards
        for id in [note.id, CanvasCardID()] {
            #expect(throws: CanvasFrameEditError.notAFrame) {
                try board.appendToFrame(id, cards: [card("New")])
            }
        }
        #expect(board.cards == before)
    }

    @Test("Removed strokes do not fill the member list of a frame")
    func manyRemoved() throws {
        let (board, _, frame) = try makeBoard()
        for _ in 0...CanvasLimits.cards {
            let stroke = card("Stroke", x: 400, y: 300)
            try board.appendToFrame(frame, cards: [stroke])
            try board.removeFromBoard([stroke.id])
        }
        let last = card("Last", x: 400, y: 300)
        try board.appendToFrame(frame, cards: [last])
        #expect(members(frame, in: board) == [last.id])
    }

    @Test("Remove takes the cards and their links, and no selected card of the board")
    func remove() throws {
        let (board, note, frame) = try makeBoard()
        let first = card("First", x: 400, y: 300)
        let second = card("Second", x: 700, y: 300)
        let link = CanvasConnection(from: first.id, to: second.id)
        try board.appendToFrame(frame, cards: [first, second], connections: [link])
        let before = board.cards
        let links = board.connections
        try board.removeFromBoard([first.id])
        #expect(!board.cards.contains { $0.id == first.id })
        #expect(board.cards.contains(second))
        #expect(board.connections == links.filter { $0.id != link.id })
        #expect(board.selection == [note.id])
        expectOneStep(board, from: before)
        board.performUndo()
        #expect(board.connections == links)
    }

    @Test("A removed card is no longer selected or focused on the board")
    func removeFocused() throws {
        let (board, note, _) = try makeBoard()
        board.focus(note.id)
        try board.removeFromBoard([note.id])
        #expect(board.selection.isEmpty)
        #expect(board.focusedCardID == nil)
        #expect(!board.contentIsActive)
        #expect(board.connections.isEmpty)
    }

    @Test("A full board refuses new items, with a text for the user")
    func capacity() throws {
        let (board, _, frame) = try makeBoard()
        let room = CanvasLimits.cards - board.cards.count
        try board.appendToFrame(frame, cards: (0..<room).map { card("\($0)", x: 400, y: 300) })
        #expect(board.cards.count == 100)
        let before = board.cards
        #expect(throws: CanvasFrameEditError.boardFull) {
            try board.appendToFrame(frame, cards: [card("One too many")])
        }
        #expect(throws: CanvasFrameEditError.boardFull) {
            try board.createEmptyFrame(title: "One too many", center: .zero)
        }
        #expect(board.cards == before)
        #expect(
            CanvasFrameEditError.boardFull.localizedDescription
                == "This Ensemble is full (100 items).")
    }

    @Test("A board with all its links refuses more of them")
    func linkCapacity() throws {
        let (board, note, frame) = try makeBoard()
        let new = card("New", x: 400, y: 300)
        let links = (0..<CanvasLimits.connections).map { _ in
            CanvasConnection(from: new.id, to: note.id)
        }
        #expect(throws: CanvasFrameEditError.linksFull) {
            try board.appendToFrame(frame, cards: [new], connections: links)
        }
        #expect(!board.cards.contains(new))
    }
}
