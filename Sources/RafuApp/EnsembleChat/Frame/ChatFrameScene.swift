import CoreGraphics
import Foundation

/// What the frame surface draws: the members of one frame and the links
/// between them, in board points. Pure.
nonisolated struct ChatFrameScene {
    struct Item: Identifiable, Equatable {
        let card: CanvasCard
        let rect: CanvasRect
        var id: CanvasCardID { card.id }

        /// "Rectangle, Database", for VoiceOver.
        var label: String {
            let kind = card.content.kindName
            let name: String
            switch card.content {
            case .shape(let shape): name = shape.label ?? ""
            case .text(let text): name = String(text.text.prefix(120))
            case .stroke: name = ""
            default: name = card.title
            }
            return name.isEmpty || name == kind ? kind : "\(kind), \(name)"
        }
    }

    struct Link: Identifiable {
        let id: UUID
        let curve: CanvasEdgeCurve
        let isMessageLink: Bool
        let label: String?
        let labelPlacement: CanvasEdgeLabelPlacement
    }

    /// Back to front.
    let items: [Item]
    let links: [Link]
    /// The frame and its members, as the board has them. A frame has a
    /// maximum size, and its members can go over its edge.
    let bounds: CanvasRect
    /// The members alone, or an empty frame. The board puts a frame 32 to 68 pt
    /// outside of its members; the drawing area needs no such space.
    let content: CanvasRect

    /// Nil when the card is not a frame on the board. `live` has the rects of
    /// a move or a resize that is not at its end.
    init?(
        frame: CanvasCardID, cards: [CanvasCard], connections: [CanvasConnection],
        live: [CanvasCardID: CanvasRect] = [:]
    ) {
        guard let members = Self.members(of: frame, in: cards),
            let stored = cards.first(where: { $0.id == frame })?.rect
        else { return nil }
        let rects = cards.filter { members.contains($0.id) }.map(\.rect)
        content = rects.dropFirst().reduce(rects.first ?? stored, ChatFrameGeometry.union)
        bounds = ChatFrameGeometry.union(stored, content)
        items = cards.filter { members.contains($0.id) }.map {
            Item(card: $0, rect: live[$0.id] ?? $0.rect)
        }
        let inside = connections.filter { members.contains($0.from) && members.contains($0.to) }
        guard !inside.isEmpty else {
            links = []
            return
        }
        let background = Set(items.lazy.filter { !$0.card.content.isEdgeObstacle }.map(\.id))
        let obstacles = items.filter { !background.contains($0.id) }.map(\.rect.cgRect)
        let byID = Dictionary(inside.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        links = CanvasEdgeGeometry.routes(
            for: inside.map { CanvasEdgeInput(id: $0.id, from: $0.from, to: $0.to) },
            rects: Dictionary(
                items.map { ($0.id, $0.rect.cgRect) }, uniquingKeysWith: { first, _ in first }),
            background: background
        ).compactMap { route in
            guard let link = byID[route.id] else { return nil }
            return Link(
                id: route.id, curve: route.curve, isMessageLink: link.isMessageLink,
                label: link.customLabel,
                labelPlacement: CanvasEdgeGeometry.labelPlacement(
                    for: route.curve, avoiding: obstacles))
        }
    }

    /// The cards in the frame, and those of the frames in it, without the
    /// frame itself. Nil when `frame` is not a frame on the board.
    static func members(of frame: CanvasCardID, in cards: [CanvasCard]) -> Set<CanvasCardID>? {
        guard cards.contains(where: { $0.id == frame && $0.content.diagramFrame != nil }) else {
            return nil
        }
        return CanvasFrameLayout.closure(of: [frame], in: CanvasFrameLayout.nodes(cards))
            .subtracting([frame])
    }

    // MARK: Hit test

    /// The front item under `point` (board points). A frame takes a click only
    /// on its title or its border, and a stroke only near its line: both are
    /// large rects with other items below them.
    static func hit(_ point: CGPoint, items: [Item], tolerance: Double) -> CanvasCardID? {
        items.last { isHit($0, at: point, tolerance: tolerance) }?.id
    }

    private static func isHit(_ item: Item, at point: CGPoint, tolerance: Double) -> Bool {
        let rect = item.rect.cgRect
        guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
        switch item.card.content {
        case .stroke(let stroke):
            let reach = max(tolerance, stroke.weight.points)
            let line = stroke.points.map {
                CGPoint(
                    x: Double(rect.minX) + $0.x * Double(rect.width),
                    y: Double(rect.minY) + $0.y * Double(rect.height))
            }
            return zip(line, line.dropFirst()).contains {
                distance(from: point, to: $0, $1) <= reach
            }
        case .frame:
            guard rect.contains(point) else { return false }
            return point.y <= rect.minY + CanvasFrameLayout.titleBand
                || !rect.insetBy(dx: tolerance, dy: tolerance).contains(point)
        default:
            return rect.contains(point)
        }
    }

    static func distance(from point: CGPoint, to start: CGPoint, _ end: CGPoint) -> Double {
        let dx = Double(end.x - start.x)
        let dy = Double(end.y - start.y)
        let length = dx * dx + dy * dy
        let px = Double(point.x - start.x)
        let py = Double(point.y - start.y)
        guard length > 0 else { return hypot(px, py) }
        let t = min(1, max(0, (px * dx + py * dy) / length))
        return hypot(px - t * dx, py - t * dy)
    }
}

/// Where a new frame or diagram goes on the board.
nonisolated enum ChatFramePlacement {
    static let gap = 32.0
    static let step = 80.0
    static let rings = 24

    /// The centre for a card of `size`, as near to `center` as possible, that
    /// is on no other card. When the board is full there, the place is at the
    /// right of all cards.
    static func center(for size: CGSize, near center: CGPoint, cards: [CanvasCard]) -> CGPoint {
        let obstacles = cards.map { $0.rect.cgRect.insetBy(dx: -gap, dy: -gap) }
        func isFree(_ center: CGPoint) -> Bool {
            let rect = CGRect(
                x: center.x - size.width / 2, y: center.y - size.height / 2,
                width: size.width, height: size.height)
            return !obstacles.contains { $0.intersects(rect) }
        }
        if isFree(center) { return center }
        for ring in 1...rings {
            var best: (center: CGPoint, distance: Int)?
            for column in -ring...ring {
                for row in stride(
                    from: -ring, through: ring, by: abs(column) == ring ? 1 : 2 * ring)
                {
                    let distance = column * column + row * row
                    guard best.map({ distance < $0.distance }) ?? true else { continue }
                    let next = CGPoint(
                        x: center.x + CGFloat(Double(column) * step),
                        y: center.y + CGFloat(Double(row) * step))
                    if isFree(next) { best = (next, distance) }
                }
            }
            if let best { return best.center }
        }
        let all = cards.dropFirst().reduce(cards.first?.rect.cgRect ?? .zero) {
            $0.union($1.rect.cgRect)
        }
        return CGPoint(
            x: min(49_000, all.maxX + CGFloat(gap) + size.width / 2), y: all.minY + size.height / 2)
    }
}
