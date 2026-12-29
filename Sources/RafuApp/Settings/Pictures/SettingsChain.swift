import SwiftUI

/// One box of a chain: a thing that Rafu does, and whether it can happen now.
nonisolated struct SettingsChainStep: Hashable, Sendable, Identifiable {
    let title: String
    let text: String
    /// The state now, in a few words.
    let state: String
    let isReady: Bool

    var id: String { title }
    var words: String { "\(title): \(state)" }
}

/// Boxes side by side, for example the features that use a provider. A box
/// with a green edge and a check is ready now.
struct SettingsChainDrawing: View {
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    let steps: [SettingsChainStep]

    var body: some View {
        let columns = Self.columns(steps.count, isNarrow: isNarrow, scale: scale)
        Grid(horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(Array(stride(from: 0, to: steps.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(steps[start..<min(start + columns, steps.count)]) {
                        SettingsChainBox(step: $0)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Four boxes need two lines in a narrow window or with the largest text.
    nonisolated static func columns(_ count: Int, isNarrow: Bool, scale: CGFloat) -> Int {
        let isLargest = scale >= RafuInterfaceTextSize.larger.scale
        if isNarrow, isLargest { return count > 3 ? 2 : 1 }
        return count > 3 && (isNarrow || isLargest) ? 2 : max(count, 1)
    }
}

private struct SettingsChainBox: View {
    @Environment(\.rafuTheme) private var theme
    let step: SettingsChainStep

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            Text(step.title)
                .font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            Text(step.text)
                .font(.rafu(10.5))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: step.isReady ? "checkmark" : "minus.circle")
                    .font(.rafu(9, weight: .semibold))
                    .foregroundStyle(step.isReady ? theme.palette.success : theme.palette.textMuted)
                    .rafuFrame(width: 11, height: 11)
                Text(step.state)
                    .font(.rafu(10.5, weight: .medium))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(EdgeInsets(top: 5, leading: 7, bottom: 6, trailing: 7))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay {
            shape.strokeBorder(
                step.isReady ? theme.palette.success : theme.palette.borderSubtle,
                lineWidth: step.isReady ? 1.5 : 1)
        }
    }
}

/// A section that has a picture and no rows.
struct SettingsPictureSection<Picture: View>: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    @ViewBuilder let picture: Picture

    init(_ title: String, @ViewBuilder picture: () -> Picture) {
        self.title = title
        self.picture = picture()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
                .padding(.horizontal, 5)
                .accessibilityAddTraits(.isHeader)
            picture
        }
    }
}
