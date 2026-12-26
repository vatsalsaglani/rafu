import CoreGraphics
import Foundation

/// What a Shift-drag marquee selects. Pure, so it is testable without a
/// window. All rects and points are board-surface points. See
/// `docs/references/canvas-interaction.md`, "Marquee selection".
nonisolated enum CanvasMarquee {
    static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    /// The cards a marquee touches. A frame is a card like any other.
    static func cards(in marquee: CGRect, rects: [(id: CanvasCardID, rect: CGRect)])
        -> Set<CanvasCardID>
    {
        Set(rects.filter { touches(marquee, $0.rect) }.map(\.id))
    }

    /// Edges count, and so does a rect with no width or no height (a straight
    /// drag, a straight link), which `CGRect.intersects` does not promise.
    static func touches(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX <= b.maxX && b.minX <= a.maxX && a.minY <= b.maxY && b.minY <= a.maxY
    }

    /// The visible part of one drawn link, as line segments. Built once when
    /// a marquee starts (and again when the board changes), not per move.
    struct LinkPath: Equatable, Sendable {
        struct Segment: Equatable, Sendable {
            let start: CGPoint
            let end: CGPoint
        }

        let id: UUID
        let segments: [Segment]
        let bounds: CGRect

        /// `covers` are the cards that draw above links. A segment under one
        /// is dropped: the user does not see it, so a marquee must not select
        /// (and Delete must not remove) the link there.
        init(id: UUID, curve: CanvasEdgeCurve, covers: [CGRect]) {
            self.id = id
            let points = curve.sampled(segments: 24)
            let hidden = points.map { point in covers.contains { $0.contains(point) } }
            segments = (1..<points.count).compactMap { index in
                hidden[index - 1] && hidden[index]
                    ? nil : Segment(start: points[index - 1], end: points[index])
            }
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            let minX = xs.min() ?? 0
            let minY = ys.min() ?? 0
            bounds = CGRect(
                x: minX, y: minY, width: (xs.max() ?? minX) - minX,
                height: (ys.max() ?? minY) - minY)
        }
    }

    /// The links a marquee touches where they are visible.
    static func links(in marquee: CGRect, paths: [LinkPath]) -> Set<UUID> {
        Set(
            paths.filter { path in
                touches(marquee, path.bounds)
                    && path.segments.contains {
                        CanvasEdgeGeometry.segment($0.start, $0.end, intersects: marquee)
                    }
            }.map(\.id))
    }
}

/// One marquee in progress: where it started, and the links as they are drawn.
struct CanvasMarqueeDrag {
    let start: CGPoint
    /// `nil` until the first move, and stale once the board's stamp moves.
    private var linkPaths: (stamp: UInt64, paths: [CanvasMarquee.LinkPath])?

    init(start: CGPoint) { self.start = start }

    /// Selects what the marquee from `start` to `location` touches now, and
    /// returns the marquee. Writes the selection only when it changed.
    mutating func update(
        to location: CGPoint, on board: CanvasBoardState,
        curves: () -> [(id: UUID, curve: CanvasEdgeCurve)]
    ) -> CGRect {
        let marquee = CanvasMarquee.rect(from: start, to: location)
        let viewport = board.viewport
        let cards = board.cards
        let rects = cards.map {
            (id: $0.id, rect: CanvasConnectionDrag.screenRect(of: $0, viewport: viewport))
        }
        if linkPaths?.stamp != board.changeStamp {
            // A frame sits behind its members and hides no link.
            let covers = zip(cards, rects).filter { !$0.0.content.hasDerivedSize }
                .map { $0.1.rect.insetBy(dx: 1, dy: 1) }
            linkPaths = (
                board.changeStamp,
                curves().map {
                    CanvasMarquee.LinkPath(id: $0.id, curve: $0.curve, covers: covers)
                }
            )
        }
        board.selectByMarquee(
            cards: CanvasMarquee.cards(in: marquee, rects: rects),
            links: CanvasMarquee.links(in: marquee, paths: linkPaths?.paths ?? []))
        return marquee
    }
}
