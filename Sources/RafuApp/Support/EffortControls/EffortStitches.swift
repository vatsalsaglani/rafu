import SwiftUI

/// Darning: each level closes one more stitch of a tear. The needle is the
/// thumb, and the thread has the accent colour of the theme.
struct EffortStitches: View {
    let input: EffortControlInput

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isDragging = false

    nonisolated static let width: CGFloat = 220
    private nonisolated static let first: CGFloat = 14
    private nonisolated static let span: CGFloat = 220 - 46
    /// The end of the tear at the right side.
    fileprivate nonisolated static let end: CGFloat = 216
    fileprivate nonisolated static let middle: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            EffortHeader(input: input)
            cloth
                .frame(width: Self.width, height: 26)
                .opacity(input.levels.isEnabled ? 1 : 0.6)
                .contentShape(.rect)
                .effortStopDrag(input, isDragging: $isDragging) {
                    Self.stop(at: $0.x, count: input.levels.stops.count)
                }
                .effortControlElement(input, cornerRadius: 7)
                .rafuScaledDrawing(CGSize(width: Self.width, height: 26))
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    private var cloth: some View {
        let palette = theme.palette
        let count = input.levels.drawnStops.count
        let index = input.levels.drawnIndex
        let x = index.map { Self.position(of: $0, count: count) }
        let tear = EffortTear(start: x.map { min($0 + 12, Self.end) } ?? 4)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(palette.borderStrong.opacity(0.14))
            Rectangle()
                .fill(palette.borderStrong.opacity(0.7))
                .frame(width: Self.end - 4, height: 1)
                .offset(x: 4, y: Self.middle - 0.5)
            tear.fill(palette.appBackground)
            tear.stroke(palette.borderStrong.opacity(0.8), lineWidth: 1)
            ForEach(0..<count, id: \.self) { stop in
                let x = Self.position(of: stop, count: count)
                ForEach([-1.0, 1], id: \.self) { side in
                    Circle()
                        .fill(palette.textSecondary)
                        .frame(width: 2.4, height: 2.4)
                        .offset(x: x + 3 * side - 1.2, y: Self.middle + 7 * side - 1.2)
                }
                EffortStitch(x: x)
                    .trim(from: 0, to: stop <= (index ?? -1) ? 1 : 0)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
            if let x {
                needle.offset(x: x + 3, y: Self.middle)
            }
        }
        .animation(input.motion(reduceMotion), value: index)
    }

    /// The thread in the eye, the needle and its eye. It points up, out of the
    /// cloth.
    private var needle: some View {
        ZStack(alignment: .topLeading) {
            Path {
                $0.move(to: CGPoint(x: 3, y: 7))
                $0.addQuadCurve(to: CGPoint(x: 9, y: 3), control: CGPoint(x: 7, y: 9))
            }
            .stroke(theme.palette.accent, lineWidth: 1)
            Path {
                $0.move(to: CGPoint(x: 7, y: 6))
                $0.addLine(to: CGPoint(x: 20, y: -9))
            }
            .stroke(
                theme.palette.textPrimary, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            Circle()
                .fill(theme.palette.cardBackground)
                .frame(width: 2, height: 2)
                .offset(x: 8.2, y: 2.4)
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }

    nonisolated static func position(of stop: Int, count: Int) -> CGFloat {
        count > 1 ? first + span * CGFloat(stop) / CGFloat(count - 1) : first
    }

    /// The stitch nearest to `x`, also when the pointer is past an end.
    nonisolated static func stop(at x: CGFloat, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return min(max(Int(((x - first) / span * CGFloat(count - 1)).rounded()), 0), count - 1)
    }
}

/// The open part of the tear, from the last stitch to the end.
private struct EffortTear: Shape {
    var start: CGFloat

    var animatableData: CGFloat {
        get { start }
        set { start = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let (end, middle) = (EffortStitches.end, EffortStitches.middle)
        let centre = (start + end) / 2
        let opening = min(5, (end - start) / 4)
        var path = Path()
        path.move(to: CGPoint(x: start, y: middle))
        for side in [-opening, opening] {
            path.addQuadCurve(
                to: CGPoint(x: side < 0 ? end : start, y: middle),
                control: CGPoint(x: centre, y: middle + side))
        }
        path.closeSubpath()
        return path
    }
}

private struct EffortStitch: Shape {
    let x: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        Path {
            $0.move(to: CGPoint(x: x - 3, y: EffortStitches.middle - 7))
            $0.addLine(to: CGPoint(x: x + 3, y: EffortStitches.middle + 7))
        }
    }
}
