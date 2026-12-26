import SwiftUI

extension EnvironmentValues {
    /// The look of the preview, for the stand-ins of the editor and a terminal.
    @Entry var previewValues = AppearanceValues()
}

/// The editor font at the size in effect. `points` nil: the size of the theme.
private struct PreviewCodeFont {
    let font: NSFont
    let lineSpacing: CGFloat

    init(theme: RafuTheme, points: Double?, lineHeight: CGFloat) {
        let own = theme.resolvedEditorFont()
        font = points.flatMap { NSFont(descriptor: own.fontDescriptor, size: $0) } ?? own
        let natural = ceil(font.ascender) + ceil(-font.descender) + font.leading
        lineSpacing = max(0, (font.pointSize * lineHeight - natural).rounded())
    }
}

/// Stands in for a live terminal: the theme's font and colours, no process.
struct PreviewTerminalText: View {
    nonisolated struct Part {
        enum Tone { case plain, dim, agent, violet, success }
        let text: String
        let tone: Tone
        init(_ text: String, _ tone: Tone = .plain) {
            self.text = text
            self.tone = tone
        }
    }

    let lines: [[Part]]
    var hasCursor = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.previewValues) private var appearance

    var body: some View {
        let code = PreviewCodeFont(
            theme: theme, points: appearance.terminalFontSize ?? appearance.codeFontSize,
            lineHeight: 1.45)
        VStack(alignment: .leading, spacing: code.lineSpacing) {
            ForEach(lines.indices, id: \.self) { index in
                HStack(spacing: 0) {
                    line(lines[index])
                    if hasCursor, index == lines.indices.last {
                        Rectangle().fill(theme.palette.accent)
                            .frame(
                                width: code.font.pointSize * 0.6, height: code.font.pointSize * 1.15
                            )
                    }
                }
            }
        }
        .font(Font(code.font))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // The real terminal cuts a long line at its edge.
        .frame(
            minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(theme.palette.editorBackground)
        .clipped()
    }

    private func line(_ parts: [Part]) -> Text {
        // An empty line keeps its height.
        guard !parts.isEmpty else { return Text(" ") }
        return parts.reduce(Text("")) { text, part in
            Text("\(text)\(Text(part.text).foregroundStyle(color(part.tone)))")
        }
    }

    private func color(_ tone: Part.Tone) -> Color {
        switch tone {
        case .plain: theme.palette.textPrimary
        case .dim: theme.palette.textMuted
        case .agent: theme.palette.accent
        case .violet: theme.palette.violet
        case .success: theme.palette.success
        }
    }
}

/// The terminal of an agent that waits for an approval.
struct PreviewApprovalText: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let palette = theme.palette
        VStack(alignment: .leading, spacing: 0) {
            PreviewTerminalText(lines: [
                [.init("•", .dim), .init(" I must run the focused tests.")]
            ])
            HStack(spacing: 8) {
                Text("swift test --filter EdgeLayer")
                    .font(.rafu(11, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("Allow")
                    .font(.rafu(11, weight: .semibold))
                    .foregroundStyle(palette.appBackground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(palette.warning, in: .rect(cornerRadius: 6))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .background(palette.editorBackground)
    }
}

/// Stands in for the live editor: sample code with the app's own highlighter.
struct PreviewEditorText: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.previewValues) private var appearance
    @State private var lines: [AttributedString] = []

    var body: some View {
        let code = PreviewCodeFont(
            theme: theme, points: appearance.codeFontSize,
            lineHeight: theme.editorLineHeightMultiple)
        let size = code.font.pointSize
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                let number = PreviewText.firstLine + index
                let isCurrent = number == PreviewText.currentLine
                HStack(spacing: 0) {
                    Text(verbatim: "\(number)")
                        .foregroundStyle(
                            isCurrent
                                ? theme.palette.gutterActiveForeground
                                : theme.palette.gutterForeground
                        )
                        .padding(.trailing, size * 1.05)
                        .frame(width: size * 3.4, alignment: .trailing)
                    Text(lines[index]).fixedSize()
                    Spacer(minLength: 0)
                }
                .padding(.vertical, code.lineSpacing / 2)
                .background(isCurrent ? theme.palette.lineHighlight : .clear)
            }
        }
        .font(Font(code.font))
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
        .frame(
            minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
            alignment: .topLeading
        )
        .rafuDeckFill(theme.palette.editorBackground, .content)
        .clipped()
        .onChange(of: theme.name, initial: true) { lines = Self.highlight(theme) }
    }

    private static func highlight(_ theme: RafuTheme) -> [AttributedString] {
        let whole = TreeSitterCodeSyntaxHighlighter.attributedString(
            code: PreviewText.code, language: "swift", theme: theme)
        let text = whole.string as NSString
        var lines: [AttributedString] = []
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: text.length), options: .byLines
        ) { _, range, _, _ in
            let line = NSMutableAttributedString(
                attributedString: whole.attributedSubstring(from: range))
            // The view sets the font: its size is an option.
            line.removeAttribute(.font, range: NSRange(location: 0, length: line.length))
            line.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: line.length))
            lines.append(AttributedString(line))
        }
        return lines
    }
}
