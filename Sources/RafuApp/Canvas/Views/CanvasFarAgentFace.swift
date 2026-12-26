import RafuCore
import SwiftUI

/// The sizes of an agent card in the far zoom, in screen points. Pure.
nonisolated enum CanvasFarAgentMetrics {
    /// The mark is large, and it leaves space for the state below it.
    static func mark(width: Double, height: Double) -> Double {
        max(4, min(34, 0.62 * min(width, height - wordHeight)))
    }

    static let wordHeight = 16.0
    static let glyph = 10.0

    /// A very small card has no room for a word: the glyph then goes to the
    /// corner of the mark, and its shape has the state.
    static func showsWord(width: Double, height: Double) -> Bool { width >= 52 && height >= 36 }
}

/// An agent card below 25 %: a large agent icon, and the state as a shape and
/// a word. The colour only repeats them.
struct CanvasFarAgentFace: View {
    @Environment(\.rafuTheme) private var theme
    let cli: ConductorCLIID?
    let status: AgentCardStatus
    let palette: CanvasCardPalette
    let title: String
    /// Card units.
    let size: CGSize
    let scale: Double

    var body: some View {
        let unit = 1 / max(scale, 0.05)
        let (width, height) = (size.width * scale, size.height * scale)
        let mark = CanvasFarAgentMetrics.mark(width: width, height: height)
        let state = palette.state(status)
        VStack(spacing: 4 * unit) {
            Group {
                if let cli {
                    AgentIconView(cli: cli, size: mark * unit, tint: palette.agent(cli))
                } else {
                    Image(systemName: "terminal").font(.rafu(mark * unit * 0.8, weight: .medium))
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
            .overlay(alignment: .topTrailing) {
                if !CanvasFarAgentMetrics.showsWord(width: width, height: height) {
                    glyph(state, unit)
                        .padding(2 * unit)
                        .background(Circle().fill(theme.palette.elevatedBackground))
                        .offset(x: 6 * unit, y: -5 * unit)
                }
            }
            if CanvasFarAgentMetrics.showsWord(width: width, height: height) {
                HStack(spacing: 4 * unit) {
                    glyph(state, unit)
                    Text(status.word)
                        .font(.rafu(11 * unit, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                        // "Needs approval" is long for a narrow card.
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 5 * unit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(state.opacity(0.10))
        .help("\(title): \(status.word)")
        // The value of the card says the state.
        .accessibilityHidden(true)
    }

    private func glyph(_ state: Color, _ unit: Double) -> some View {
        AgentActivityGlyph(
            status: status, size: CanvasFarAgentMetrics.glyph * unit, tint: state)
    }
}
