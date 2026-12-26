import RafuWidgetShared
import SwiftUI

/// The angles and lengths of the rev counter, in degrees from the top,
/// clockwise: the sweep of the effort dial. Pure.
nonisolated enum UsageRevCounterMath {
    static let first = -135.0
    static let sweep = 270.0
    /// The red zone starts where a window shows a warning.
    static let redFrom = UsageLevelThresholds.high / 100
    /// Below this size there is no scale: a title bar mark.
    static let scaleMinimumSize: CGFloat = 40

    static func angle(of fraction: Double) -> Double {
        first + sweep * min(max(fraction, 0), 1)
    }

    static func point(at angle: Double, radius: CGFloat, centre: CGPoint) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(
            x: centre.x + radius * CGFloat(sin(radians)),
            y: centre.y - radius * CGFloat(cos(radians)))
    }

    /// Outer window first: the longest needle. Lengths differ so that two
    /// needles at one percent both show.
    static func needleLength(_ index: Int, radius: CGFloat) -> CGFloat {
        let parts: [CGFloat] = [0.86, 0.64, 0.46]
        return radius * parts[min(index, parts.count - 1)]
    }
}

/// The usage ring of Fun mode: a scale with a red zone near the limit, and one
/// thread needle for each window in the colour of its legend row. A window
/// with no percent has no needle. A still drawing; the numbers are beside it.
struct UsageRevCounter: View {
    /// Outermost first, as `RafuProgressRing` takes them.
    let arcs: [RafuProgressRing.Arc]
    let size: CGFloat
    /// Off for a mark that is a share and not a limit.
    var showsRedZone = true

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    private var hasScale: Bool { size >= UsageRevCounterMath.scaleMinimumSize }
    private var centre: CGPoint { CGPoint(x: size / 2, y: size / 2) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if hasScale {
                scale
            } else {
                smallTrack
            }
            // The longest first: a shorter needle lies on top of it.
            ForEach(Array(arcs.enumerated()), id: \.offset) { index, arc in
                if let fraction = arc.fraction {
                    needle(index: index, fraction: fraction, color: arc.color)
                }
            }
            hub
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    private var radius: CGFloat { size / 2 - (hasScale ? max(3, size * 0.05) : 1) }

    private var track: Color {
        theme.palette.borderStrong.opacity(contrast == .increased ? 0.9 : 0.6)
    }

    /// The thread line, the stitch ticks and the red zone.
    private var scale: some View {
        let ticks = 10
        return ZStack(alignment: .topLeading) {
            UsageRevArc(from: 0, to: 1, radius: radius)
                .stroke(track, style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
            if showsRedZone {
                UsageRevArc(from: UsageRevCounterMath.redFrom, to: 1, radius: radius - 2)
                    .stroke(
                        theme.palette.error,
                        style: StrokeStyle(lineWidth: max(3, size * 0.06), lineCap: .butt))
            }
            ForEach(0...ticks, id: \.self) { step in
                let fraction = Double(step) / Double(ticks)
                let angle = UsageRevCounterMath.angle(of: fraction)
                let isLong = step % 5 == 0
                Path { path in
                    path.move(
                        to: UsageRevCounterMath.point(
                            at: angle, radius: radius + 1.5, centre: centre))
                    path.addLine(
                        to: UsageRevCounterMath.point(
                            at: angle, radius: radius - (isLong ? size * 0.11 : size * 0.06),
                            centre: centre))
                }
                .stroke(
                    theme.palette.textSecondary.opacity(isLong ? 0.9 : 0.55),
                    style: StrokeStyle(lineWidth: isLong ? 1.5 : 1, lineCap: .round))
            }
        }
    }

    private var smallTrack: some View {
        ZStack(alignment: .topLeading) {
            UsageRevArc(from: 0, to: 1, radius: radius)
                .stroke(track, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            if showsRedZone {
                UsageRevArc(from: UsageRevCounterMath.redFrom, to: 1, radius: radius)
                    .stroke(theme.palette.error, style: StrokeStyle(lineWidth: 1.5))
            }
        }
    }

    /// A sewing needle from the centre, with its eye behind the centre.
    private func needle(index: Int, fraction: Double, color: Color) -> some View {
        let angle = UsageRevCounterMath.angle(of: fraction)
        let length = UsageRevCounterMath.needleLength(index, radius: radius)
        let tip = UsageRevCounterMath.point(at: angle, radius: length, centre: centre)
        let tail = UsageRevCounterMath.point(
            at: angle + 180, radius: hasScale ? radius * 0.24 : 0, centre: centre)
        let width: CGFloat = hasScale ? 2 + CGFloat(index) * 0.4 : 1.5
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: tail)
                path.addLine(to: tip)
            }
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
            if hasScale, index == 0 {
                let eye = UsageRevCounterMath.point(
                    at: angle + 180, radius: radius * 0.16, centre: centre)
                Circle()
                    .fill(theme.palette.cardBackground)
                    .frame(width: 1.8, height: 1.8)
                    .position(eye)
            }
        }
    }

    private var hub: some View {
        let diameter: CGFloat = hasScale ? max(5, size * 0.09) : 2.5
        return Circle()
            .fill(theme.palette.textPrimary)
            .frame(width: diameter, height: diameter)
            .position(centre)
    }
}

/// A part of the scale, from one fraction to another.
private struct UsageRevArc: Shape {
    let from: Double
    let to: Double
    let radius: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        // `addArc` measures from the right side.
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY), radius: radius,
            startAngle: .degrees(UsageRevCounterMath.angle(of: from) - 90),
            endAngle: .degrees(UsageRevCounterMath.angle(of: to) - 90),
            clockwise: false)
        return path
    }
}
