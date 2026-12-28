import Foundation

/// What the slash menu and "Turn into" can make.
nonisolated enum CanvasNoteBlockKind: String, CaseIterable, Sendable {
    case text, heading1, heading2, heading3, quote, callout, code, divider
    case task, bullets, numbers, table, diagram
    /// The frame that asks for a picture: `![]()`.
    case image

    var isListItem: Bool { self == .task || self == .bullets || self == .numbers }
}

/// Text commands on whole blocks: move, turn into, duplicate, delete, insert,
/// and Return in a list. Source in, one replacement out, so each command is
/// one undo step. A command changes only the lines it is about, and it
/// returns nil when it would break a block of the note.
nonisolated enum CanvasNoteBlockEdits {
    typealias Result = CanvasNoteFormatResult

    // MARK: Commands

    /// Moves the block at `offset` one place up (-1) or down (1). The caret
    /// goes with it.
    static func move(_ step: Int, in source: String, selection: NSRange) -> Result? {
        let outline = CanvasNoteOutline(source)
        guard let block = outline.index(at: selection.location),
            let place = outline.siblings(of: block).firstIndex(of: block)
        else { return nil }
        return move(block, to: place + step, in: source, outline: outline, selection: selection)
    }

    /// Moves a block to `place` among its siblings.
    static func move(
        _ block: Int, to place: Int, in source: String, outline: CanvasNoteOutline,
        selection: NSRange? = nil
    ) -> Result? {
        var siblings = Siblings(source, outline, of: block)
        let from = siblings.position
        guard siblings.pieces.indices.contains(place), place != from else { return nil }
        let start = outline.blocks[block].range.location
        siblings.pieces.insert(siblings.pieces.remove(at: from), at: place)
        let caret = selection.map { max(0, $0.location - start) } ?? 0
        let length = min(
            selection?.length ?? 0, max(0, siblings.pieces[place].text.utf16.count - caret))
        return siblings.result(caretIn: place, offset: caret, length: length)
    }

    /// The children of a list item stay with it.
    static func turn(
        _ block: Int, into kind: CanvasNoteBlockKind, in source: String, outline: CanvasNoteOutline
    ) -> Result? {
        guard canTurn(outline.blocks[block].kind), turnTargets.contains(kind) else { return nil }
        var siblings = Siblings(source, outline, of: block)
        let piece = siblings.pieces[siblings.position]
        let parts = Content(piece.text)
        let made = parts.made(into: kind, isDone: false)
        siblings.pieces[siblings.position] = Piece(text: made.text, kind: made.kind)
        return siblings.result(caretIn: siblings.position, offset: made.caret, length: 0)
    }

    static let turnTargets: [CanvasNoteBlockKind] = [
        .text, .heading1, .heading2, .heading3, .quote, .callout, .task, .bullets, .numbers,
    ]

    static func canTurn(_ kind: CanvasNoteOutline.Kind) -> Bool {
        switch kind {
        case .code, .table, .rule: false
        default: true
        }
    }

    static func duplicate(_ block: Int, in source: String, outline: CanvasNoteOutline) -> Result? {
        var siblings = Siblings(source, outline, of: block)
        let place = siblings.position + 1
        var copy = siblings.pieces[siblings.position]
        copy.origin = nil
        siblings.insert(copy, at: place)
        return siblings.result(caretIn: place, offset: copy.text.utf16.count, length: 0)
    }

    static func delete(_ block: Int, in source: String, outline: CanvasNoteOutline) -> Result? {
        var siblings = Siblings(source, outline, of: block)
        let place = siblings.position
        guard siblings.pieces.count > 1 else {
            var range = outline.blocks[block].range
            if outline.blocks[block].parent != nil {
                // Take the line break before an only child too.
                let text = source as NSString
                while range.location > 0,
                    [10, 13].contains(text.character(at: range.location - 1))
                {
                    range = NSRange(location: range.location - 1, length: range.length + 1)
                }
            }
            return Result(
                range: range, replacement: "",
                selection: NSRange(location: range.location, length: 0))
        }
        siblings.remove(at: place)
        let next = min(place, siblings.pieces.count - 1)
        return siblings.result(
            caretIn: next, offset: next < place ? siblings.pieces[next].text.utf16.count : 0,
            length: 0)
    }

    /// Puts a new block in place of `trigger` (the slash and the filter text).
    /// A line with nothing else becomes the block. Else the block comes after
    /// the one with the caret.
    static func insert(_ kind: CanvasNoteBlockKind, in source: String, trigger: NSRange) -> Result?
    {
        let outline = CanvasNoteOutline(source)
        guard NSMaxRange(trigger) <= source.utf16.count,
            var block = outline.index(at: trigger.location)
        else { return nil }
        let isEmpty = Content(
            cutting(trigger, from: outline.blocks[block].ownRange, of: source)
        ).own.allSatisfy { $0.allSatisfy(\.isWhitespace) }
        if !kind.isListItem { block = outline.topLevel(of: block) }
        let old = outline.blocks[block]
        var siblings = Siblings(source, outline, of: block)
        let indent = siblings.pieces[siblings.position].indent
        let made = new(kind, indent: indent)
        let piece = Piece(text: made.text, kind: made.kind)
        var place = siblings.position
        if old.kind == .paragraph, let around = linesAround(trigger, in: old.range, of: source) {
            // The slash has a line of the paragraph for itself.
            siblings.pieces[place] = piece
            if !around.after.isEmpty {
                siblings.insert(Piece(text: around.after, kind: .paragraph), at: place + 1)
            }
            if !around.before.isEmpty {
                siblings.pieces[place] = Piece(text: around.before, kind: .paragraph)
                place += 1
                siblings.insert(piece, at: place)
            }
        } else if isEmpty, old.ownRange == old.range {
            siblings.pieces[place] = piece
        } else {
            siblings.pieces[place].text = cutting(trigger, from: old.range, of: source)
            siblings.pieces[place].origin = nil
            place += 1
            siblings.insert(piece, at: place)
        }
        if kind == .divider {
            // The caret needs a line below it.
            let next = place + 1
            if next == siblings.pieces.count || siblings.pieces[next].kind != .paragraph {
                siblings.insert(Piece(text: "", kind: .paragraph), at: next)
            }
            return siblings.result(caretIn: next, offset: 0, length: 0)
        }
        return siblings.result(caretIn: place, offset: made.caret, length: made.selected)
    }

    /// Return in a list starts the next item, and in an empty one it ends the
    /// list. After a quote or a callout it starts a paragraph. Nil: Return
    /// only breaks the line.
    static func newline(in source: String, selection: NSRange) -> Result? {
        guard selection.length == 0 else { return nil }
        let outline = CanvasNoteOutline(source)
        guard let index = outline.index(at: selection.location) else { return nil }
        let block = outline.blocks[index]
        let caret = selection.location
        let text = source as NSString
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let lineEnd = min(NSMaxRange(line), NSMaxRange(block.range))
        func isBlank(_ from: Int, _ to: Int) -> Bool {
            to <= from
                || text.substring(with: NSRange(location: from, length: to - from))
                    .allSatisfy(\.isWhitespace)
        }
        switch block.kind {
        case .quote, .callout:
            if Content(text.substring(with: block.range)).own.allSatisfy(\.isEmpty) {
                return Result(
                    range: block.range, replacement: "",
                    selection: NSRange(location: block.range.location, length: 0))
            }
            let units = Array(text.substring(with: line).utf16)
            let content = units.firstIndex { $0 != 32 && $0 != 9 && $0 != 62 } ?? units.count
            guard caret >= line.location + min(content, 2), isBlank(caret, lineEnd) else {
                return nil
            }
            let end = NSRange(location: caret, length: lineEnd - caret)
            guard caret > block.range.location + 1, NSMaxRange(end) == NSMaxRange(block.range)
            else { return nil }
            if isBlank(line.location + content, lineEnd), line.location > block.range.location {
                // An empty last line goes away.
                let start = line.location - 1
                return Result(
                    range: NSRange(location: start, length: lineEnd - start),
                    replacement: "\n\n", selection: NSRange(location: start + 2, length: 0))
            }
            return Result(
                range: end, replacement: "\n\n", selection: NSRange(location: caret + 2, length: 0))
        case .bullet, .ordered, .task:
            guard caret >= block.contentStart, caret <= NSMaxRange(block.ownRange),
                block.contentStart >= line.location, block.contentStart <= NSMaxRange(line)
            else { return nil }
            if isBlank(block.contentStart, NSMaxRange(block.range)) {
                let above = index > 0 && block.startLine == outline.blocks[index - 1].endLine
                let replacement = above || block.parent != nil ? "\n" : ""
                return Result(
                    range: block.range, replacement: replacement,
                    selection: NSRange(
                        location: block.range.location + replacement.utf16.count, length: 0))
            }
            var siblings = Siblings(source, outline, of: index)
            let place = siblings.position
            let head = NSRange(
                location: block.range.location, length: caret - block.range.location)
            let tail = NSRange(location: caret, length: NSMaxRange(block.range) - caret)
            let kind: CanvasNoteBlockKind =
                switch block.kind {
                case .task: .task
                case .ordered: .numbers
                default: .bullets
                }
            var made = new(kind, indent: siblings.pieces[place].indent)
            if block.kind == .bullet {
                // `*` and `+` go on as they are.
                let marker = CanvasNoteLineMarker.indentEnd(
                    Array(source.utf16),
                    .init(start: line.location, contentEnd: lineEnd, end: lineEnd))
                made.text =
                    siblings.pieces[place].indent
                    + text.substring(with: NSRange(location: marker, length: 1)) + " "
            }
            siblings.pieces[place].text = text.substring(with: head)
            siblings.pieces[place].origin = nil
            siblings.pieces[place].number = block.number
            let rest = text.substring(with: tail)
            siblings.insert(
                Piece(
                    text: made.text + String(rest.drop { $0 == " " }), kind: made.kind),
                at: place + 1, tight: true)
            return siblings.result(caretIn: place + 1, offset: made.text.utf16.count, length: 0)
        default:
            return nil
        }
    }

    /// NOTE, TIP, WARNING, and NOTE again.
    static func nextCallout(_ block: CanvasNoteOutline.Block, in source: String) -> Result? {
        guard case .callout(let name) = block.kind else { return nil }
        let found = (source as NSString).range(
            of: "[!" + name + "]", options: [], range: block.range)
        guard found.location != NSNotFound else { return nil }
        let next: String =
            switch CanvasNoteCallout(name) {
            case .note: "TIP"
            case .tip: "WARNING"
            case .warning: "NOTE"
            }
        let range = NSRange(location: found.location + 2, length: name.utf16.count)
        return Result(
            range: range, replacement: next,
            selection: NSRange(location: range.location + next.utf16.count, length: 0))
    }

    // MARK: New blocks

    typealias Made = (
        text: String, kind: CanvasNoteOutline.Kind, caret: Int, selected: Int
    )

    /// The Markdown of a new block, the caret in it, and how much is selected.
    static func new(_ kind: CanvasNoteBlockKind, indent: String = "") -> Made {
        func line(_ marker: String, _ kind: CanvasNoteOutline.Kind) -> Made {
            let text = (kind.isListItem ? indent : "") + marker
            return (text, kind, text.utf16.count, 0)
        }
        switch kind {
        case .text: return line("", .paragraph)
        case .heading1: return line("# ", .heading(1))
        case .heading2: return line("## ", .heading(2))
        case .heading3: return line("### ", .heading(3))
        case .quote: return line("> ", .quote)
        case .callout: return line("> [!NOTE]\n> ", .callout("NOTE"))
        case .task: return line("- [ ] ", .task(isDone: false))
        case .bullets: return line("- ", .bullet)
        case .numbers: return line("1. ", .ordered)
        case .divider: return line("---", .rule)
        case .image: return (CanvasNotePicture().markdown, .paragraph, 5, 0)
        case .code: return ("```\n\n```", .code(isClosed: true), 4, 0)
        case .diagram:
            return (
                "```mermaid\nflowchart LR\n  Start --> Step --> End\n```", .code(isClosed: true),
                26, 5
            )
        case .table:
            return (
                """
                | Column 1 | Column 2 | Column 3 |
                | -------- | -------- | -------- |
                |          |          |          |
                |          |          |          |
                """, .table, 2, 8
            )
        }
    }

    /// The lines above and below `trigger`, when it is alone on its line.
    private static func linesAround(_ trigger: NSRange, in range: NSRange, of source: String)
        -> (before: String, after: String)?
    {
        let text = source as NSString
        let line = NSIntersectionRange(text.lineRange(for: trigger), range)
        guard
            text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
                == trigger.length
        else { return nil }
        let before = text.substring(
            with: NSRange(location: range.location, length: line.location - range.location))
        let after = text.substring(
            with: NSRange(location: NSMaxRange(line), length: NSMaxRange(range) - NSMaxRange(line)))
        return (before.trimmingCharacters(in: .newlines), after)
    }

    private static func cutting(_ cut: NSRange, from range: NSRange, of source: String) -> String {
        let text = source as NSString
        let cut = NSIntersectionRange(cut, range)
        guard cut.length > 0 else { return text.substring(with: range) }
        var before = text.substring(
            with: NSRange(location: range.location, length: cut.location - range.location))
        let after = text.substring(
            with: NSRange(location: NSMaxRange(cut), length: NSMaxRange(range) - NSMaxRange(cut)))
        if after.isEmpty || after.first?.isNewline == true {
            // No space at the end of the line, and no empty line.
            let isMarker = Content(before + " x").own.first == "x" && !before.contains("\n")
            if !isMarker { while before.last == " " { before.removeLast() } }
            if before.last?.isNewline == true { before.removeLast() }
        }
        return before + after
    }
}

