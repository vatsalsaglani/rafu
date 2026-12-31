import Foundation

/// A piece of the Markdown of a reply. In one run of text the user can select from
/// one paragraph to the next. A table or a picture is a piece of its own.
public struct ChatReplyTextRun: Equatable, Sendable {
    /// Paragraphs, headings, lists, quotes and code. False: a block at the top level
    /// that has a table or a picture.
    public let isText: Bool
    /// The lines of the reply. A line break is LF.
    public let markdown: String
    /// A heading has more space above it than each other block.
    public let startsWithHeading: Bool

    public init(isText: Bool, markdown: String, startsWithHeading: Bool = false) {
        self.isText = isText
        self.markdown = markdown
        self.startsWithHeading = startsWithHeading
    }

    /// The pieces of `text` in its order. A text with no table and no picture is one
    /// run. No file access and no network.
    public static func runs(of text: String) -> [ChatReplyTextRun] {
        let source = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard source.contains("![") || (source.contains("|") && source.contains("-")) else {
            return [ChatReplyTextRun(isText: true, markdown: source)]
        }
        let blocks = blocks(of: source)
        guard blocks.contains(where: { !$0.isText }) else {
            return [ChatReplyTextRun(isText: true, markdown: source)]
        }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let references = references(in: lines)
        var result: [ChatReplyTextRun] = []

        func append(isText: Bool, _ range: Range<Int>, startsWithHeading: Bool) {
            guard !range.isEmpty, lines.indices.contains(range.lowerBound) else { return }
            let part = lines[range.clamped(to: 0..<lines.count)]
            guard !part.allSatisfy({ $0.allSatisfy(\.isWhitespace) || isReference($0) }) else {
                return
            }
            let words = part.joined(separator: "\n")
            // A link can name an address that stands in another run.
            result.append(
                ChatReplyTextRun(
                    isText: isText, markdown: references + words,
                    startsWithHeading: startsWithHeading))
        }

        var start = 0
        var heading = false
        for (index, block) in blocks.enumerated() {
            let isFirst = index == 0 || !blocks[index - 1].isText
            if block.isText {
                if isFirst { heading = block.isHeading }
                continue
            }
            append(
                isText: true, start..<max(start, block.lines.lowerBound), startsWithHeading: heading
            )
            heading = false
            // The parser gives no place for an empty cell or an empty item, so the
            // block goes on to the next empty line.
            let next = index + 1 < blocks.count ? blocks[index + 1].lines.lowerBound : lines.count
            var end = block.lines.upperBound
            while end < next, !lines[end].allSatisfy(\.isWhitespace) { end += 1 }
            append(
                isText: false, max(start, block.lines.lowerBound)..<end, startsWithHeading: false)
            start = end
        }
        append(isText: true, start..<lines.count, startsWithHeading: heading)
        return result
    }

    private struct Block {
        var lines: Range<Int>
        var isText: Bool
        let isHeading: Bool
    }

    /// The blocks at the top level that have a place.
    private static func blocks(of source: String) -> [Block] {
        var options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        options.appliesSourcePositionAttributes = true
        // A picture with no words has no characters, so the parser does not show it.
        let marked = source.replacingOccurrences(of: "![]", with: "![\u{2060}]")
        guard let parsed = try? AttributedString(markdown: marked, options: options) else {
            return []
        }
        var blocks: [Block] = []
        var last: Int?
        for run in parsed.runs {
            let parts = run.presentationIntent?.components ?? []
            let isText = run.imageURL == nil && !parts.contains { $0.isTable }
            if let id = parts.last?.identity, id == last, !blocks.isEmpty {
                if !isText { blocks[blocks.count - 1].isText = false }
                guard let place = run.markdownSourcePosition else { continue }
                let old = blocks[blocks.count - 1].lines
                blocks[blocks.count - 1].lines =
                    min(old.lowerBound, place.startLine - 1)..<max(old.upperBound, place.endLine)
                continue
            }
            guard let place = run.markdownSourcePosition, place.endLine >= place.startLine else {
                continue
            }
            last = parts.last?.identity
            blocks.append(
                Block(
                    lines: place.startLine - 1..<place.endLine, isText: isText,
                    isHeading: parts.contains { $0.isHeading }))
        }
        return blocks
    }

    /// The lines `[name]: address`, for each run.
    private static func references(in lines: [Substring]) -> String {
        let found = lines.filter(isReference)
        return found.isEmpty ? "" : found.joined(separator: "\n") + "\n\n"
    }

    private static func isReference(_ line: Substring) -> Bool {
        line.prefixMatch(of: /\ {0,3}\[[^\]]+\]:\s*\S/) != nil
    }
}

extension PresentationIntent.IntentType {
    fileprivate var isTable: Bool {
        if case .table = kind { true } else { false }
    }

    fileprivate var isHeading: Bool {
        if case .header = kind { true } else { false }
    }
}

extension ChatReplyTextRun: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatReplyTextRun(\(isText ? "text" : "other"), \(markdown.utf8.count) bytes)"
    }
}
