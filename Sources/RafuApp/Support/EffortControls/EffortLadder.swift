import SwiftUI

/// One row with its word for each level, beside the model list. The highest
/// level is at the top.
struct EffortLadder: View {
    let input: EffortControlInput
    let metrics: EffortColumnMetrics

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isDragging = false
    @State private var hovered: Int?

    nonisolated static let rowHeight: CGFloat = 19
    @RafuScaled(EffortLadder.rowHeight) private var rowHeight
    @RafuScaled(68) private var width

    private var stops: [String] { input.levels.drawnStops }
    private var index: Int? { input.levels.drawnIndex }

    var body: some View {
        EffortColumn(input: input, width: EffortColumnMetrics.ladderWidth) {
            Group {
                if stops.isEmpty {
                    Text(input.levels.shortWord)
                        .font(.rafu(10.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textSecondary)
                        .frame(height: rowHeight)
                        .help(input.levels.word)
                        .effortControlElement(input, cornerRadius: 5)
                } else {
                    ladder
                }
            }
            .frame(minHeight: metrics.ladderHeight, alignment: .top)
        }
    }

    private var ladder: some View {
        let height = CGFloat(stops.count) * rowHeight
        return HStack(spacing: 3) {
            bar(height)
            VStack(spacing: 0) {
                ForEach(stops.indices.reversed(), id: \.self) { row($0) }
            }
        }
        .frame(width: width, height: height)
        .opacity(input.levels.isEnabled ? 1 : 0.6)
        .contentShape(.rect)
        .effortStopDrag(input, isDragging: $isDragging) { [rowHeight] in
            Self.stop(at: $0.y, count: input.levels.stops.count, rowHeight: rowHeight)
        }
        .effortControlElement(input, cornerRadius: 6)
        .help(input.levels.isEnabled ? "" : input.levels.word)
    }

    private func bar(_ height: CGFloat) -> some View {
        Capsule()
            .fill(theme.palette.borderStrong.opacity(contrast == .increased ? 0.7 : 0.3))
            .frame(width: 3, height: height)
            .overlay(alignment: .bottom) {
                let filled = CGFloat((index ?? -1) + 1) * rowHeight
                LinearGradient(
                    colors: [input.tint.opacity(0.35), input.tint], startPoint: .bottom,
                    endPoint: .top
                )
                .frame(height: filled)
                .animation(input.motion(reduceMotion), value: filled)
            }
            .clipShape(.capsule)
    }

    private func row(_ stop: Int) -> some View {
        let isChosen = stop == index
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Text(ChatStartForm.effortName(stops[stop]))
            .font(.rafu(10.5, weight: isChosen ? .semibold : .regular))
            .foregroundStyle(
                stop <= (index ?? -1) ? theme.palette.textPrimary : theme.palette.textSecondary
            )
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: rowHeight)
            .background {
                if isChosen {
                    shape.fill(input.tint.opacity(0.26))
                } else if hovered == stop {
                    shape.fill(theme.palette.hover)
                }
            }
            .overlay {
                if isChosen {
                    shape.strokeBorder(
                        contrast == .increased
                            ? theme.palette.textPrimary : input.tint.opacity(0.7))
                }
            }
            .onHover { isInside in
                if isInside, input.levels.isEnabled {
                    hovered = stop
                } else if hovered == stop {
                    hovered = nil
                }
            }
    }

    /// The row at `y` from the top, also when the pointer is past an end.
    nonisolated static func stop(
        at y: CGFloat, count: Int, rowHeight: CGFloat = EffortLadder.rowHeight
    ) -> Int? {
        guard count > 0 else { return nil }
        return min(max(count - 1 - Int((y / rowHeight).rounded(.down)), 0), count - 1)
    }
}
