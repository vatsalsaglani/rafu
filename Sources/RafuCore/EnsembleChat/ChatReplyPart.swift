import Foundation

/// One piece of the reply of an agent, in the order of the reply.
public enum ChatReplyPart: Equatable, Sendable {
    /// Markdown, as the agent wrote it.
    case text(String)
    /// A block that follows all rules. `source` is the block with its two fence
    /// lines, for the source button. Its line breaks are LF.
    case view(ChatViewBlock, source: String)
    /// A `rafu` block that breaks a rule, so it stays text. `line` is the line
    /// of `source` with the fault (0 is the open fence line), when there is one.
    /// The reason `noEndLine` is also the state of a block that the agent
    /// writes now.
    case notAView(source: String, reason: ChatViewBlockError, line: Int?)
}

extension ChatReplyPart: ChatRedactedDescription {
    public var redactedSummary: String {
        switch self {
        case .text(let text): "ChatReplyPart.text(\(text.utf8.count) bytes)"
        case .view(let block, _): "ChatReplyPart.view(\(block.kind.rawValue))"
        case .notAView(_, let reason, _): "ChatReplyPart.notAView(\(reason.category))"
        }
    }
}

/// Takes a reply apart into text and `rafu` blocks. Only a block at the top
/// level counts: its fence lines are exactly ` ```rafu ` and ` ``` ` at the
/// left edge, outside each other code fence. The cost is linear.
public enum ChatReplySplitter {
    private static let openFence = Array("```rafu".utf8)
    private static let closeFence = Array("```".utf8)
    private static let lineFeed = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")

    /// The parts of one reply. A reply with no block, and a reply of more than
    /// `ChatViewLimits.replyBytes`, is one `text` part with the whole reply.
    public static func parts(of reply: String) -> [ChatReplyPart] {
        pieces(of: reply).map(\.part)
    }

    /// One part, and its bytes in the UTF-8 of the reply. The range of a block
    /// has both fence lines and not the line break after them.
    typealias Piece = (part: ChatReplyPart, range: Range<Int>)

    static func pieces(of reply: String) -> [Piece] {
        guard reply.utf8.count <= ChatViewLimits.replyBytes, hasOpenFenceLine(reply) else {
            return [(.text(reply), 0..<reply.utf8.count)]
        }
        let bytes = Array(reply.utf8)
        let lines = lines(of: bytes)
        var pieces: [Piece] = []
        var textStart = 0
        var blocks = 0
        var index = 0

        func text(of range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }
        func line(_ index: Int) -> ArraySlice<UInt8> { bytes[lines[index]] }
        func appendText(upTo end: Int) {
            guard textStart < end else { return }
            let range = lines[textStart].lowerBound..<lines[end - 1].upperBound
            let piece = text(of: range)
            if !piece.unicodeScalars.allSatisfy(\.properties.isWhitespace) {
                pieces.append((.text(piece), range))
            }
        }

        while index < lines.count {
            if line(index).elementsEqual(openFence) {
                appendText(upTo: index)
                var end = index + 1
                while end < lines.count, !line(end).elementsEqual(closeFence) { end += 1 }
                let isClosed = end < lines.count
                var last = isClosed ? end : lines.count - 1
                while !isClosed, last > index, lines[last].isEmpty { last -= 1 }
                let source = (index...last).map { text(of: lines[$0]) }.joined(separator: "\n")
                let part: ChatReplyPart
                if !isClosed {
                    part = .notAView(source: source, reason: .noEndLine, line: nil)
                } else {
                    blocks += 1
                    if blocks > ChatViewLimits.viewsPerReply {
                        part = .notAView(source: source, reason: .tooManyViews, line: nil)
                    } else {
                        let body = (index + 1..<end).map { text(of: lines[$0]) }
                        part = Self.part(body: body, source: source)
                    }
                }
                pieces.append((part, lines[index].lowerBound..<lines[last].upperBound))
                index = isClosed ? end + 1 : end
                textStart = index
            } else if let fence = openingFence(line(index)) {
                // Another code block: all of it is text.
                var end = index + 1
                while end < lines.count, !closes(line(end), fence) { end += 1 }
                index = min(end + 1, lines.count)
            } else {
                index += 1
            }
        }
        if pieces.isEmpty { return [(.text(reply), 0..<bytes.count)] }
        appendText(upTo: lines.count)
        return pieces
    }

    private static func part(body: [String], source: String) -> ChatReplyPart {
        do throws(ChatViewBlockFailure) {
            return .view(try ChatViewParser.parse(body), source: source)
        } catch {
            // The first line of `source` is the fence line.
            return .notAView(source: source, reason: error.reason, line: error.line.map { $0 + 1 })
        }
    }

    /// The one search that a reply with no block costs.
    private static func hasOpenFenceLine(_ reply: String) -> Bool {
        var reply = reply
        return reply.withUTF8 { bytes in
            let length = openFence.count
            guard bytes.count >= length else { return false }
            for start in 0...(bytes.count - length) where bytes[start] == openFence[0] {
                guard start == 0 || bytes[start - 1] == lineFeed else { continue }
                let end = start + length
                guard bytes[start..<end].elementsEqual(openFence) else { continue }
                if end == bytes.count || bytes[end] == lineFeed { return true }
                if bytes[end] == carriageReturn,
                    end + 1 == bytes.count || bytes[end + 1] == lineFeed
                {
                    return true
                }
            }
            return false
        }
    }

    /// Each line without its LF or CRLF.
    private static func lines(of bytes: [UInt8]) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        func append(to end: Int) {
            let hasReturn = end > start && bytes[end - 1] == carriageReturn
            lines.append(start..<(hasReturn ? end - 1 : end))
        }
        for index in bytes.indices where bytes[index] == lineFeed {
            append(to: index)
            start = index + 1
        }
        append(to: bytes.count)
        return lines
    }

    /// A code fence as CommonMark reads it: at most 3 spaces, then 3 or more
    /// backticks or tildes. After backticks, the line has no other backtick.
    private static func openingFence(_ line: ArraySlice<UInt8>) -> (mark: UInt8, count: Int)? {
        let text = line.drop { $0 == UInt8(ascii: " ") }
        guard line.count - text.count <= 3, let mark = text.first,
            mark == UInt8(ascii: "`") || mark == UInt8(ascii: "~")
        else { return nil }
        let count = text.prefix { $0 == mark }.count
        guard count >= 3 else { return nil }
        if mark == UInt8(ascii: "`"), text.dropFirst(count).contains(mark) { return nil }
        return (mark, count)
    }

    private static func closes(_ line: ArraySlice<UInt8>, _ fence: (mark: UInt8, count: Int))
        -> Bool
    {
        let text = line.drop { $0 == UInt8(ascii: " ") }
        guard line.count - text.count <= 3 else { return false }
        let count = text.prefix { $0 == fence.mark }.count
        return count >= fence.count
            && text.dropFirst(count).allSatisfy {
                $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t")
            }
    }
}
