import CoreGraphics

/// The slots and gates of the gear lever, in the points of its plate. Two gates
/// are in each column: 1 and 2, 3 and 4, 5 and 6. Low is the first gear. Pure.
nonisolated struct EffortGearbox: Equatable, Sendable {
    struct Slot: Equatable, Sendable {
        let from: CGPoint
        let to: CGPoint

        /// The groove that the lever runs in.
        var groove: CGRect {
            CGRect(
                x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x),
                height: abs(to.y - from.y)
            ).insetBy(dx: -4, dy: -4)
        }

        fileprivate func nearest(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: min(max(point.x, min(from.x, to.x)), max(from.x, to.x)),
                y: min(max(point.y, min(from.y, to.y)), max(from.y, to.y)))
        }
    }

    static let size = CGSize(width: 220, height: 64)
    static let topY: CGFloat = 12
    static let middleY: CGFloat = 32
    static let bottomY: CGFloat = 52
    static let pitch: CGFloat = 67
    /// The lever is in a gate when it is this near.
    static let gateRadius: CGFloat = 10
    /// The lever takes a press this near.
    static let leverRadius: CGFloat = 14

    let gates: [CGPoint]
    let slots: [Slot]
    let neutral: CGPoint

    init(count: Int) {
        let drawn = max(count, 1)
        let columns = (drawn + 1) / 2
        let first = (Self.size.width - 26 - Self.pitch * CGFloat(columns - 1)) / 2
        let xs = (0..<columns).map { first + Self.pitch * CGFloat($0) }
        gates = (0..<max(count, 0)).map {
            CGPoint(x: xs[$0 / 2], y: $0.isMultiple(of: 2) ? Self.topY : Self.bottomY)
        }
        neutral = CGPoint(x: (xs[0] + xs[columns - 1]) / 2, y: Self.middleY)
        slots =
            [
                Slot(
                    from: CGPoint(x: xs[0], y: Self.middleY),
                    to: CGPoint(x: xs[columns - 1], y: Self.middleY))
            ]
            + xs.indices.map { column in
                Slot(
                    from: CGPoint(x: xs[column], y: Self.topY),
                    to: CGPoint(
                        x: xs[column], y: 2 * column + 1 < drawn ? Self.bottomY : Self.middleY))
            }
    }

    /// Where the lever rests. With no level, or with Auto, it is in neutral.
    func rest(_ index: Int?) -> CGPoint {
        index.flatMap { gates.indices.contains($0) ? gates[$0] : nil } ?? neutral
    }

    /// The nearest point in a slot: the lever cannot leave the slots.
    func inSlot(_ point: CGPoint) -> CGPoint {
        slots.map { $0.nearest(point) }
            .min { Self.distance($0, point) < Self.distance($1, point) } ?? neutral
    }

    /// The gate that the lever is in, or nil in neutral.
    func gate(at lever: CGPoint) -> Int? {
        gates.firstIndex { Self.distance($0, lever) <= Self.gateRadius }
    }

    /// The gate or its word below a click.
    func gate(clicked point: CGPoint) -> Int? { gates.firstIndex { Self.area($0).contains(point) } }

    static func area(_ gate: CGPoint) -> CGRect {
        CGRect(x: gate.x - 12, y: gate.y - 11, width: 52, height: 22)
    }

    /// The way through neutral to another column.
    func route(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        guard start.x != end.x else { return [start, end] }
        var points = [start]
        for corner in [
            CGPoint(x: start.x, y: Self.middleY), CGPoint(x: end.x, y: Self.middleY), end,
        ] where corner != points.last { points.append(corner) }
        return points
    }

    /// The point at a share of the length of `route`. Above 1 it goes on in the
    /// same direction: a spring can pass its end.
    static func point(on route: [CGPoint], at share: Double) -> CGPoint {
        guard let start = route.first, let end = route.last else { return .zero }
        let lengths = zip(route, route.dropFirst()).map { distance($0, $1) }
        let total = lengths.reduce(0, +)
        guard total > 0, share > 0 else { return total > 0 ? start : end }
        var left = total * share
        for (index, length) in lengths.enumerated() {
            let isLast = index == lengths.count - 1
            if left <= length || isLast {
                let part = length > 0 ? left / length : 1
                let (a, b) = (route[index], route[index + 1])
                return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
            }
            left -= length
        }
        return end
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}

/// One press on the plate, from the pointer going down until it lets go. Pure.
nonisolated struct EffortGearPress: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case lever
        /// A gate or its word: a click.
        case gate(Int)
        case plate
    }

    let target: Target
    /// Where the lever is, while the pointer holds it.
    private(set) var lever: CGPoint
    /// The gate that the lever is in. Nil in neutral.
    private(set) var gate: Int?
    /// False while the lever is still in the gate where the press began.
    private(set) var hasShifted = false
    /// From the lever to the pointer, so that the lever does not jump.
    private let grip: CGSize

    init(at point: CGPoint, lever: CGPoint, in box: EffortGearbox) {
        self.lever = lever
        gate = box.gate(at: lever)
        grip = CGSize(width: point.x - lever.x, height: point.y - lever.y)
        target =
            if EffortGearbox.distance(point, lever) <= EffortGearbox.leverRadius {
                .lever
            } else if let gate = box.gate(clicked: point) {
                .gate(gate)
            } else {
                .plate
            }
    }

    /// True when the lever entered or left a gate.
    mutating func move(to point: CGPoint, in box: EffortGearbox) -> Bool {
        guard target == .lever else { return false }
        lever = box.inSlot(CGPoint(x: point.x - grip.width, y: point.y - grip.height))
        let entered = box.gate(at: lever)
        guard entered != gate else { return false }
        gate = entered
        hasShifted = true
        return true
    }

    /// The gate to apply. Nil in neutral, and when a click left its gate: no
    /// change, because a change can restart the agent.
    func result(at point: CGPoint, in box: EffortGearbox) -> Int? {
        switch target {
        case .lever: gate
        case .gate(let pressed): box.gate(clicked: point) == pressed ? pressed : nil
        case .plate: nil
        }
    }
}
