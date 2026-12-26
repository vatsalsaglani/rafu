import SwiftUI

/// Small squares on the filled part of the effort slider. There are more of them
/// to the right, or to the top of a vertical one, and they glow slowly. They have no meaning of their own.
struct ModelPickerSparkle: View {
    var isVertical = false
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    private static let cell: CGFloat = 3.5
    private static let pitch: CGFloat = 5

    var body: some View {
        // Still at Calm and Off, and while nobody can see the window.
        let isMoving = motionAllowed && !reduceMotion
        // 12 frames each second are enough for a slow glow.
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !isMoving)) { timeline in
            let time =
                isMoving
                ? timeline.date.timeIntervalSinceReferenceDate
                    .truncatingRemainder(dividingBy: 3_600) : 0
            Canvas { context, frame in
                let size =
                    isVertical ? CGSize(width: frame.height, height: frame.width) : frame
                let rows = Int((size.height + Self.pitch - Self.cell) / Self.pitch)
                let top = (size.height - CGFloat(rows) * Self.pitch + Self.pitch - Self.cell) / 2
                for column in 0..<Int(size.width / Self.pitch) {
                    let x = CGFloat(column) * Self.pitch
                    let share = x / size.width
                    for row in 0..<rows {
                        let seed = Self.seed(column, row)
                        guard seed < share * 0.9 else { continue }
                        let phase = Self.seed(row + 31, column + 7) * 2 * .pi
                        let glow = 0.5 + 0.5 * sin(time * (1 + 1.5 * seed) + phase)
                        let y = top + CGFloat(row) * Self.pitch
                        let origin =
                            isVertical
                            ? CGPoint(x: y, y: size.width - x - Self.cell) : CGPoint(x: x, y: y)
                        context.fill(
                            Path(
                                roundedRect: CGRect(
                                    origin: origin,
                                    size: CGSize(width: Self.cell, height: Self.cell)),
                                cornerRadius: 1),
                            with: .color(.white.opacity(share * (0.12 + 0.5 * glow))))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A fixed number from 0 to 1 for each square.
    private nonisolated static func seed(_ column: Int, _ row: Int) -> Double {
        let value = sin(Double(column) * 12.9898 + Double(row) * 78.233) * 43_758.5453
        return value - value.rounded(.down)
    }
}
