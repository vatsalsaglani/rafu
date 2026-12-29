import SwiftUI

/// Zoom out, the zoom level, zoom in: over a frame or a diagram in the side
/// panel. A click on the level shows the full drawing again.
struct ChatZoomControls: View {
    /// One press of a button, or of Command and + or -.
    static let step = 1.25

    @Environment(\.rafuTheme) private var theme
    let state: ChatFrameSurfaceState

    var body: some View {
        let scale = state.viewport.scale
        HStack(spacing: 0) {
            Button {
                state.zoom(by: 1 / Self.step)
            } label: {
                Image(systemName: "minus")
            }
            .disabled(CanvasZoomMetrics.isAtInteractiveFloor(scale))
            .help("Zoom Out (⌘−)")
            .accessibilityLabel("Zoom Out")
            Button {
                state.fit()
            } label: {
                Text("\(Int((scale * 100).rounded())) %")
                    .font(.rafu(11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
                    .rafuFrame(minWidth: 44, minHeight: 26)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show Everything (⌘0)")
            .accessibilityLabel("Show Everything")
            .accessibilityValue("Zoom \(Int((scale * 100).rounded())) percent")
            Button {
                state.zoom(by: Self.step)
            } label: {
                Image(systemName: "plus")
            }
            .disabled(scale >= CanvasZoomMetrics.maximumScale - 0.001)
            .help("Zoom In (⌘+)")
            .accessibilityLabel("Zoom In")
        }
        .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 11))
        .padding(1)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(theme.palette.borderSubtle)
                .allowsHitTesting(false)
        }
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
    }
}