// MARK: - The text of one block

/// The text of a block with no marker, and the list items below it.
private nonisolated struct Content {
    /// One for each line.
    var own: [String]
    /// Items below, with the indent that they have after the marker is gone.
    var children: [String] = []

    init(_ block: String) {
        let units = Array(block.utf16)
        let lines = CanvasNoteMarkdown.lines(in: units)
        func text(_ from: Int, _ line: CanvasNoteMarkdown.Line) -> String {
            String(decoding: units[min(from, line.contentEnd)..<line.contentEnd], as: UTF16.self)
        }
        guard let first = lines.first else {
            own = [""]
            return
        }
        let start = CanvasNoteLineMarker.indentEnd(units, first)
        if start < first.contentEnd, units[start] == 62 {
            own = lines.map { text(CanvasNoteLineMarker.quoteEnd(units, $0), $0) }
            if CanvasNoteOutline.callout(units, first) != nil { own.removeFirst() }
            if own.isEmpty { own = [""] }
            return
        }
        if let marker = CanvasNoteLineMarker(units, first) {
            own = [text(marker.contentStart, first)]
            for line in lines.dropFirst() {
                var cut = line.start
                var column = 0
                while cut < line.contentEnd, column < marker.contentIndent, units[cut] == 32 {
                    cut += 1
                    column += 1
                }
                if children.isEmpty, CanvasNoteLineMarker(units, line) == nil {
                    own.append(text(cut, line))
                } else {
                    children.append(text(cut, line))
                }
            }
            return
        }
        own = lines.map { text(CanvasNoteLineMarker.indentEnd(units, $0), $0) }
        if units[start] == 35 {
            var hashes = start
            while hashes < first.contentEnd, units[hashes] == 35 { hashes += 1 }
            if hashes - start <= 6, hashes == first.contentEnd || units[hashes] == 32 {
                while hashes < first.contentEnd, units[hashes] == 32 { hashes += 1 }
                own = [text(hashes, first)]
            }
        } else if own.count > 1, let last = own.last, !last.isEmpty,
            last.allSatisfy({ $0 == "=" }) || last.allSatisfy({ $0 == "-" })
        {
            own.removeLast()
        }
    }

    func made(into kind: CanvasNoteBlockKind, isDone: Bool) -> CanvasNoteBlockEdits.Made {
        let empty = CanvasNoteBlockEdits.new(kind)
        let words = own.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var text: String
        switch kind {
        case .heading1, .heading2, .heading3: text = empty.text + words.joined(separator: " ")
        case .quote: text = own.map { "> " + $0 }.joined(separator: "\n")
        case .callout: text = "> [!NOTE]\n" + own.map { "> " + $0 }.joined(separator: "\n")
        case .task, .bullets, .numbers:
            // The items below need the width of the list marker only.
            let pad = String(repeating: " ", count: kind == .numbers ? 3 : 2)
            text = empty.text + own.joined(separator: "\n" + pad)
            let caret = text.utf16.count
            for child in children { text += "\n" + (child.isEmpty ? "" : pad + child) }
            return (text, empty.kind, caret, 0)
        default: text = own.joined(separator: "\n")
        }
        let caret = text.utf16.count
        if !children.isEmpty { text += "\n\n" + children.joined(separator: "\n") }
        return (text, empty.kind, caret, 0)
    }
}

