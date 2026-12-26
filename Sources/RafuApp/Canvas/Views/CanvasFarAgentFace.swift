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

    /// Where the state is. A narrow card has a shorter word, then the glyph in
    /// the corner of the mark, and in the end only the glyph: its shape has the
    /// state.
    enum Place: Equatable, Sendable {
        case line(String)
        case corner(String)
        case glyph
    }

    static func place(_ status: AgentCardStatus, width: Double, height: Double) -> Place {
        guard height >= 36 else { return .glyph }
        // 11 pt semibold, with 4 pt at each side.
        func length(_ word: String) -> Double { Double(word.count) * 6.3 + 8 }
        for word in [status.word, shortWord(status)] where length(word) + 14 <= width {
            return .line(word)
        }
        let word = shortWord(status)
        return length(word) - 4 <= width ? .corner(word) : .glyph
    }

    static func shortWord(_ status: AgentCardStatus) -> String {
        if case .needsYou = status { "Needs you" } else { status.word }
    }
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
        let place = CanvasFarAgentMetrics.place(status, width: width, height: height)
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
                if !place.isLine {
                    glyph(state, unit)
                        .padding(2 * unit)
                        .background(Circle().fill(theme.palette.elevatedBackground))
                        .offset(x: 6 * unit, y: -5 * unit)
                }
            }
            switch place {
            case .line(let text):
                HStack(spacing: 4 * unit) {
                    glyph(state, unit)
                    word(text, unit)
                }
            case .corner(let text): word(text, unit)
            case .glyph: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(state.opacity(0.10))
        .help("\(title): \(status.word)")
        // The value of the card says the state.
        .accessibilityHidden(true)
    }

    private func word(_ text: String, _ unit: Double) -> some View {
        Text(text)
            .font(.rafu(11 * unit, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 2 * unit)
    }

    private func glyph(_ state: Color, _ unit: Double) -> some View {
        AgentActivityGlyph(
            status: status, size: CanvasFarAgentMetrics.glyph * unit, tint: state)
    }
}

nonisolated extension CanvasFarAgentMetrics.Place {
    var isLine: Bool { if case .line = self { true } else { false } }
}
