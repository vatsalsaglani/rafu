import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Shift-drag on the board: what the marquee selects, and that the selection
/// acts as one (move, Delete, undo).
@Suite("Canvas marquee selection")
@MainActor
struct CanvasMarqueeTests {
    // MARK: Pure rules

    @Test("The marquee is the same rect in every drag direction")
    func marqueeRect() {
        let expected = CGRect(x: 10, y: 20, width: 30, height: 40)
        let a = CGPoint(x: 10, y: 20)
        let b = CGPoint(x: 40, y: 60)
        #expect(CanvasMarquee.rect(from: a, to: b) == expected)
        #expect(CanvasMarquee.rect(from: b, to: a) == expected)
    }

    @Test("A marquee selects each card it touches, also with no height")
    func touchedCards() {
        let near = CanvasCardID()
        let far = CanvasCardID()
        let rects = [
            (id: near, rect: CGRect(x: 100, y: 0, width: 100, height: 100)),
            (id: far, rect: CGRect(x: 400, y: 0, width: 100, height: 100)),
        ]
        #expect(
            CanvasMarquee.cards(in: CGRect(x: 0, y: 50, width: 120, height: 10), rects: rects)
                == [near])
        #expect(
            CanvasMarquee.cards(in: CGRect(x: 0, y: 50, width: 450, height: 0), rects: rects)
                == [near, far])
        #expect(
            CanvasMarquee.cards(in: CGRect(x: 0, y: 0, width: 99, height: 99), rects: rects)
                .isEmpty)
    }

    @Test("A marquee selects a link only where the link is visible")
    func touchedLinks() {
        let curve = CanvasEdgeCurve(
            start: CGPoint(x: 0, y: 50), control1: CGPoint(x: 100, y: 50),
            control2: CGPoint(x: 200, y: 50), end: CGPoint(x: 300, y: 50))
        let id = UUID()
        let over = CGRect(x: 100, y: 0, width: 100, height: 100)
        let crossing = CGRect(x: 140, y: 40, width: 20, height: 20)
        let open = CanvasMarquee.LinkPath(id: id, curve: curve, covers: [])
        #expect(CanvasMarquee.links(in: crossing, paths: [open]) == [id])
        #expect(
            CanvasMarquee.links(
                in: CGRect(x: 140, y: 60, width: 20, height: 20), paths: [open]
            ).isEmpty)
        // A card draws over the middle of the link.
        let covered = CanvasMarquee.LinkPath(id: id, curve: curve, covers: [over])
        #expect(CanvasMarquee.links(in: crossing, paths: [covered]).isEmpty)
        #expect(
            CanvasMarquee.links(
                in: CGRect(x: 20, y: 40, width: 20, height: 20), paths: [covered]) == [id])
    }

    // MARK: Selection on a board

    @Test("The marquee selects cards and links live, and reads the links once per board change")
    func liveSelection() throws {
        let (board, cards) = try makeBoard()
        let link = try #require(board.connections.last)
        var reads = 0
        // The link runs from (640, 120) to (800, 120).
        let curves = {
            reads += 1
            return [(id: link.id, curve: Self.line(from: 640, to: 800, y: 120))]
        }
        var drag = CanvasMarqueeDrag(start: CGPoint(x: 380, y: 10))
        _ = drag.update(to: CGPoint(x: 390, y: 20), on: board, curves: curves)
        #expect(board.selection.isEmpty && board.selectedLinkIDs.isEmpty)
        let marquee = drag.update(to: CGPoint(x: 700, y: 150), on: board, curves: curves)
        #expect(marquee == CGRect(x: 380, y: 10, width: 320, height: 140))
        #expect(board.selection == [cards[1].id])
        #expect(board.selectedLinkIDs == [link.id])
        // A smaller marquee gives the items back.
        _ = drag.update(to: CGPoint(x: 390, y: 20), on: board, curves: curves)
        #expect(board.selection.isEmpty && board.selectedLinkIDs.isEmpty)
        #expect(reads == 1)
        board.setViewport(.init(scale: 1, x: 10, y: 0))
        _ = drag.update(to: CGPoint(x: 700, y: 150), on: board, curves: curves)
        #expect(reads == 2)
    }

    @Test("Delete after a marquee removes its cards and links in one undo step")
    func deleteAfterMarquee() async throws {
        let (session, board, scratch) = try await fixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cards = try fill(board)
        let loose = try #require(board.connections.last)
        board.selectByMarquee(cards: [cards[0].id], links: [loose.id])
        #expect(!board.deleteSelectedConnectionIfAny())
        #expect(session.canCloseSelectedCanvasNodes)
        session.closeSelectedCanvasNodes()
        #expect(session.pendingCanvasRemoval == nil)
        #expect(board.cards.map(\.id) == [cards[1].id, cards[2].id])
        #expect(board.connections.isEmpty)
        #expect(!session.canCloseSelectedCanvasNodes)
        board.performUndo()
        #expect(board.cards.map(\.id) == cards.map(\.id))
        #expect(board.connections.count == 2)
        #expect(await session.canvas.flushAll())
    }

    @Test("Delete after a marquee over a link alone removes only the link")
    func deleteLinkAlone() async throws {
        let (session, board, scratch) = try await fixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cards = try fill(board)
        let link = try #require(board.connections.last)
        board.selectByMarquee(cards: [], links: [link.id])
        session.closeSelectedCanvasNodes()
        #expect(board.cards.count == cards.count)
        #expect(board.connections.count == 1)
        #expect(await session.canvas.flushAll())
    }

    @Test("A marquee with a terminal in it asks before anything is removed")
    func terminalStillAsks() async throws {
        let (session, board, scratch) = try await fixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cards = try fill(board)
        session.addCanvasStoppedTerminal(board.id)
        let link = try #require(board.connections.last)
        board.selectByMarquee(cards: Set(board.cards.map(\.id)), links: [link.id])
        session.closeSelectedCanvasNodes()
        #expect(session.pendingCanvasRemoval == board.id)
        #expect(board.cards.count == cards.count + 1)
        #expect(board.connections.count == 2)
        session.removeCanvasCards(board.id)
        #expect(board.cards.isEmpty && board.connections.isEmpty)
        #expect(await session.canvas.flushAll())
    }

    @Test("The answer removes the items of the question, not what an agent selected since")
    func answerActsOnTheQuestion() async throws {
        let (session, board, scratch) = try await fixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cards = try fill(board)
        let link = try #require(board.connections.last)
        board.selectByMarquee(cards: [cards[0].id], links: [link.id])
        session.requestCanvasCardRemoval(board.id)
        board.select([cards[1].id])
        #expect(board.removalCards == [cards[0].id])
        board.restoreSelectionForRemoval()
        #expect(board.selection == [cards[0].id] && board.selectedLinkIDs == [link.id])
        session.removeCanvasCards(board.id)
        #expect(board.cards.map(\.id) == [cards[1].id, cards[2].id])
        #expect(await session.canvas.flushAll())
    }

    @Test("A selection an agent makes drops the user's links, so Delete never removes them")
    func agentSelectionDropsLinks() async throws {
        let (session, board, scratch) = try await fixture()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let cards = try fill(board)
        let link = try #require(board.connections.last)
        // Every agent tool selects through `select`. The same cards again, or
        // other cards: the links go in both cases.
        board.selectByMarquee(cards: [cards[0].id], links: [link.id])
        board.select([cards[0].id])
        #expect(board.selectedLinkIDs.isEmpty)
        board.selectByMarquee(cards: [], links: [link.id])
        board.select([cards[0].id])
        #expect(board.selectedLinkIDs.isEmpty)
        session.closeSelectedCanvasNodes()
        #expect(board.cards.map(\.id) == [cards[1].id, cards[2].id])
        #expect(board.connections.map(\.id) == [link.id])
        // A clicked link is dropped the same way.
        board.selectConnection(link.id)
        board.select([cards[1].id])
        #expect(!board.deleteSelectedConnectionIfAny())
        #expect(board.connections.map(\.id) == [link.id])
        #expect(await session.canvas.flushAll())
    }

    @Test("A click on a link, Escape and undo end the marquee's link selection")
    func otherPathsEndIt() throws {
        let (board, _) = try makeBoard()
        let first = try #require(board.connections.first)
        let last = try #require(board.connections.last)
        board.selectByMarquee(cards: [], links: [last.id])
        board.selectConnection(first.id)
        #expect(board.selectedLinkIDs == [first.id])
        board.selectByMarquee(cards: [], links: [last.id])
        #expect(board.selectedConnectionID == nil)
        board.selection = []
        #expect(board.selectedLinkIDs.isEmpty)
        board.selectByMarquee(cards: [], links: [last.id])
        board.performUndo()
        #expect(board.selectedLinkIDs.isEmpty)
    }

    // MARK: Source contract

    @Test(
        "A plain drag pans, Shift-drag selects and takes the keys, and the marquee has its own view"
    )
    func gestureContract() throws {
        let source = try String(
            contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../../../Sources/RafuApp/Canvas/Views/WorkspaceCanvasView.swift")
                .standardizedFileURL, encoding: .utf8)
        #expect(source.contains("contains(.shift) && !panOverridesCards {\n"))
        #expect(!source.contains("interaction.marquee {"))
        let begin = try #require(source.range(of: "private func beginMarquee("))
        let body = source[begin.upperBound...].prefix(400)
        #expect(body.contains("board.backToBoard()"))
        #expect(body.contains("boardHasKeyboardFocus = true"))
    }

    // MARK: Fixtures

    private static func line(from x0: Double, to x1: Double, y: Double) -> CanvasEdgeCurve {
        CanvasEdgeCurve(
            start: CGPoint(x: x0, y: y), control1: CGPoint(x: x0 + 40, y: y),
            control2: CGPoint(x: x1 - 40, y: y), end: CGPoint(x: x1, y: y))
    }

    /// Three empty notes in a row, linked 0-1 and 1-2.
    private static var row: [CanvasCard] {
        (0..<3).map { index in
            CanvasCard(
                title: "Card \(index)",
                rect: .init(x: Double(index) * 400, y: 40, width: 240, height: 160),
                content: .note(snapshot: ""))
        }
    }

    private func makeBoard() throws -> (CanvasBoardState, [CanvasCard]) {
        let board = CanvasBoardState(document: CanvasDocument(title: "Marquee"))
        return (board, try fill(board))
    }

    private func fill(_ board: CanvasBoardState) throws -> [CanvasCard] {
        let cards = Self.row
        try board.edit { $0.cards = cards }
        try board.addConnection(from: cards[0].id, to: cards[1].id)
        try board.addConnection(from: cards[1].id, to: cards[2].id)
        return cards
    }

    private func fixture() async throws -> (WorkspaceSession, CanvasBoardState, URL) {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.canvas-marquee-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: root.appending(path: "saved-boards"))
            ))
        session.descriptor = WorkspaceDescriptor(
            displayName: "Test", location: .local(.init(path: root.path)))
        #expect(await session.canvas.configure(root: root))
        let board = try #require(await session.canvas.create(title: "Marquee"))
        session.presentCanvasBoard(board)
        return (session, board, root)
    }
}
