import Foundation

/// Cuts one sentence (already split from the streamed answer by
/// `VoiceSentenceSplitter`) into pieces of at most `limit` characters, for
/// the natural voice: pieces of at most 70 characters use only the
/// shortest Supertonic 3 length bucket, which is the one `prepare()` warms.
/// Pure: no clock, no state kept between calls.
public nonisolated enum VoiceSpeechChunker {
    /// Cuts at the latest sentence end at or before `limit`, else the latest
    /// comma, else the latest space, else `limit` itself. A piece this short
    /// has no sentence end or comma within reach, so a cut inside a word
    /// never happens unless `text` has no white space at all within `limit`
    /// characters of some point, in which case the piece is simply `limit`
    /// characters long.
    public static func pieces(_ text: String, limit: Int = 70) -> [String] {
        precondition(limit > 0)
        var rest = Substring(text)
        var pieces: [String] = []
        while rest.count > limit {
            let cut = cutPoint(rest, limit: limit)
            let piece = rest[rest.startIndex..<cut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { pieces.append(piece) }
            rest = rest[cut...].drop(while: \.isWhitespace)
        }
        let last = rest.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { pieces.append(last) }
        return pieces
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…"]

    /// A closing quote or bracket between an end mark or a comma and the
    /// white space (or the end of the text) that must follow it: "He
    /// said, \"go.\"" still cuts after the closing quote.
    private static let closingMarks: Set<Character> = ["\"", "'", "”", "’", ")", "]", "}", "»"]

    /// `offset` is the distance of `index` from the start of `text`: a
    /// space exactly at `limit` still gives a piece of `limit` characters
    /// (the space itself is dropped), so it is scanned too. An end mark or
    /// a comma counts as a cut only when white space or the end of the text
    /// follows it (past any closing quote or bracket) at or before `limit`:
    /// "3.5", "1,250", "VoiceSession.swift" and "0.1.41" hold no cut, since
    /// a digit or a letter, not white space, follows each mark.
    private static func cutPoint(_ text: Substring, limit: Int) -> Substring.Index {
        var lastEnd: Substring.Index?
        var lastComma: Substring.Index?
        var lastSpace: Substring.Index?
        var index = text.startIndex
        var offset = 0
        while index < text.endIndex, offset <= limit {
            let character = text[index]
            let after = text.index(after: index)
            let afterOffset = offset + 1
            if sentenceEnds.contains(character) || character == "," {
                var end = after
                var endOffset = afterOffset
                while end < text.endIndex, closingMarks.contains(text[end]) {
                    end = text.index(after: end)
                    endOffset += 1
                }
                let followedByBoundary = end == text.endIndex || text[end].isWhitespace
                if followedByBoundary, endOffset <= limit {
                    if sentenceEnds.contains(character) { lastEnd = end } else { lastComma = end }
                }
            } else if character.isWhitespace {
                lastSpace = index
            }
            index = after
            offset = afterOffset
        }
        let window = text.index(text.startIndex, offsetBy: min(limit, text.count))
        return lastEnd ?? lastComma ?? lastSpace ?? window
    }
}
