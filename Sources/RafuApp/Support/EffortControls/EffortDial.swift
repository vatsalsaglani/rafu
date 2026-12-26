import SwiftUI

/// The angles of the dial, in degrees from the top, clockwise. Pure.
nonisolated enum EffortDialMath {
    static let first: Double = -135
    static let sweep: Double = 270
    static let centre = CGPoint(x: 33, y: 33)
    static let radius: CGFloat = 25

    static func angle(of stop: Int, count: Int) -> Double {
        count > 1 ? first + sweep * Double(stop) / Double(count - 1) : 0
    }

    static func point(at angle: Double, radius: CGFloat = radius) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(
            x: centre.x + radius * CGFloat(sin(radians)),
            y: centre.y - radius * CGFloat(cos(radians)))
    }

    /// The angle under the pointer, inside the sweep. Nil at the centre, where
    /// each angle is possible. With `last`, a drag through the gap at the bottom
    /// stays at its end and does not jump from Ultra to Low.
    static func angle(at point: CGPoint, last: Double? = nil) -> Double? {
        let (x, y) = (point.x - centre.x, point.y - centre.y)
        guard hypot(x, y) >= 5 else { return nil }
        let angle = min(max(Double(atan2(x, -y)) * 180 / .pi, first), first + sweep)
        if let last, abs(angle - last) > 180 { return last > 0 ? first + sweep : first }
        return angle
    }

    static func stop(at angle: Double, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let share = (angle - first) / sweep
        return min(max(Int((share * Double(count - 1)).rounded()), 0), count - 1)
    }
}

/// A small dial with one stop for each level. The pointer of the dial follows
/// the drag, and the word shows the nearest stop.
struct EffortDial: View {
    let input: EffortControlInput

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    /// The angle under the pointer during a drag.
    @State private var held: Double?
    @State private var detent = EffortDetent()

    private var stops: [String] { input.levels.drawnStops }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Effort")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                Text(input.levels.word)
                    .font(.rafu(input.levels.isWordDim ? 11 : 13, weight: .semibold))
                    .foregroundStyle(EffortHeader.wordColor(input, theme))
                    .lineLimit(1)
                if input.levels.hasAuto {
                    EffortAutoButton(input: input).font(.rafu(11)).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            dial
                .frame(width: 66, height: 58)
                .opacity(input.levels.isEnabled ? 1 : 0.6)
                .contentShape(.rect)
                .effortPointer(pointer)
                .effortControlElement(input, cornerRadius: 12)
                .rafuScaledDrawing(CGSize(width: 66, height: 58))
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    private var dial: some View {
        let palette = theme.palette
        let index = input.levels.drawnIndex
        let angle = held ?? index.map { EffortDialMath.angle(of: $0, count: stops.count) } ?? 0
        let end = stops.count > 1 ? angle : EffortDialMath.first + EffortDialMath.sweep
        let line = StrokeStyle(lineWidth: 5, lineCap: .round)
        return ZStack(alignment: .topLeading) {
            EffortDialArc(end: EffortDialMath.first + EffortDialMath.sweep)
                .stroke(palette.borderStrong.opacity(0.32), style: line)
            EffortDialArc(end: end)
                .stroke(input.tint, style: line)
                .opacity(index == nil && held == nil ? 0 : input.levels.isEnabled ? 1 : 0.5)
            ForEach(stops.indices, id: \.self) { stop in
                let point = EffortDialMath.point(
                    at: EffortDialMath.angle(of: stop, count: stops.count))
                Circle()
                    .fill(palette.textSecondary)
                    .frame(width: 3, height: 3)
                    .opacity(stop > (index ?? -1) ? 0.8 : 0)
                    .offset(x: point.x - 1.5, y: point.y - 1.5)
            }
            Circle()
                .fill(palette.editorBackground)
                .stroke(input.tint.opacity(0.7), lineWidth: 1.5)
                .frame(width: 32, height: 32)
                .overlay {
                    Capsule()
                        .fill(palette.textPrimary)
                        .frame(width: 2.4, height: 9.4)
                        .offset(y: -8.5)
                        .rotationEffect(.degrees(angle))
                        .opacity(index == nil && held == nil ? 0.35 : 1)
                }
                .offset(x: 17, y: 17)
        }
        // 1:1 under the pointer.
        .animation(held == nil ? input.motion(reduceMotion) : nil, value: angle)
    }

    private var pointer: EffortPointer {
        EffortPointer(
            moved: { _, location in
                guard input.levels.isEnabled,
                    let angle = EffortDialMath.angle(at: location, last: held),
                    let stop = EffortDialMath.stop(at: angle, count: stops.count)
                else { return }
                held = angle
                if detent.enter(stop) { RafuHaptics.effortStop() }
                if stops[stop] != input.levels.chosen { input.preview(stops[stop]) }
            },
            ended: { _ in
                let stop = held.flatMap { EffortDialMath.stop(at: $0, count: stops.count) }
                end()
                if let stop { input.choose(stops[stop]) }
            }, stopped: end)
    }

    private func end() {
        held = nil
        detent.reset()
    }
}

private struct EffortDialArc: Shape {
    var end: Double

    var animatableData: Double {
        get { end }
        set { end = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        // `addArc` measures from the right side.
        path.addArc(
            center: EffortDialMath.centre, radius: EffortDialMath.radius,
            startAngle: .degrees(EffortDialMath.first - 90), endAngle: .degrees(end - 90),
            clockwise: false)
        return path
    }
}
