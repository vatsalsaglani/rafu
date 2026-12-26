import AppKit
import SwiftUI

/// The inline Markdown of one block as runs, made one time when the note
/// changes. `==text==` is a highlight; the rest is what Foundation's parser
/// (cmark-gfm) knows.
nonisolated struct CanvasNoteInline: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        var text: String
        var isBold = false
        var isItalic = false
        var isCode = false
        var isStruck = false
        var isHighlighted = false
        var link: URL?
        /// The agent or card that a `rafu://node/` link names.
        var node: UUID?
    }

    var runs: [Run]
    var plain: String { runs.map(\.text).joined() }

    /// Nil when the text has a picture or HTML: MarkdownUI draws that.
    init?(_ markdown: String, baseURL: URL?) {
        // The inline parser keeps line breaks; in Markdown only a line that
        // ends in two spaces or a backslash breaks.
        let lines = markdown.components(separatedBy: .newlines)
        var source = ""
        for (index, line) in lines.enumerated() {
            let isLast = index == lines.count - 1
            let text = line.trimmingCharacters(in: .whitespaces)
            if isLast {
                source += text
            } else if line.hasSuffix("  ") {
                source += text + Self.hardBreak
            } else if line.hasSuffix("\\") {
                source += text.dropLast() + Self.hardBreak
            } else {
                source += text + " "
            }
        }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        guard
            let parsed = try? AttributedString(markdown: source, options: options, baseURL: baseURL)
        else {
            runs = [Run(text: markdown)]
            return
        }
        var runs: [Run] = []
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            guard run.imageURL == nil, !intent.contains(.inlineHTML) else { return nil }
            var item = Run(
                text: String(parsed[run.range].characters)
                    .replacingOccurrences(of: Self.hardBreak, with: "\n"))
            item.isBold = intent.contains(.stronglyEmphasized)
            item.isItalic = intent.contains(.emphasized)
            item.isCode = intent.contains(.code)
            item.isStruck = intent.contains(.strikethrough)
            item.link = run.link
            item.node = run.link.flatMap(CanvasNoteMentionTarget.node)
            runs.append(item)
        }
        self.runs = Self.highlighted(runs)
    }

    /// U+2028, which no parser takes for the end of the text.
    private static let hardBreak = "\u{2028}"

    /// Takes out each pair of `==` with text between them, also over runs.
    private static func highlighted(_ runs: [Run]) -> [Run] {
        guard runs.contains(where: { !$0.isCode && $0.text.contains("==") }) else { return runs }
        struct Mark {
            let run: Int
            let offset: Int
        }
        let texts = runs.map { Array($0.text) }
        var marks: [Mark] = []
        for (index, text) in texts.enumerated() where !runs[index].isCode {
            var offset = 0
            while offset + 1 < text.count {
                if text[offset] == "=", text[offset + 1] == "=" {
                    var end = offset
                    while end < text.count, text[end] == "=" { end += 1 }
                    if end - offset == 2 { marks.append(Mark(run: index, offset: offset)) }
                    offset = end
                } else {
                    offset += 1
                }
            }
        }
        // An opening mark has text after it and no letter before it, a closing
        // one the reverse. `a==b` is code that somebody typed as text.
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        var pairs: [(Mark, Mark)] = []
        var open: Mark?
        for mark in marks {
            let text = texts[mark.run]
            if let start = open {
                let next = mark.offset + 2
                let isTight =
                    mark.offset > 0
                    ? !text[mark.offset - 1].isWhitespace : mark.run > start.run
                if isTight, next >= text.count || !isWord(text[next]) {
                    pairs.append((start, mark))
                    open = nil
                }
            } else {
                let next = mark.offset + 2
                if mark.offset == 0 || !isWord(text[mark.offset - 1]),
                    next < text.count ? !text[next].isWhitespace : mark.run + 1 < runs.count
                {
                    open = mark
                }
            }
        }
        guard !pairs.isEmpty else { return runs }
        var result: [Run] = []
        var isOn = false
        var waiting = pairs.flatMap { [$0.0, $0.1] }[...]
        for (index, run) in runs.enumerated() {
            var start = 0
            func add(to end: Int) {
                guard end > start else { return }
                var part = run
                part.text = String(texts[index][start..<end])
                part.isHighlighted = isOn
                result.append(part)
            }
            while let mark = waiting.first, mark.run == index {
                add(to: mark.offset)
                start = mark.offset + 2
                isOn.toggle()
                waiting.removeFirst()
            }
            add(to: texts[index].count)
        }
        return result
    }
}

// MARK: - Drawing

/// What is drawn behind a run.
nonisolated struct CanvasNoteMark: TextAttribute {
    enum Kind: Equatable, Sendable { case code, highlight, node }
    let kind: Kind
}

/// Draws the box of inline code, the highlight and the capsule of a link to
/// an agent behind the text. The text keeps its selection and its links.
struct CanvasNoteMarkRenderer: TextRenderer {
    let codeFill: Color
    let codeLine: Color
    let highlight: Color
    let nodeFill: Color
    let nodeLine: [Color]

