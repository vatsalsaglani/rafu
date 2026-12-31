import RafuCore
import SwiftUI

/// The waveform of one sound: its real shape once it loads, a flat line
/// before that or when it could not be read, the position as an accent-
/// coloured part of the same bars and a small handle, and the control for
/// dragging to a new position. Its width against the longest sound of its
/// block shows a short sample as a short shape before a press. VoiceOver
/// reaches it as an adjustable value, apart from the row around it.
struct ChatMediaWaveformArea: View {
    /// Nil until the real peaks load, or when they could not be read.
    let peaks: [Double]?
    let length: Double
    let longest: Double
    let position: Double
    let isSelected: Bool
    var height: Double = 26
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
                bars(width: width, color: theme.palette.textSecondary.opacity(0.45))
                if isSelected {
                    bars(width: width, color: theme.palette.accent)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: width * fraction)
                        }
                    Circle()
                        .fill(theme.palette.textPrimary)
                        .frame(width: 10, height: 10)
                        .shadow(radius: 1)
                        .offset(x: width * fraction - 5)
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in drag(value, width: width) })
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(valueText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(position + ChatMediaTime.step(forLength: length))
            case .decrement: seek(position - ChatMediaTime.step(forLength: length))
            @unknown default: break
            }
        }
    }

    private var valueText: String {
        "\(ChatMediaTime.text(position)) of \(ChatMediaTime.text(length))"
    }

    /// The real bars once they load; a flat line before that, or when the
    /// file could not be read as audio.
    @ViewBuilder
    private func bars(width: Double, color: Color) -> some View {
        if let peaks, !peaks.isEmpty {
            Canvas { context, size in
                let barWidth = size.width / Double(peaks.count)
                for (index, peak) in peaks.enumerated() {
                    let barHeight = max(2, peak * size.height)
                    let rect = CGRect(
                        x: Double(index) * barWidth, y: (size.height - barHeight) / 2,
                        width: max(1, barWidth * 0.65), height: barHeight)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
            .frame(width: width, height: height)
        } else {
            Capsule().fill(color).frame(width: width, height: 2)
        }
    }

    private func drag(_ value: DragGesture.Value, width: Double) {
        guard length > 0, width > 0 else { return }
        seek(min(max(value.location.x / width, 0), 1) * length)
    }
}
