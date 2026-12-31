import RafuCore
import SwiftUI

/// The waveform of one sound: a flat line until the real shape loads (the
/// next change fills in the real bars), the position as a filled part and a
/// small handle, and the control for dragging to a new position. Its width
/// against the longest sound of its block shows a short sample as a short
/// shape before a press.
struct ChatMediaWaveformArea: View {
    /// Nil until the real peaks load.
    let peaks: [Double]?
    let length: Double
    let longest: Double
    let position: Double
    let isSelected: Bool
    let seek: (Double) -> Void

    @Environment(\.rafuTheme) private var theme

    private var fraction: Double {
        length > 0 ? min(max(position / length, 0), 1) : 0
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(
                ChatMediaLayout.waveWidth(
                    length: length, longest: longest, available: Double(geometry.size.width)),
                1)
            ZStack(alignment: .leading) {
                line.foregroundStyle(theme.palette.textSecondary.opacity(0.4))
                if isSelected {
                    line
                        .foregroundStyle(theme.palette.accent)
                        .frame(width: width * fraction)
                        .clipped()
                    Circle()
                        .fill(theme.palette.textPrimary)
                        .frame(width: 10, height: 10)
                        .shadow(radius: 1)
                        .offset(x: width * fraction - 5)
                }
            }
            .frame(width: width, height: 26)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in drag(value, width: width) })
        }
        .frame(height: 26)
        .accessibilityHidden(true)
    }

    /// A flat line until the real shape loads. The next change draws the real
    /// bars here instead, with the same frame.
    private var line: some View {
        Capsule().frame(height: 2)
    }

    private func drag(_ value: DragGesture.Value, width: Double) {
        guard length > 0, width > 0 else { return }
        seek(min(max(value.location.x / width, 0), 1) * length)
    }
}
