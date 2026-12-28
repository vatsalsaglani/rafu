import Foundation

/// Light Markdown syntax runs for a note in Edit mode (review 7.8). The caller
/// maps each style to attributes on the TextKit storage. Only the lines that an
/// edit touched are scanned, so typing stays cheap.
nonisolated enum CanvasNoteSyntax {
    enum Style: Equatable, Sendable {
        case heading(Int)
        /// `**`, `*`, backticks, heading hashes, fence lines: shown in `textMuted`.
        case marker
        case strong
        case emphasis
        case code
        case fencedCode
        case link
        case quote
        /// The indent, the marker and the box of a list item.
        case listMarker
        /// The text of a task that is done.
        case doneTask
        case strikethrough
        case highlight
        case table
        /// `> [!NOTE]`. The lines below it are normal text.
        case calloutLabel(CanvasNoteCallout)
    }

    struct Run: Equatable, Sendable {
        let range: NSRange
        let style: Style
    }

    struct Result: Equatable, Sendable {
        /// Whole lines the runs were computed for. Reset attributes here first.
        let covered: NSRange
        let runs: [Run]
    }

    /// Line numbers of fence lines. When an edit changes this list, every line
    /// after it changes meaning and the whole note must be restyled.
    static func fenceSignature(of source: String) -> [Int] {
        let text = Array(source.utf16)
        let lines = CanvasNoteMarkdown.lines(in: text)
        let roles = CanvasNoteMarkdown.fenceRoles(in: text, lines: lines)
        return roles.indices.filter { roles[$0] == .open || roles[$0] == .close }
    }

    /// Styles the lines that intersect `range`, or every line when `range` is nil.
    static func runs(in source: String, restrictedTo range: NSRange?) -> Result {
        let text = Array(source.utf16)
        let lines = CanvasNoteMarkdown.lines(in: text)
        guard !lines.isEmpty else {
            return Result(covered: NSRange(location: 0, length: 0), runs: [])
        }
        let roles = CanvasNoteMarkdown.fenceRoles(in: text, lines: lines)
        var first = 0
        var last = lines.count - 1
        if let range {
            let probeEnd = range.location + max(range.length - 1, 0)
            first = lines.firstIndex { range.location < $0.end } ?? lines.count - 1
            last = lines.firstIndex { probeEnd < $0.end } ?? lines.count - 1
            last = max(first, last)
            // The label of a callout decides how the lines below it look.
            while isQuote(text, lines[last]), last + 1 < lines.count,
                isQuote(text, lines[last + 1])
            {
                last += 1
            }
        }
        var runs: [Run] = []
        for index in first...last {
            let line = lines[index]
            let whole = NSRange(location: line.start, length: line.contentEnd - line.start)
            switch roles[index] {
            case .open, .close:
                if whole.length > 0 { runs.append(Run(range: whole, style: .marker)) }
            case .body:
                if whole.length > 0 { runs.append(Run(range: whole, style: .fencedCode)) }
            case .none:
                runs.append(contentsOf: lineRuns(text, lines, index))
            }
        }
        let covered = NSRange(
            location: lines[first].start, length: lines[last].end - lines[first].start)
        return Result(covered: covered, runs: runs)
    }

    // MARK: One line

    private static func isQuote(_ text: [UInt16], _ line: CanvasNoteMarkdown.Line) -> Bool {
        let start = CanvasNoteLineMarker.indentEnd(text, line)
        return start < line.contentEnd && text[start] == 62
    }

    /// Whether the quote with this line starts with `> [!NOTE]`.
    private static func isInCallout(
        _ text: [UInt16], _ lines: [CanvasNoteMarkdown.Line], _ index: Int
    ) -> Bool {
        var first = index
        while first > 0, isQuote(text, lines[first - 1]) { first -= 1 }
        return CanvasNoteOutline.callout(text, lines[first]) != nil
    }

    /// `---`, `***` or `___`, also with spaces.
    private static func isRule(_ units: ArraySlice<UInt16>) -> Bool {
        let signs = units.filter { $0 != 32 && $0 != 9 }
        guard signs.count >= 3, let first = signs.first, [45, 42, 95].contains(first) else {
            return false
        }
        return signs.allSatisfy { $0 == first }
    }

    private static func lineRuns(
        _ text: [UInt16], _ lines: [CanvasNoteMarkdown.Line], _ index: Int
    ) -> [Run] {
        let line = lines[index]
        var runs: [Run] = []
        var position = line.start
        let end = line.contentEnd
        while position < end, text[position] == 32 || text[position] == 9 { position += 1 }
        guard position < end else { return [] }

        var inlineStart = position
        var isHeading = false
        if text[position] == 35 {
            var hashes = 0
            while position + hashes < end, text[position + hashes] == 35 { hashes += 1 }
            let next = position + hashes
            if (1...6).contains(hashes), next == end || text[next] == 32 {
                runs.append(
                    Run(
                        range: NSRange(location: line.start, length: end - line.start),
                        style: .heading(hashes)))
                runs.append(Run(range: NSRange(location: position, length: hashes), style: .marker))
                inlineStart = min(next + 1, end)
                isHeading = true
            }
        } else if text[position] == 62 {
            let whole = NSRange(location: position, length: end - position)
            if let name = CanvasNoteOutline.callout(text, line),
                index == 0 || !isQuote(text, lines[index - 1])
            {
                return [Run(range: whole, style: .calloutLabel(CanvasNoteCallout(name)))]
            }
            if !isInCallout(text, lines, index) { runs.append(Run(range: whole, style: .quote)) }
            runs.append(Run(range: NSRange(location: position, length: 1), style: .marker))
        } else if isRule(text[position..<end]) {
            return [Run(range: NSRange(location: position, length: end - position), style: .marker)]
        } else if text[position] == 124 {
            return [Run(range: NSRange(location: position, length: end - position), style: .table)]
        } else if let marker = CanvasNoteLineMarker(text, line) {
            runs.append(
                Run(
                    range: NSRange(
                        location: line.start, length: marker.contentStart - line.start),
                    style: .listMarker))
            inlineStart = marker.contentStart
            if marker.kind == .task(isDone: true), marker.contentStart < end {
                runs.append(
                    Run(
                        range: NSRange(
                            location: marker.contentStart, length: end - marker.contentStart),
                        style: .doneTask))
            }
        }
        let inline = inlineRuns(text, from: inlineStart, to: end)
        if isHeading {
            // A heading keeps its own size; only the markers inside it are muted.
            runs.append(contentsOf: inline.filter { $0.style == .marker })
        } else {
            runs.append(contentsOf: inline)
        }
        return runs
    }

    /// The signs of one bold, italic, code, struck or highlighted part, or of
    /// one link, in a line. `whole` holds the signs and the text between them.
    struct InlineSigns: Equatable, Sendable {
        let signs: [NSRange]
        let whole: NSRange
    }

    static func inlineSigns(in line: String) -> [InlineSigns] {
        let text = Array(line.utf16)
        let runs = inlineRuns(text, from: 0, to: text.count)
        var result: [InlineSigns] = []
        for (index, run) in runs.enumerated() {
            switch run.style {
            case .strong, .emphasis, .code, .strikethrough, .highlight:
                guard index > 0, runs[index - 1].style == .marker,
                    let close = runs[(index + 1)...].first(where: {
                        $0.style == .marker && $0.range.location == NSMaxRange(run.range)
                    })?.range
                else { continue }
                let open = runs[index - 1].range
                result.append(
                    InlineSigns(
                        signs: [open, close],
                        whole: NSRange(
                            location: open.location, length: NSMaxRange(close) - open.location)))
            case .link:
                // `![…](…)` in a line of text stays as source.
                guard index + 1 < runs.count, runs[index + 1].style == .marker,
                    run.range.location == 0 || text[run.range.location - 1] != 33
                else { continue }
                result.append(
                    InlineSigns(
                        signs: [
                            NSRange(location: run.range.location, length: 1),
                            runs[index + 1].range,
                        ], whole: run.range))
            default: continue
            }
        }
        return result
    }

    /// A link to an agent or a card: `[@Codex](rafu://node/…)`.
    struct Mention: Equatable, Sendable {
        /// The whole link.
        let range: NSRange
        /// The text between the brackets, without `@`.
        let label: NSRange
        let name: String
        let node: UUID

        /// What is not the name.
        var signs: [NSRange] {
            [
                NSRange(location: range.location, length: label.location - range.location),
                NSRange(
                    location: NSMaxRange(label), length: NSMaxRange(range) - NSMaxRange(label)),
            ]
        }

        func moved(by offset: Int) -> Mention {
            Mention(
                range: NSRange(location: range.location + offset, length: range.length),
                label: NSRange(location: label.location + offset, length: label.length),
                name: name, node: node)
        }
    }

    static let mentionStart = "](rafu://node/"

    /// The links to agents and cards in a line, also inside bold text. Code
    /// has none.
    static func mentions(in line: String) -> [Mention] {
        guard line.contains(mentionStart) else { return [] }
        let text = Array(line.utf16)
        var result: [Mention] = []
        var index = 0
        while index < text.count {
            if text[index] == 96 {
                var open = 0
                while index + open < text.count, text[index + open] == 96 { open += 1 }
                let close = findRun(text, of: 96, length: open, from: index + open, to: text.count)
                index = (close ?? index) + open
            } else if text[index] == 91, index == 0 || text[index - 1] != 33,
                let end = linkEnd(text, from: index, to: text.count),
                let close = text[index..<end].firstIndex(of: 93)
            {
                let target = String(decoding: text[(close + 2)..<(end - 1)], as: UTF16.self)
                if let node = URL(string: target).flatMap(CanvasNoteMentionTarget.node(of:)) {
                    let isAt = text[index + 1] == 64 && close > index + 2
                    let start = index + (isAt ? 2 : 1)
                    result.append(
                        Mention(
                            range: NSRange(location: index, length: end - index),
                            label: NSRange(location: start, length: close - start),
                            name: String(decoding: text[start..<close], as: UTF16.self),
                            node: node))
                }
                index = end
            } else {
                index += 1
            }
        }
        return result
    }

    private static func isWord(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.alphanumerics.contains) ?? true
    }

    private static func inlineRuns(_ text: [UInt16], from start: Int, to end: Int) -> [Run] {
        var runs: [Run] = []
        var index = start
        while index < end {
            let unit = text[index]
            if unit == 96 {
                var open = 0
                while index + open < end, text[index + open] == 96 { open += 1 }
                if let close = findRun(text, of: 96, length: open, from: index + open, to: end) {
                    runs.append(Run(range: NSRange(location: index, length: open), style: .marker))
                    if close > index + open {
                        runs.append(
                            Run(
                                range: NSRange(
                                    location: index + open, length: close - index - open),
                                style: .code))
                    }
                    runs.append(Run(range: NSRange(location: close, length: open), style: .marker))
                    index = close + open
                } else {
                    index += open
                }
            } else if unit == 42 || unit == 95 {
                if unit == 95, index > start, isWord(text[index - 1]) {
                    // `snake_case_name` has no emphasis.
                    while index < end, text[index] == 95 { index += 1 }
                    continue
                }
                let double = index + 1 < end && text[index + 1] == unit
                let width = double ? 2 : 1
                let contentStart = index + width
                guard contentStart < end, text[contentStart] != 32, text[contentStart] != 9
                else {
                    index += width
                    continue
                }
                if let close = findEmphasisClose(
                    text, of: unit, width: width, from: contentStart, to: end)
                {
                    runs.append(Run(range: NSRange(location: index, length: width), style: .marker))
                    runs.append(
                        Run(
                            range: NSRange(location: contentStart, length: close - contentStart),
                            style: double ? .strong : .emphasis))
                    runs.append(Run(range: NSRange(location: close, length: width), style: .marker))
                    index = close + width
                } else {
                    index += width
                }
            } else if unit == 126 || unit == 61 {
                // `~~text~~` and `==text==`. A longer row of signs is text.
                var width = 0
                while index + width < end, text[index + width] == unit { width += 1 }
                let contentStart = index + width
                guard width == 2, contentStart < end, text[contentStart] != 32,
                    let close = findRun(text, of: unit, length: 2, from: contentStart, to: end),
                    text[close - 1] != 32
                else {
                    index += width
                    continue
                }
                let content = NSRange(location: contentStart, length: close - contentStart)
                runs.append(Run(range: NSRange(location: index, length: 2), style: .marker))
                runs.append(
                    Run(range: content, style: unit == 126 ? .strikethrough : .highlight))
                runs.append(contentsOf: inlineRuns(text, from: contentStart, to: close))
                runs.append(Run(range: NSRange(location: close, length: 2), style: .marker))
                index = close + 2
            } else if unit == 91 {
                if let finish = linkEnd(text, from: index, to: end) {
                    runs.append(
                        Run(range: NSRange(location: index, length: finish - index), style: .link))
                    // The words keep the colour of a link; the rest is a sign.
                    if let close = text[index..<finish].firstIndex(of: 93) {
                        runs.append(
                            Run(
                                range: NSRange(location: close, length: finish - close),
                                style: .marker))
                    }
                    index = finish
                } else {
                    index += 1
                }
            } else {
                index += 1
            }
        }
        return runs
    }

    /// Start of the next run of exactly `length` copies of `unit`.
    private static func findRun(
        _ text: [UInt16], of unit: UInt16, length: Int, from start: Int, to end: Int
    ) -> Int? {
        var index = start
        while index < end {
            if text[index] == unit {
                var run = 0
                while index + run < end, text[index + run] == unit { run += 1 }
                if run == length { return index }
                index += run
            } else {
                index += 1
            }
        }
        return nil
    }

    private static func findEmphasisClose(
        _ text: [UInt16], of sign: UInt16, width: Int, from start: Int, to end: Int
    ) -> Int? {
        var index = start
        while index < end {
            if text[index] == 96 {
                // Skip code spans so a sign inside them does not close emphasis.
                var open = 0
                while index + open < end, text[index + open] == 96 { open += 1 }
                if let close = findRun(text, of: 96, length: open, from: index + open, to: end) {
                    index = close + open
                } else {
                    index += open
                }
            } else if text[index] == sign {
                var run = 0
                while index + run < end, text[index + run] == sign { run += 1 }
                let isInWord = sign == 95 && index + run < end && isWord(text[index + run])
                if run == width, index > start, text[index - 1] != 32, text[index - 1] != 9,
                    !isInWord
                {
                    return index
                }
                index += run
            } else {
                index += 1
            }
        }
        return nil
    }

    /// End (exclusive) of a `[label](target)` link that starts at `start`.
    private static func linkEnd(_ text: [UInt16], from start: Int, to end: Int) -> Int? {
        var index = start + 1
        while index < end, text[index] != 93 { index += 1 }
        guard index + 1 < end, index > start + 1, text[index + 1] == 40 else { return nil }
        index += 2
        while index < end, text[index] != 41 { index += 1 }
        return index < end ? index + 1 : nil
    }
}
