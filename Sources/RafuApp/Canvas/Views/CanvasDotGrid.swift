import SwiftUI

/// The dots of the board, the only thing that moves when an empty board pans.
/// It reads the viewport in its `body`, not inside the `Canvas` renderer: the
/// renderer runs outside Observation tracking, so a viewport read only there
/// never re-renders the grid and an empty board looked frozen. The board view
/// does not read it, so a pan does not run the body of the board.
struct CanvasDotGrid: View {
    let board: CanvasBoardState
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let viewport = board.viewport
        let dot = theme.palette.textSecondary.opacity(0.25)
        Canvas { context, size in
            Self.draw(in: context, size: size, viewport: viewport, dot: .color(dot))
        }
        .accessibilityHidden(true)
    }

    private nonisolated static let diameter = 1.5

    /// All the dots are one path and one stroke, because a zoomed-out board has
    /// thousands: each row is one line, and a dash of no length with a round cap
    /// is a dot. (One fill of a path of small ellipses draws them fainter.)
    nonisolated static func draw(
        in context: GraphicsContext, size: CGSize, viewport: CanvasViewport,
        dot: GraphicsContext.Shading
    ) {
        let spacing = max(12, 24 * viewport.scale)
        let left = viewport.x.truncatingRemainder(dividingBy: spacing) - spacing + diameter / 2
        let top = viewport.y.truncatingRemainder(dividingBy: spacing) - spacing + diameter / 2
        var rows = Path()
        for y in stride(from: top, through: size.height + diameter / 2, by: spacing) {
            rows.move(to: CGPoint(x: left, y: y))
            rows.addLine(to: CGPoint(x: size.width + diameter, y: y))
        }
        context.stroke(
            rows, with: dot,
            style: StrokeStyle(lineWidth: diameter, lineCap: .round, dash: [0, spacing]))
    }
}