// MARK: - Blocks side by side

private nonisolated struct Piece {
    var text: String
    var kind: CanvasNoteOutline.Kind
    /// The place in the source before the command; nil for new text.
    var origin: Int?
    /// The number it had, for a piece that stays in its list.
    var number: Int?

    var indent: String { String(text.prefix { $0 == " " || $0 == "\t" }) }

    /// Whether the block ends by itself, so any block can start on the next line.
    var endsAlone: Bool {
        switch kind {
        case .heading, .rule, .code(isClosed: true): true
        default: false
        }
    }
}

/// A run of blocks with the blank lines between them. A command changes the
/// order or the text; `result` then keeps each gap that still separates its
/// two blocks, makes the others wide enough, and corrects the numbers.
private nonisolated struct Siblings {
    var pieces: [Piece]
    /// One more than the pieces: before the first, between, after the last.
    var gaps: [String]
    /// Where the block that the command is about is.
    let position: Int
    private let source: String
    private let range: NSRange
    private let original: [Piece]
    private let originalGaps: [String]
    private let lineBreak: String

    init(_ source: String, _ outline: CanvasNoteOutline, of block: Int) {
        let text = source as NSString
        let members = outline.siblings(of: block)
        let blocks = members.map { outline.blocks[$0] }
        let isTop = blocks[0].parent == nil
        let start = isTop ? 0 : blocks[0].range.location
        let end = isTop ? text.length : NSMaxRange(blocks[blocks.count - 1].range)
        pieces = blocks.enumerated().map {
            Piece(
                text: text.substring(with: $1.range), kind: $1.kind, origin: $0, number: $1.number)
        }
        gaps = []
        var last = start
        for block in blocks {
            gaps.append(
                text.substring(with: NSRange(location: last, length: block.range.location - last)))
            last = NSMaxRange(block.range)
        }
        gaps.append(text.substring(with: NSRange(location: last, length: end - last)))
        position = members.firstIndex(of: block) ?? 0
        self.source = source
        range = NSRange(location: start, length: end - start)
        original = pieces
        originalGaps = gaps
        lineBreak = source.contains("\r\n") ? "\r\n" : "\n"
    }

    mutating func insert(_ piece: Piece, at place: Int, tight: Bool = false) {
        pieces.insert(piece, at: place)
        let isTight =
            tight || place > 0 && piece.kind.isListItem && pieces[place - 1].kind.isListItem
        // At the end, the text after the last block stays the last text.
        gaps.insert(isTight ? lineBreak : lineBreak + lineBreak, at: place)
    }

    mutating func remove(at place: Int) {
        pieces.remove(at: place)
        if place == 0 {
            gaps.remove(at: 1)
        } else if place == pieces.count {
            gaps.remove(at: place)
        } else {
            gaps.remove(
                at: Self.breaks(gaps[place]) < Self.breaks(gaps[place + 1]) ? place : place + 1)
        }
    }

    private static func breaks(_ gap: String) -> Int { gap.count { $0.isNewline } }

    /// A quote below a paragraph starts a block of its own; a paragraph below
    /// a quote goes on in the quote.
    private static func canTouch(_ above: Piece, _ below: Piece) -> Bool {
        if above.endsAlone || above.kind.isListItem && below.kind.isListItem { return true }
        switch below.kind {
        case .heading, .code: return above.kind != .paragraph || !above.text.isEmpty
        case .quote, .callout: return above.kind == .paragraph || above.kind.isListItem
        case .bullet, .task: return above.kind == .paragraph
        default: return false
        }
    }

    func result(caretIn place: Int, offset: Int, length: Int) -> CanvasNoteFormatResult? {
        // A fence with no end takes all that comes after it.
        for (index, piece) in pieces.enumerated() where piece.kind == .code(isClosed: false) {
            guard index == pieces.count - 1 else { return nil }
        }
        let numbered = Self.numbered(pieces, original)
        var output = gaps[0]
        var caret = 0
        for (index, piece) in numbered.enumerated() {
            if index > 0 { output += gap(above: index - 1) }
            if index == place {
                let grown = piece.text.utf16.count - pieces[index].text.utf16.count
                let marker =
                    pieces[index].text.utf16.count > 0 && offset > pieces[index].indent.count
                caret =
                    range.location + output.utf16.count
                    + min(piece.text.utf16.count, max(0, offset + (marker ? grown : 0)))
            }
            output += piece.text
        }
        output += gaps[gaps.count - 1]
        return Self.trimmed(
            CanvasNoteFormatResult(
                range: range, replacement: output,
                selection: NSRange(location: caret, length: length)),
            source)
    }

    private func gap(above index: Int) -> String {
        let above = pieces[index]
        let below = pieces[index + 1]
        if let first = above.origin, below.origin == first + 1, above.kind == original[first].kind,
            below.kind == original[first + 1].kind
        {
            return originalGaps[first + 1]
        }
        let wanted = gaps[index + 1]
        let breaks = Self.breaks(wanted)
        if breaks >= 2 || breaks == 1 && Self.canTouch(above, below) { return wanted }
        return lineBreak + lineBreak
    }

    /// Numbers a list again when its items changed: 1, 2, 3 from its first
    /// number. A list where each item has the same number stays so.
    private static func numbered(_ pieces: [Piece], _ original: [Piece]) -> [Piece] {
        func runs(_ pieces: [Piece]) -> [Range<Int>] {
            var result: [Range<Int>] = []
            for index in pieces.indices where pieces[index].kind == .ordered {
                if let last = result.last, last.upperBound == index {
                    result[result.count - 1] = last.lowerBound..<(index + 1)
                } else {
                    result.append(index..<(index + 1))
                }
            }
            return result
        }
        let before = runs(original)
        var result = pieces
        for run in runs(pieces) {
            let origins = run.map { pieces[$0].origin }
            if before.contains(where: { $0.map(Optional.some) == origins }) { continue }
            let old = before.filter { list in origins.contains { $0.map(list.contains) == true } }
            let first =
                old.first.flatMap { original[$0.lowerBound].number }
                ?? run.lazy.compactMap { pieces[$0].number }.first ?? 1
            let isSame = old.contains { list in
                list.count > 1 && list.allSatisfy { original[$0].number == first }
            }
            for (step, index) in run.enumerated() {
                result[index].text = renumbered(
                    pieces[index].text, to: isSame ? first : first + step)
            }
        }
        return result
    }

    private static func renumbered(_ text: String, to number: Int) -> String {
        let indent = text.prefix { $0 == " " || $0 == "\t" }
        let rest = text.dropFirst(indent.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let grown = String(number).count - digits.count
        let changed = indent + String(number) + rest.dropFirst(digits.count)
        guard grown > 0 else { return String(changed) }
        // The lines below need the wider indent of a longer number.
        let pad = String(repeating: " ", count: grown)
        return changed.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .map { $0 == 0 || $1.isEmpty || $1 == "\r" ? String($1) : pad + $1 }
            .joined(separator: "\n")
    }

    /// Leaves the text that is the same at both ends out of the edit.
    static func trimmed(_ result: CanvasNoteFormatResult, _ source: String)
        -> CanvasNoteFormatResult
    {
        let old = Array((source as NSString).substring(with: result.range).utf16)
        let new = Array(result.replacement.utf16)
        let shared = min(old.count, new.count)
        var head = 0
        while head < shared, old[head] == new[head] { head += 1 }
        if head > 0, UTF16.isLeadSurrogate(old[head - 1]) { head -= 1 }
        var tail = 0
        while tail < shared - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] {
            tail += 1
        }
        if tail > 0, UTF16.isTrailSurrogate(old[old.count - tail]) { tail -= 1 }
        return CanvasNoteFormatResult(
            range: NSRange(
                location: result.range.location + head, length: old.count - head - tail),
            replacement: String(decoding: new[head..<(new.count - tail)], as: UTF16.self),
            selection: result.selection)
    }
}

/// The three looks of a callout. The other GitHub names get the nearest one.
nonisolated enum CanvasNoteCallout: String, CaseIterable, Sendable {
    case note, tip, warning

    init(_ name: String) {
        switch name.uppercased() {
        case "TIP": self = .tip
        case "WARNING", "CAUTION": self = .warning
        default: self = .note
        }
    }
}