    init(palette: RafuThemePalette, codeLine: Color? = nil) {
        codeFill = palette.elevatedBackground
        self.codeLine = codeLine ?? palette.borderSubtle
        highlight = CanvasNoteColors(palette: palette).highlight
        nodeFill = palette.elevatedBackground
        nodeLine = [palette.accent, palette.violet]
    }

    var displayPadding: EdgeInsets { .init(top: 3, leading: 6, bottom: 3, trailing: 6) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var boxes: [(kind: CanvasNoteMark.Kind, rect: CGRect)] = []
            for run in line {
                guard let mark = run[CanvasNoteMark.self] else { continue }
                let rect = run.typographicBounds.rect
                if let last = boxes.last, last.kind == mark.kind, rect.minX - last.rect.maxX < 0.5 {
                    boxes[boxes.count - 1].rect = last.rect.union(rect)
                } else {
                    boxes.append((mark.kind, rect))
                }
            }
            for box in boxes {
                switch box.kind {
                case .code:
                    let path = Path(
                        roundedRect: box.rect.insetBy(dx: -3, dy: 0.5), cornerRadius: 4)
                    context.fill(path, with: .color(codeFill))
                    context.stroke(path, with: .color(codeLine), lineWidth: 1)
                case .highlight:
                    context.fill(
                        Path(roundedRect: box.rect.insetBy(dx: -1.5, dy: 0), cornerRadius: 3),
                        with: .color(highlight))
                case .node:
                    let rect = box.rect.insetBy(dx: -4, dy: -1)
                    let path = Path(roundedRect: rect, cornerRadius: rect.height / 2)
                    context.fill(path, with: .color(nodeFill))
                    context.stroke(
                        path,
                        with: .linearGradient(
                            Gradient(colors: nodeLine),
                            startPoint: CGPoint(x: rect.minX, y: rect.minY),
                            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)), lineWidth: 1)
                }
            }
            context.draw(line)
        }
    }
}

/// The font and the colour of a line of text in Read mode.
struct CanvasNoteTextLook {
    var font: NSFont
    var boldFont: NSFont
    var italicFont: NSFont
    var codeFont: NSFont
    var lineHeight: CGFloat
    var color: Color
    var isStruck = false
    var kerning: CGFloat = 0
}

/// One paragraph, heading or list item of a note.
struct CanvasNoteInlineText: View {
    @Environment(\.rafuTheme) private var theme
    let inline: CanvasNoteInline
    let look: CanvasNoteTextLook
    let nodeIcons: [UUID: ConductorCLIID]

    var body: some View {
        let extra = CanvasNoteLayout.extraLine(look.font, height: look.lineHeight)
        text
            .textRenderer(CanvasNoteMarkRenderer(palette: theme.palette))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2 + 1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: Text {
        inline.runs.reduce(Text(verbatim: "")) { $0 + piece($1) }
            .foregroundStyle(look.color)
            .kerning(look.kerning)
    }

    private func piece(_ run: CanvasNoteInline.Run) -> Text {
        var part = AttributedString(run.text)
        if let node = run.node {
            part.link = run.link
            part.foregroundColor = theme.palette.textPrimary
            part.font = Font(
                NSFont.systemFont(ofSize: look.font.pointSize * 0.92, weight: .semibold))
            let label = Text(part)
            guard let cli = nodeIcons[node], let mark = Self.mark(cli, look.font.pointSize) else {
                return label.customAttribute(CanvasNoteMark(kind: .node))
            }
            // The mark takes the place of the sign.
            var name = part
            if name.characters.first == "@" { name.characters.removeFirst() }
            return
                (Text(Image(nsImage: mark)).font(Font(look.font))
                .baselineOffset(-look.font.pointSize * 0.12)
                + Text(verbatim: "\u{2009}").font(Font(look.font)) + Text(name))
                .customAttribute(CanvasNoteMark(kind: .node))
        }
        if run.isCode {
            part.font = Font(look.codeFont)
        } else if run.isBold, run.isItalic {
            part.font = Font(CanvasNoteLayout.italic(look.boldFont))
        } else {
            part.font = Font(
                run.isBold ? look.boldFont : (run.isItalic ? look.italicFont : look.font))
        }
        if run.isStruck || look.isStruck { part.strikethroughStyle = .single }
        if let link = run.link {
            part.link = link
            part.foregroundColor = theme.palette.info
            part.underlineStyle = .single
        }
        if run.isHighlighted {
            return Text(part).customAttribute(CanvasNoteMark(kind: .highlight))
        }
        return run.isCode ? Text(part).customAttribute(CanvasNoteMark(kind: .code)) : Text(part)
    }

    private static var marks: [String: NSImage] = [:]

    /// The mark of the program at the size of the text beside it.
    private static func mark(_ cli: ConductorCLIID, _ size: CGFloat) -> NSImage? {
        let side = (size * 0.79).rounded()
        let key = "\(cli.rawValue)-\(side)"
        if let image = marks[key] { return image }
        guard let source = ConductorCLIIcons.icon(for: cli).assetName
            .flatMap(FileIconAssets.templateImage(named:)) else { return nil }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
        image.isTemplate = true
        marks[key] = image
        return image
    }
}
