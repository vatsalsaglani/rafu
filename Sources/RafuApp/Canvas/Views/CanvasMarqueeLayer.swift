import SwiftUI

/// The marquee, drawn in board-surface points. Its own view: the marquee
/// changes on every move of the drag, and only this layer reads it, so the
/// board body does not re-run with it.
struct CanvasMarqueeLayer: View {
    @Environment(\.rafuTheme) private var theme
    let interaction: CanvasInteractionState

    var body: some View {
        if let marquee = interaction.marquee {
            Rectangle().stroke(theme.palette.accent, lineWidth: 1)
                .background(theme.palette.accent.opacity(0.08))
                .frame(width: marquee.width, height: marquee.height)
                .offset(x: marquee.minX, y: marquee.minY)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The `CanvasSelectHint` capsule at the bottom of the board. An overlay that
/// takes no click and moves nothing. VoiceOver skips it: it answers a pointer
/// drag, and the Ensemble Shortcuts sheet says the same.
struct CanvasSelectHintView: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let interaction: CanvasInteractionState

    var body: some View {
        ZStack {
            if interaction.showsSelectHint {
                Text(CanvasSelectHint.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .rafuDeckFill(theme.palette.elevatedBackground, .boardCard, in: Capsule())
                    .overlay(Capsule().strokeBorder(theme.palette.borderSubtle))
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.bottom, 16)
        .animation(
            RafuMotion.resolve(RafuMotion.panelToggle, reduceMotion: reduceMotion),
            value: interaction.showsSelectHint
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
