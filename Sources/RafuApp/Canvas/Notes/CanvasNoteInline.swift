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

extension EnvironmentValues {
    /// The cards of the board of the note. Nil: not known, so each link is good.
    @Entry var canvasNoteBoardNodes: Set<UUID>?
}

// MARK: - Drawing

/// What is drawn behind a run.
nonisolated struct CanvasNoteMark: TextAttribute {
    enum Kind: Equatable, Sendable { case code, highlight, node, missing, selection }
    let kind: Kind
    /// The last character, which has the space on its right.
    var isEnd = false
    /// The words for the pointer on a link to an agent or a card.
    var help: String?
    var link: URL?

    /// The space between the text and the edge of its box.
    static func inset(_ kind: Kind) -> CGFloat {
        switch kind {
        case .code: 4
        case .node: 7
        case .highlight: 1.5
        case .selection, .missing: 0
        }
    }
}

/// Draws the box of inline code, the highlight and the capsule of a link to
/// an agent behind the text. The text keeps its selection and its links.
struct CanvasNoteMarkRenderer: TextRenderer {
    let codeFill: Color
    let codeLine: Color
    let highlight: Color
    let selection: Color
    let nodeFill: Color
    let nodeLine: [Color]

    init(palette: RafuThemePalette, codeLine: Color? = nil) {
        codeFill = palette.elevatedBackground
        self.codeLine = codeLine ?? palette.borderSubtle
        highlight = CanvasNoteColors(palette: palette).highlight
        selection = palette.info.opacity(0.32)
        nodeFill = palette.elevatedBackground
        nodeLine = [palette.accent, palette.violet]
    }

