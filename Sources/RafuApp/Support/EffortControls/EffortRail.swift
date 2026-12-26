import SwiftUI

/// The effort slider, turned: beside the model list, with more effort at the
/// top. The word of the level is above it.
struct EffortRail: View {
    let input: EffortControlInput
    let metrics: EffortColumnMetrics

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isDragging = false
    @State private var isHovering = false

    private nonisolated static let thumb: CGFloat = 16
    private static let line: CGFloat = 22
    /// Wider than the drawing, so that it is easy to hit.
    private static let hitWidth: CGFloat = 44
    private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    private var stops: [String] { input.levels.drawnStops }
    private var index: Int? { input.levels.drawnIndex }

    var body: some View {
        let length = metrics.railLength
        EffortColumn(input: input, width: EffortColumnMetrics.railWidth) {
            Text(input.levels.shortWord)
                .font(.rafu(10.5, weight: .semibold))
                .foregroundStyle(EffortHeader.wordColor(input, theme))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 3)
                .rafuFrame(height: 13)
                .help(input.levels.word)
                .accessibilityHidden(true)
            glyph("sparkle", "Smarter")
            rail(length)
                .frame(width: Self.line, height: length)
                .opacity(input.levels.isEnabled ? 1 : 0.6)
                .frame(width: Self.hitWidth)
                .contentShape(.rect)
                .onHover { isHovering = $0 && input.levels.isEnabled }
                .effortStopDrag(input, isDragging: $isDragging) {
                    Self.stop(at: $0.y, count: input.levels.stops.count, length: length)
                }
                .effortControlElement(input, cornerRadius: 7)
            glyph("bolt.fill", "Faster")
        }
    }

    private func glyph(_ symbol: String, _ help: String) -> some View {
        Image(systemName: symbol)
            .font(.rafu(9))
            .foregroundStyle(theme.palette.textSecondary)
            .rafuFrame(width: 10, height: 10)
            .help(help)
            .accessibilityHidden(true)
    }

    private func rail(_ length: CGFloat) -> some View {
        let y = index.map { Self.position(of: $0, count: stops.count, length: length) }
        return ZStack(alignment: .top) {
            Self.shape
                .fill(
                    theme.palette.borderStrong.opacity(contrast == .increased ? 0.7 : 0.3))
            if let y {
                LinearGradient(
                    stops: [
                        .init(color: input.tint.opacity(0.1), location: 0),
                        .init(color: input.tint.opacity(0.55), location: 0.5),
                        .init(color: input.tint, location: 1),
                    ], startPoint: .bottom, endPoint: .top
                )
                .overlay {
                    if contrast != .increased { ModelPickerSparkle(isVertical: true) }
                }
                .mask(alignment: .bottom) { Rectangle().frame(height: length - y) }
                .clipShape(Self.shape)
            }
            ForEach(stops.indices, id: \.self) { stop in
                Circle()
                    .fill(theme.palette.textSecondary)
                    .opacity(stop > (index ?? -1) ? 0.7 : 0)
                    .frame(width: 3, height: 3)
                    .offset(
                        y: Self.position(of: stop, count: stops.count, length: length) - 1.5)
            }
            if let y {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.white)
                    .strokeBorder(
                        contrast == .increased ? theme.palette.textPrimary : input.tint,
                        lineWidth: isHovering || isDragging ? 2 : 1
                    )
                    .shadow(
                        color: input.tint.opacity(isDragging ? 0.6 : 0.3),
                        radius: isDragging ? 5 : 2
                    )
                    .frame(width: Self.line, height: Self.thumb)
                    .scaleEffect(isDragging && !reduceMotion ? 1.08 : 1)
                    .offset(y: y - Self.thumb / 2)
            }
        }
        .animation(input.motion(reduceMotion), value: index)
        .animation(RafuMotion.pressRelease, value: isDragging)
        .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
    }

    /// The centre of a stop from the top. The lowest level is at the bottom.
    nonisolated static func position(of stop: Int, count: Int, length: CGFloat) -> CGFloat {
        length - ModelPickerEffortSlider.position(of: stop, count: count, width: length)
    }

    /// The stop nearest to `y`, also when the pointer is past an end.
    nonisolated static func stop(at y: CGFloat, count: Int, length: CGFloat) -> Int? {
        ModelPickerEffortSlider.stop(at: length - y, count: count, width: length)
    }
}
