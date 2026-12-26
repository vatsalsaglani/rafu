import SwiftUI

/// The effort as a small slider with one stop for each step. The word of the
/// step is always there, so the place and the colour are not the only signs.
struct ModelPickerEffortSlider: View {
    let input: EffortControlInput

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var isDragging = false
    @State private var isHovering = false

    private nonisolated static let thumb: CGFloat = 16
    private static let line: CGFloat = 22
    private static let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    init(input: EffortControlInput) { self.input = input }

    init(
        steps: [String], chosen: String?, unlisted: String?, tint: Color, isPointerChange: Bool,
        preview: @escaping (String?) -> Void, choose: @escaping (String) -> Void
    ) {
        input = EffortControlInput(
            levels: EffortLevels(steps: steps, chosen: chosen, unlisted: unlisted), tint: tint,
            isPointerChange: isPointerChange, preview: preview, choose: choose, commit: nil)
    }

    private var stops: [String] { input.levels.stops }
    private var index: Int? { input.levels.index }
    private var tint: Color { input.tint }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            EffortHeader(input: input)
            GeometryReader { slider(width: $0.size.width) }
                .frame(height: Self.line)
                .effortControlElement(input, cornerRadius: 7)
            if stops.count > 1 {
                HStack {
                    Text("Faster")
                    Spacer()
                    Text("Smarter")
                }
                .font(.rafu(10))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .opacity(input.levels.isEnabled ? 1 : 0.6)
    }

    private func slider(width: CGFloat) -> some View {
        let x = index.map { Self.position(of: $0, count: stops.count, width: width) }
        return ZStack(alignment: .leading) {
            Self.shape
                .fill(theme.palette.borderStrong.opacity(contrast == .increased ? 0.7 : 0.3))
            if let x {
                // It has the full width, so the colour gets stronger to the right.
                LinearGradient(
                    stops: [
                        .init(color: tint.opacity(0.1), location: 0),
                        .init(color: tint.opacity(0.55), location: 0.5),
                        .init(color: tint, location: 1),
                    ], startPoint: .leading, endPoint: .trailing
                )
                .overlay {
                    if contrast != .increased { ModelPickerSparkle() }
                }
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
                .clipShape(Self.shape)
            }
            ForEach(stops.indices, id: \.self) { stop in
                Circle()
                    .fill(theme.palette.textSecondary)
                    .opacity(stop > (index ?? -1) ? 0.7 : 0)
                    .frame(width: 3, height: 3)
                    .offset(
                        x: Self.position(of: stop, count: stops.count, width: width) - 1.5)
            }
            if let x {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.white)
                    .strokeBorder(
                        contrast == .increased ? theme.palette.textPrimary : tint,
                        lineWidth: isHovering || isDragging ? 2 : 1
                    )
                    .shadow(color: tint.opacity(isDragging ? 0.6 : 0.3), radius: isDragging ? 5 : 2)
                    .frame(width: Self.thumb, height: Self.line)
                    .scaleEffect(isDragging && !reduceMotion ? 1.08 : 1)
                    .offset(x: x - Self.thumb / 2)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(input.motion(reduceMotion), value: index)
        .animation(RafuMotion.pressRelease, value: isDragging)
        .animation(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, value: isHovering)
        .contentShape(.rect)
        .onHover { isHovering = $0 && !stops.isEmpty }
        .effortStopDrag(input, isDragging: $isDragging) {
            Self.stop(at: $0.x, count: stops.count, width: width)
        }
    }

    /// The centre of a stop. The thumb stays inside the line at each end.
    nonisolated static func position(of stop: Int, count: Int, width: CGFloat) -> CGFloat {
        let inset = thumb / 2
        guard count > 1 else { return inset }
        return inset + (width - 2 * inset) * CGFloat(stop) / CGFloat(count - 1)
    }

    /// The stop nearest to `x`, also when the pointer is past an end.
    nonisolated static func stop(at x: CGFloat, count: Int, width: CGFloat) -> Int? {
        guard count > 0, width > thumb else { return nil }
        let share = (x - thumb / 2) / (width - thumb)
        return min(max(Int((share * CGFloat(count - 1)).rounded()), 0), count - 1)
    }
}
