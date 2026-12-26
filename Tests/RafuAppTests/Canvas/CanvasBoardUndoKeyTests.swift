import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// Undo and Redo with the keyboard on the real board view. With Shift the key
/// event has the character "Z", and a handler for "z" alone does not get it.
@Suite("Undo and Redo keys of the board", .serialized)
@MainActor
struct CanvasBoardUndoKeyTests {
    @Test("Command-Z takes back an edit and Shift-Command-Z brings it back")
    func undoAndRedo() async throws {
        let mounted = MountedFieldBoard(.init(), [])
        defer { mounted.close() }
        let board = mounted.board
        #expect(await mounted.settle { board.visibleSize.width > 0 })
        try board.add(title: "One", content: .shape(CanvasShape(kind: .rectangle)))
        mounted.field.returnToBoard()
        await mounted.rest()

        mounted.pressInWindow("z", code: 6, .command)
        #expect(board.cards.isEmpty)
        mounted.pressInWindow("Z", code: 6, [.command, .shift])
        #expect(board.cards.count == 1)
        // Caps Lock gives the capital letter too.
        mounted.pressInWindow("Z", code: 6, [.command, .capsLock])
        #expect(board.cards.isEmpty)
    }
}
