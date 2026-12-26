import Foundation

/// One block as Read mode draws it. Made one time when the note changes, so a
/// row does no parsing while it draws.
nonisolated struct CanvasNoteRow: Equatable, Identifiable, Sendable {
    enum Face: Equatable, Sendable {
        case heading(Int, isTitle: Bool)
        case paragraph
        case bullet
        case number(Int)
        case task(isDone: Bool, checkOffset: Int)
        case quote
        case callout(CanvasNoteCallout, name: String)
        case code
        case table
        case rule
        case picture(CanvasNotePicture)
    }

    /// The first source line. It is stable while the text above stays.
    var id: Int { startLine }
    /// The place in `CanvasNoteOutline.blocks`.
    let block: Int
    let startLine: Int
    let face: Face
    let depth: Int
    /// Nil when MarkdownUI draws `markdown`.
    let inline: CanvasNoteInline?
    let markdown: String
    /// Task boxes that MarkdownUI draws, in a quote.
    let firstTaskIndex: Int
    let taskCount: Int
    /// The space above, in points.
    let gap: CGFloat

    /// The number of source lines.
    let lineCount: Int

    /// `showsIcon`: the header shows the icon, so the title does not.
    static func rows(
        in source: String, layout: CanvasNoteLayout, baseURL: URL?, showsIcon: Bool = false
    ) -> [CanvasNoteRow] {
        let outline = CanvasNoteOutline(source)
        let text = source as NSString
        let tasks = CanvasNoteMarkdown.tasks(in: source)
        // The last number below each parent, while its list goes on.
        var counts: [Int?: Int] = [:]
        var rows: [CanvasNoteRow] = []
        for (index, block) in outline.blocks.enumerated() {
            var markdown = text.substring(with: block.ownRange)
            var face: Face
            var isInline = true
            func content() -> String {
                text.substring(
                    with: NSRange(
                        location: block.contentStart,
                        length: max(0, NSMaxRange(block.ownRange) - block.contentStart)))
            }
            switch block.kind {
            case .heading(let level):
                face = .heading(level, isTitle: index == 0 && level == 1)
                markdown = headingText(content())
                if showsIcon, face == .heading(1, isTitle: true),
                    let icon = CanvasNoteTitleIcon.find(in: "# " + markdown)
                {
                    markdown = (("# " + markdown) as NSString).substring(
                        from: icon.range.length)
                }
            case .paragraph:
                face = .paragraph
                if let picture = CanvasNotePicture(line: markdown), !picture.isVector,
                    picture.path.isEmpty
                        || picture.file(baseURL: baseURL, root: baseURL) != nil
                {
                    (face, isInline) = (.picture(picture), false)
                }
            case .bullet, .ordered, .task:
                markdown = dedented(content(), by: block.contentStart - block.range.location)
                isInline = !markdown.contains("\n") || isOneParagraph(markdown)
                switch block.kind {
                case .ordered:
                    // One list counts on, as in rendered Markdown.
                    let number = counts[block.parent].map { $0 + 1 } ?? block.number ?? 1
                    counts[block.parent] = number
                    face = .number(number)
                case .task(let isDone):
                    face = .task(isDone: isDone, checkOffset: block.checkOffset ?? 0)
                default: face = .bullet
                }
            case .quote, .callout:
                let lines = CanvasNoteMarkdown.lines(in: Array(markdown.utf16))
                let own = Array(markdown.utf16)
                var inner = lines.map {
                    String(
                        decoding: own[CanvasNoteLineMarker.quoteEnd(own, $0)..<$0.contentEnd],
                        as: UTF16.self)
                }
                if case .callout(let name) = block.kind {
                    inner.removeFirst()
                    face = .callout(CanvasNoteCallout(name), name: name)
                } else {
                    face = .quote
                }
                markdown = inner.joined(separator: "\n")
                isInline = isOneParagraph(markdown)
            case .code: (face, isInline) = (.code, false)
            case .table: (face, isInline) = (.table, false)
            case .rule: (face, isInline) = (.rule, false)
            }
            if block.kind != .ordered { counts[block.parent] = nil }
            var gap: CGFloat = rows.isEmpty ? 0 : 1
            if !rows.isEmpty {
                if case .heading(let level, _) = face { gap = layout.space(above: level) }
                if case .heading(_, isTitle: true) = rows[rows.count - 1].face { gap = max(gap, 4) }
            }
            let inside = tasks.filter { block.startLine <= $0.line && $0.line < block.endLine }
            rows.append(
                CanvasNoteRow(
                    block: index, startLine: block.startLine, face: face, depth: block.depth,
                    inline: isInline ? CanvasNoteInline(markdown, baseURL: baseURL) : nil,
                    markdown: markdown, firstTaskIndex: inside.first?.index ?? 0,
                    taskCount: inside.count, gap: gap,
                    lineCount: block.endLine - block.startLine))
        }
        return rows
    }

    /// Without the closing `##` or the line below it that makes a heading.
    private static func headingText(_ text: String) -> String {
        var line = text.components(separatedBy: .newlines)[0].trimmingCharacters(in: .whitespaces)
        let hashes = line.reversed().prefix { $0 == "#" }.count
        if hashes > 0 {
            let rest = line.dropLast(hashes)
            if rest.isEmpty || rest.last == " " {
                line = rest.trimmingCharacters(in: .whitespaces)
            }
        }
        return line
    }

    private static func dedented(_ text: String, by width: Int) -> String {
        let lines = text.components(separatedBy: "\n")
        return lines.enumerated().map { index, line in
            guard index > 0 else { return line }
            let spaces = line.prefix { $0 == " " }.count
            return String(line.dropFirst(min(spaces, width)))
        }.joined(separator: "\n")
    }

    private static func isOneParagraph(_ markdown: String) -> Bool {
        let blocks = CanvasNoteMarkdown.blocks(in: markdown)
        return blocks.isEmpty || blocks.count == 1 && blocks[0].kind == .paragraph
    }
}

/// Where a dragged block lands. Pure, for both modes.
nonisolated enum CanvasNoteDrop {
    /// The gap that is nearest to `y`: 0 is above the first block. `frames` are
    /// the blocks from top to bottom.
    static func gap(at y: CGFloat, frames: [ClosedRange<CGFloat>]) -> Int {
        frames.firstIndex { y < ($0.lowerBound + $0.upperBound) / 2 } ?? frames.count
    }

    /// The place after the move. A gap beside the block itself changes nothing.
    static func place(gap: Int, from: Int) -> Int { gap > from ? gap - 1 : gap }
}
