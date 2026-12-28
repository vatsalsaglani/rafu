import RafuCore
import SwiftUI

/// The buttons of the prototype: 26 pt high, one strong button for each page.
struct WhatsNewButton: View {
    private let title: String
    private let icon: String?
    private let isStrong: Bool
    private let action: () -> Void

    init(
        _ title: String, icon: String? = nil, isStrong: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isStrong = isStrong
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(title)
            }
        }
        .buttonStyle(WhatsNewButtonStyle(isStrong: isStrong))
        .rafuKeepsWidth()
    }
}

private struct WhatsNewButtonStyle: ButtonStyle {
    let isStrong: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isStrong: isStrong)
    }

    private struct StyleBody: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @Environment(\.rafuReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var isHovering = false
        let configuration: Configuration
        let isStrong: Bool

        var body: some View {
            let palette = theme.palette
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            configuration.label
                .font(.rafu(12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(isStrong ? palette.onAccent : palette.textPrimary)
                .padding(.horizontal, 11)
                .rafuFrame(minHeight: 26)
                .background(fill(palette), in: shape)
                .overlay {
                    if !isStrong {
                        shape.strokeBorder(
                            contrast == .increased ? palette.borderStrong : palette.borderSubtle)
                    }
                }
                .overlay {
                    if isFocused {
                        shape.inset(by: -3).strokeBorder(palette.focusRing, lineWidth: 2)
                    }
                }
                .contentShape(shape)
                .onHover { isHovering = $0 }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .rafuAnimateOnce(
                    .timingCurve(0.23, 1, 0.32, 1, duration: 0.14), reduced: nil,
                    value: configuration.isPressed)
        }

        private func fill(_ palette: RafuThemePalette) -> Color {
            if isStrong { return isHovering ? palette.accentHover : palette.accent }
            return isHovering ? palette.hover : palette.elevatedBackground
        }
    }
}

/// The icon of one page.
struct WhatsNewPageButton: View {
    let feature: WhatsNewContent.Feature
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { RafuGlyphImage(RafuGlyph(whatsNew: feature.symbol)) }
            .buttonStyle(WhatsNewPageButtonStyle(isCurrent: isCurrent))
            .help(feature.name)
            .accessibilityLabel(feature.name)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct WhatsNewPageButtonStyle: ButtonStyle {
    let isCurrent: Bool

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, isCurrent: isCurrent)
    }

    private struct StyleBody: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isFocused) private var isFocused
        @State private var isHovering = false
        let configuration: Configuration
        let isCurrent: Bool

        var body: some View {
            let palette = theme.palette
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            configuration.label
                .font(.rafu(13, weight: .medium))
                .foregroundStyle(isCurrent ? palette.accent : palette.textSecondary)
                .rafuFrame(width: 28, height: 26)
                .background(
                    isCurrent ? palette.selection : isHovering ? palette.hover : .clear, in: shape
                )
                .overlay {
                    if isFocused { shape.strokeBorder(palette.focusRing, lineWidth: 2) }
                }
                .contentShape(shape)
                .onHover { isHovering = $0 }
        }
    }
}

struct WhatsNewLink: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).underline(isHovering)
                .foregroundStyle(theme.palette.accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(.isLink)
    }
}

/// "beta-ish*", a little crooked.
struct WhatsNewTag: View {
    @Environment(\.rafuTheme) private var theme
    let text: String

    var body: some View {
        Text(text)
            .font(.rafu(11, weight: .semibold))
            .foregroundStyle(theme.palette.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(
                    theme.palette.accent, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .rotationEffect(.degrees(-3))
    }
}

nonisolated extension RafuGlyph {
    /// `rafu:<name>` is a mark in `Resources/RafuGlyphs`, else an SF Symbol.
    init(whatsNew symbol: String) {
        let mark = "rafu:"
        self =
            symbol.hasPrefix(mark)
            ? .custom(String(symbol.dropFirst(mark.count))) : .system(symbol)
    }
}
