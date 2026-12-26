import SwiftUI

/// A note with no text: the pocket with three pages, and a start for each
/// common block. The pages spread below the pointer.
struct CanvasNoteEmptyView: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @State private var isHovering = false
    let layout: CanvasNoteLayout
    /// Edit mode has its own text line above, with the caret.
    var showsPlaceholder = true
    let start: (CanvasNoteBlockKind) -> Void

    static let placeholder = "Type / for blocks"

    private static let tiles: [(String, CanvasNoteIcon, CanvasNoteBlockKind)] = [
        ("To-do list", .task, .task), ("Heading", .text, .heading2),
        ("Bulleted list", .bullets, .bullets), ("Image", .image, .image),
        ("Diagram", .diagram, .diagram),
    ]

    var body: some View {
        let isCard = layout.gutter < 20
        VStack(alignment: .leading, spacing: 0) {
            if showsPlaceholder {
                Text(Self.placeholder)
                    .font(Font(layout.font()))
                    .foregroundStyle(theme.palette.textMuted)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .center, spacing: isCard ? 12 : 22) {
                CanvasNotePocket(isOpen: isHovering)
                    .scaleEffect(isCard ? 0.72 : 1)
                    .frame(width: isCard ? 70 : 96, height: isCard ? 58 : 78)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Nothing here yet")
                        .font(.rafuReading(15, weight: .semibold, design: .serif))
                        .foregroundStyle(theme.palette.textPrimary)
                    hint.padding(.top, 2)
                    HStack(spacing: 4) {
                        ForEach(Self.tiles, id: \.0) { title, icon, kind in
                            CanvasNoteTile(title: title, icon: icon) { start(kind) }
                        }
                    }
                    .padding(.top, 9)
                }
            }
            .padding(.top, showsPlaceholder ? (isCard ? 10 : 20) : 0)
            .onHover { isHovering = $0 }
        }
        .padding(.leading, layout.leading).padding(.trailing, layout.trailing)
        .padding(.vertical, layout.top)
        .frame(maxWidth: CanvasNoteLayout.maximumWidth, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }

    private static let hintText = CanvasNoteInline(
        "Type to start, or press `/` for blocks. Paste or drop an image.", baseURL: nil)

    @ViewBuilder private var hint: some View {
        if let inline = Self.hintText {
            let font = NSFont.systemFont(ofSize: 12 * typeScale)
            CanvasNoteInlineText(
                inline: inline,
                look: CanvasNoteTextLook(
                    font: font, boldFont: font, italicFont: font,
                    codeFont: .monospacedSystemFont(ofSize: 11 * typeScale, weight: .semibold),
                    lineHeight: 1.45, color: theme.palette.textSecondary),
                nodeIcons: [:], codeLine: theme.palette.borderStrong)
        }
    }
}

private struct CanvasNoteTile: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let title: String
    let icon: CanvasNoteIcon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CanvasNoteIconView(icon: icon, size: 15)
                .foregroundStyle(isHovering ? theme.palette.accent : theme.palette.textSecondary)
                .frame(width: 28, height: 28)
                .background(isHovering ? theme.palette.hover : .clear, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(
                        isHovering ? theme.palette.accent : theme.palette.borderSubtle,
                        lineWidth: 1)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct CanvasNotePocket: View {
    @Environment(\.rafuTheme) private var theme
    let isOpen: Bool

    var body: some View {
        let palette = theme.palette
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(
                    LinearGradient(
                        colors: [
                            palette.textPrimary.mix(with: palette.violet, by: 0.2),
                            palette.textPrimary.mix(with: palette.appBackground, by: 0.45),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .opacity(0.22)
                .frame(width: 84, height: 68).offset(x: 6, y: 4)
            page.rotationEffect(.degrees(isOpen ? -13 : -7))
                .offset(x: isOpen ? 10 : 14, y: isOpen ? -3 : 0)
            page.offset(x: 28, y: isOpen ? -1 : 3)
            page.rotationEffect(.degrees(isOpen ? 12 : 6))
                .offset(x: isOpen ? 46 : 42, y: isOpen ? 4 : 6)
            UnevenRoundedRectangle(
                topLeadingRadius: 11, bottomLeadingRadius: 13, bottomTrailingRadius: 13,
                topTrailingRadius: 11
            )
            .fill(
                LinearGradient(
                    colors: [palette.accent.opacity(0.34), palette.violet.opacity(0.30)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 11, bottomLeadingRadius: 13, bottomTrailingRadius: 13,
                    topTrailingRadius: 11
                )
                .strokeBorder(palette.textPrimary.opacity(0.22), lineWidth: 1)
            }
            .frame(width: 96, height: 46).offset(y: 32)
        }
        .frame(width: 96, height: 78, alignment: .topLeading)
        .rafuAnimateOnce(.easeOut(duration: 0.3), reduced: nil, value: isOpen)
        .accessibilityHidden(true)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 5) {
            Rectangle().fill(theme.palette.accent).frame(width: 16, height: 3)
                .padding(.bottom, 2)
            Rectangle().fill(theme.palette.borderSubtle).frame(width: 26, height: 3)
            Rectangle().fill(theme.palette.borderSubtle).frame(width: 20, height: 3)
        }
        .padding(.leading, 8).padding(.top, 10)
        .frame(width: 44, height: 56, alignment: .topLeading)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
        }
    }
}
