import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Replies on the board: the sizes")
struct CanvasReplyLayoutTests {
    private static let field = 104.0

    private func groups(_ kinds: [CanvasReplyGroup.Kind]) -> [CanvasReplyGroup] {
        kinds.map { CanvasReplyGroup(id: .init(card: CanvasCardID(), kind: $0)) }
    }

    @Test("The stack has the width of the field, and less on a small board")
    func width() {
        #expect(CanvasReplyLayout.width(boardWidth: 1_200, showsField: true) == 600)
        #expect(CanvasReplyLayout.width(boardWidth: 1_200, showsField: false) == 440)
        #expect(CanvasReplyLayout.width(boardWidth: 1_200, showsField: true, scale: 1.5) == 900)
        #expect(CanvasReplyLayout.width(boardWidth: 500, showsField: true) == 460)
        #expect(CanvasReplyLayout.width(boardWidth: 400, showsField: false) == 360)
        #expect(CanvasReplyLayout.width(boardWidth: 10, showsField: true) == 0)
    }

    @Test("The text of the sheet takes 44% of the board, and at most 400 points")
    func bodyLimit() {
        #expect(CanvasReplyLayout.bodyLimit(boardHeight: 600) == 264)
        #expect(CanvasReplyLayout.bodyLimit(boardHeight: 2_000) == 400)
        #expect(CanvasReplyLayout.bodyLimit(boardHeight: 0) == 0)
    }

    @Test("At most four agents, and the oldest slips fold")
    func fourAgents() {
        let groups = groups(Array(repeating: .reply, count: 7))
        let closed = CanvasReplyLayout.arrange(
            groups, open: nil, boardHeight: 900, fieldHeight: Self.field)
        #expect(closed.shown == groups.suffix(4).map(\.id))
        #expect(closed.foldedCount == 3)
        #expect(closed.height == 5 * 38)

        let open = CanvasReplyLayout.arrange(
            groups, open: groups[0].id, boardHeight: 900, fieldHeight: Self.field)
        #expect(open.shown == [groups[0].id] + groups.suffix(3).map(\.id))
        #expect(open.foldedCount == 3)
    }

    @Test("A question and a problem never fold")
    func questionsStay() {
        let groups = groups([.reply, .question, .problem, .question, .reply, .reply])
        let small = CanvasReplyLayout.arrange(
            groups, open: groups[0].id, boardHeight: 420, fieldHeight: Self.field)
        #expect(small.shown == groups.prefix(4).map(\.id))
        #expect(small.foldedCount == 2)
        let tiny = CanvasReplyLayout.arrange(
            groups, open: nil, boardHeight: 120, fieldHeight: Self.field)
        #expect(tiny.shown == [1, 2, 3, 5].map { groups[$0].id })
    }

    @Test("The stack stays in the smallest window, also with large text", arguments: [1.0, 1.35])
    func smallWindow(scale: Double) {
        // A window of 900 x 600: the board is lower than the window.
        let height = 540.0
        let groups = groups(Array(repeating: .reply, count: 8))
        let result = CanvasReplyLayout.arrange(
            groups, open: groups[0].id, boardHeight: height, fieldHeight: Self.field,
            scale: scale)
        #expect(result.shown.contains(groups[0].id))
        #expect(result.shown.count + result.foldedCount == 8)
        #expect(result.height + Self.field + CanvasReplyLayout.topMargin <= height)
    }

    @Test("A question and a problem take more room than a slip")
    func requestHeights() {
        func height(_ kind: CanvasReplyGroup.Kind) -> Double {
            CanvasReplyLayout.arrange(
                groups([kind]), open: nil, boardHeight: 900, fieldHeight: Self.field
            ).height
        }
        #expect(height(.reply) == 38)
        #expect(height(.question) == 70)
        #expect(height(.problem) == 102)
        #expect(CanvasReplyQuestion.columns(width: 600, scale: 1) == 39)
        #expect(CanvasReplyQuestion.columns(width: 300, scale: 1) == 0)
    }

    @Test("The messages between agents fold before a reply does")
    func pairsFoldFirst() {
        let pairs = (0..<2).map { _ in CanvasReplyPairs.id(CanvasCardID(), CanvasCardID()) }
        let replies = groups([.reply, .reply, .reply])
        func arrange(_ boardHeight: Double, open: CanvasReplyGroup.ID? = nil, waiting: Int = 0)
            -> CanvasReplyLayout.Arrangement
        {
            CanvasReplyLayout.arrange(
                replies, pairs: pairs, waitingPairs: waiting, open: open, boardHeight: boardHeight,
                fieldHeight: 78)
        }
        #expect(arrange(700).pairs == pairs && !arrange(700).folds)
        #expect(arrange(700, waiting: 1).foldedPairs == 1)
        // Three replies and the "+ 2 more" slip.
        let small = arrange(78 + 14 + 4 * 38)
        #expect(small.pairs.isEmpty && small.foldedPairs == 2)
        #expect(small.shown.count == 3 && small.foldedCount == 0)
        #expect(CanvasReplyStack.foldedTitle(small) == "+ 2 more")
        #expect(arrange(200, open: pairs[0]).pairs == [pairs[0]], "The open one stays")
    }

    @Test("Nothing gives nothing")
    func empty() {
        let result = CanvasReplyLayout.arrange(
            [], open: nil, boardHeight: 600, fieldHeight: Self.field)
        #expect(result.shown.isEmpty && !result.folds && result.height == 0)
    }

    @Test("The list of the folded slips has room for two rows, and at most for eight")
    func list() {
        let groups = groups(Array(repeating: .reply, count: 20))
        func limit(_ boardHeight: Double, _ scale: Double = 1) -> Double {
            CanvasReplyLayout.arrange(
                groups, open: groups[0].id, boardHeight: boardHeight, fieldHeight: Self.field,
                scale: scale
            ).listLimit
        }
        #expect(limit(2_000) == 240)
        #expect(limit(300) == 75)
        #expect(limit(300, 1.5) == 112.5)
    }
}
