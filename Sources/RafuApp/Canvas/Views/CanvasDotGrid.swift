import SwiftUI

/// The dots of the board, the only thing that moves when an empty board pans.
/// The viewport is a value that the board reads in its `body`, not inside the
/// `Canvas` renderer: the renderer runs outside Observation tracking, so a
/// viewport read only there never re-renders the grid and an empty board
/// looked frozen.
struct CanvasDotGrid: View {
    let viewport: CanvasViewport
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let viewport = viewport
        let dot = theme.palette.textSecondary.opacity(0.25)
        Canvas { context, size in
            let spacing = max(12, 24 * viewport.scale)
            let ox = viewport.x.truncatingRemainder(dividingBy: spacing)
            let oy = viewport.y.truncatingRemainder(dividingBy: spacing)
            for x in stride(from: ox - spacing, through: size.width, by: spacing) {
                for y in stride(from: oy - spacing, through: size.height, by: spacing) {
                    context.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)),
                        with: .color(dot))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