    var displayPadding: EdgeInsets { .init(top: 3, leading: 8, bottom: 3, trailing: 8) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var boxes: [(kind: CanvasNoteMark.Kind, rect: CGRect)] = []
            for run in line {
                guard let mark = run[CanvasNoteMark.self] else { continue }
                var rect = run.typographicBounds.rect
                if mark.isEnd { rect.size.width -= CanvasNoteInlineText.space(mark.kind) }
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
                        roundedRect: box.rect.insetBy(dx: -CanvasNoteMark.inset(.code), dy: 0.5),
                        cornerRadius: 4)
                    context.fill(path, with: .color(codeFill))
                    context.stroke(path, with: .color(codeLine), lineWidth: 1)
                case .highlight:
                    context.fill(
                        Path(roundedRect: box.rect.insetBy(dx: -1.5, dy: 0), cornerRadius: 3),
                        with: .color(highlight))
                case .selection:
                    context.fill(Path(box.rect), with: .color(selection))
                case .missing: break
                case .node:
                    let rect = box.rect.insetBy(dx: -CanvasNoteMark.inset(.node), dy: -1)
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
    @Environment(\.canvasNoteSampleSelection) private var sample
    @Environment(\.canvasNoteFormatBar) private var showsFormatBar
    @Environment(\.canvasNoteBoardNodes) private var boardNodes
    @Environment(\.openURL) private var openURL
    let inline: CanvasNoteInline
    let look: CanvasNoteTextLook
    let nodeIcons: [UUID: ConductorCLIID]
    /// The edge of inline code; nil for the normal one.
    var codeLine: Color?

    var body: some View {
        let extra = CanvasNoteLayout.extraLine(look.font, height: look.lineHeight)
        let runs = shownRuns
        text(runs)
            .textRenderer(CanvasNoteMarkRenderer(palette: theme.palette, codeLine: codeLine))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2 + 1)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                if inline.runs.contains(where: { $0.node != nil }) { nodeHelp(layouts) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if showsFormatBar, let sample, runs.contains(where: { $0.text == sample }) {
                    sampleBar(sample)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if sample != nil, let query = sampleQuery { sampleMenu(query) }
            }
    }

    /// In the preview, a line such as `/he` shows its menu.
    private var sampleQuery: String? {
        let text = inline.plain
        return text.hasPrefix("/") ? String(text.dropFirst()) : nil
    }

    private func sampleMenu(_ query: String) -> some View {
        CanvasNoteMenuView(
            model: CanvasNoteMenuModel(
                kind: .slash, items: CanvasNoteMenuItem.filtered(query), pick: { _ in })
        )
        .frame(height: 0, alignment: .top)
        .offset(y: 4)
    }

    /// In the preview, the sample words are a run of their own.
    private var shownRuns: [CanvasNoteInline.Run] {
        guard let sample, let index = inline.runs.firstIndex(where: { $0.text.contains(sample) }),
            let range = inline.runs[index].text.range(of: sample)
        else { return inline.runs }
        let run = inline.runs[index]
        var runs = inline.runs
        let parts = [run.text[..<range.lowerBound], run.text[range], run.text[range.upperBound...]]
        runs.replaceSubrange(
            index...index,
            with: parts.filter { !$0.isEmpty }.map { part in
                var piece = run
                piece.text = String(part)
                return piece
            })
        return runs
    }

    private func sampleBar(_ words: String) -> some View {
        let model = CanvasNoteBarModel(
            perform: { _ in }, showTurnMenu: {}, beginLink: {}, endLink: { _ in })
        let before = inline.plain.components(separatedBy: words)[0]
        let width = (before as NSString).size(withAttributes: [.font: look.font]).width
        return CanvasNoteSelectionBar(model: model)
            // Its lower edge is 6 points above the text.
            .frame(height: 0, alignment: .bottom)
            .offset(x: width, y: -6)
    }

    private func text(_ runs: [CanvasNoteInline.Run]) -> Text {
        runs.indices.reduce(Text(verbatim: "")) { text, index in
            let next = index + 1 < runs.count ? kind(runs[index + 1]) : nil
            return text + piece(runs[index], before: next)
        }
        .foregroundStyle(look.color)
        .kerning(look.kerning)
    }

    /// SwiftUI gives a link in a text no help of its own.
    private func nodeHelp(_ layouts: Text.LayoutKey.Value) -> some View {
        GeometryReader { geometry in
            ForEach(places(layouts, geometry)) { place in
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { if let link = place.link { openURL(link) } }
                    .pointerStyle(place.link == nil ? nil : .link)
                    .help(place.help)
                    .frame(width: place.frame.width, height: place.frame.height)
                    .offset(x: place.frame.minX, y: place.frame.minY)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Place: Identifiable {
        let id: Int
        var frame: CGRect
        let help: String
        let link: URL?
    }

    private func places(_ layouts: Text.LayoutKey.Value, _ geometry: GeometryProxy) -> [Place] {
        var result: [Place] = []
        for item in layouts {
            let origin = geometry[item.origin]
            for line in item.layout {
                for run in line {
                    guard let mark = run[CanvasNoteMark.self], let help = mark.help else {
                        continue
                    }
                    let frame = run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
                    if let last = result.last, last.help == help, last.link == mark.link,
                        abs(frame.minX - last.frame.maxX) < 0.5
                    {
                        result[result.count - 1].frame = last.frame.union(frame)
                    } else {
                        result.append(
                            Place(id: result.count, frame: frame, help: help, link: mark.link))
                    }
                }
            }
        }
        return result
    }

    private func isMissing(_ node: UUID) -> Bool { boardNodes?.contains(node) == false }

    private func kind(_ run: CanvasNoteInline.Run) -> CanvasNoteMark.Kind? {
        if let node = run.node { return isMissing(node) ? .missing : .node }
        if run.text == sample { return .selection }
        return run.isHighlighted ? .highlight : (run.isCode ? .code : nil)
    }

    /// The width that a box needs beside its text.
    static func space(_ kind: CanvasNoteMark.Kind) -> CGFloat {
        kind == .code || kind == .node ? CanvasNoteMark.inset(kind) + 0.5 : 0
    }

    /// The space of a box comes from the kerning of one character, so no
    /// character is added to the text that the user can copy.
    private func piece(_ run: CanvasNoteInline.Run, before next: CanvasNoteMark.Kind?) -> Text {
        let own = kind(run)
        let space = (own.map(Self.space) ?? 0) + (next.map(Self.space) ?? 0)
        guard space > 0, run.node == nil, run.text.count > 1 else {
            return styled(run, space: space, isEnd: true)
        }
        var head = run
        var tail = run
        head.text.removeLast()
        tail.text = String(run.text.suffix(1))
        return styled(head, space: 0, isEnd: false) + styled(tail, space: space, isEnd: true)
    }

    private func styled(_ run: CanvasNoteInline.Run, space: CGFloat, isEnd: Bool) -> Text {
        var part = AttributedString(run.text)
        if space > 0 { part.kern = space }
        if let node = run.node, isMissing(node) {
            if part.characters.first == "@" { part.characters.removeFirst() }
            part.font = Font(look.font)
            part.foregroundColor = theme.palette.textMuted
            return Text(part).customAttribute(
                CanvasNoteMark(kind: .missing, help: CanvasNoteNode.missingHelp))
        }
        if let node = run.node {
            let title = run.text.hasPrefix("@") ? String(run.text.dropFirst()) : run.text
            func pill(_ isEnd: Bool) -> CanvasNoteMark {
                CanvasNoteMark(
                    kind: .node, isEnd: isEnd, help: CanvasNoteNode.card.help(title),
                    link: run.link)
            }
            part.link = run.link
            part.foregroundColor = theme.palette.textPrimary
            part.font = Font(
                NSFont.systemFont(ofSize: look.font.pointSize * 0.92, weight: .semibold))
            part.kern = nil
            var name = part
            let cli = nodeIcons[node]
            // The mark takes the place of the sign.
            if cli != nil, name.characters.first == "@" { name.characters.removeFirst() }
            var last = AttributedString(name.characters.suffix(1))
            last.mergeAttributes(name.runs.first?.attributes ?? .init())
            last.kern = space
            if !name.characters.isEmpty { name.characters.removeLast() }
            let end = Text(last).customAttribute(pill(true))
            guard let cli, let mark = Self.mark(cli, look.font.pointSize) else {
                return Text(name).customAttribute(pill(false)) + end
            }
            return
                (Text(Image(nsImage: mark)).font(Font(look.font))
                .baselineOffset(-look.font.pointSize * 0.12)
                + Text(verbatim: "\u{2009}").font(Font(look.font)).kerning(2) + Text(name))
                .customAttribute(pill(false)) + end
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
            part.foregroundColor = CanvasNoteColors(palette: theme.palette).link
            part.underlineStyle = .single
        }
        guard let mark = kind(run) else { return Text(part) }
        return Text(part).customAttribute(CanvasNoteMark(kind: mark, isEnd: isEnd))
    }

    private static var marks: [String: NSImage] = [:]

    /// The mark of the program at the size of the text beside it.
    static func mark(_ cli: ConductorCLIID, _ size: CGFloat) -> NSImage? {
        let side = (size * 0.79).rounded()
        let key = "\(cli.rawValue)-\(side)"
        if let image = marks[key] { return image }
        guard
            let source = ConductorCLIIcons.icon(for: cli).assetName
                .flatMap(FileIconAssets.templateImage(named:))
        else { return nil }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
        image.isTemplate = true
        marks[key] = image
        return image
    }
}
