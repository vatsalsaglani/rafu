import Testing

@testable import RafuCore

@Suite("Pieces for the natural voice")
struct VoiceSpeechChunkerTests {
    @Test("A short text is one piece")
    func short() {
        #expect(VoiceSpeechChunker.pieces("Hi there.") == ["Hi there."])
    }

    @Test("Cuts at the latest sentence end at or before the limit")
    func sentenceEnd() {
        let text = "Short one. This second sentence runs long enough to pass the limit here."
        let pieces = VoiceSpeechChunker.pieces(text, limit: 20)
        #expect(pieces.first == "Short one.")
        for piece in pieces { #expect(piece.count <= 20 || !piece.contains(" ")) }
    }

    @Test("No sentence end in reach: cuts at the latest comma")
    func comma() {
        let pieces = VoiceSpeechChunker.pieces(
            "First clause here, second clause follows after", limit: 20)
        #expect(pieces.first == "First clause here,")
    }

    @Test("No sentence end or comma in reach: cuts at the latest space")
    func space() {
        let pieces = VoiceSpeechChunker.pieces("one two three four five six seven", limit: 13)
        #expect(pieces.first == "one two three")
    }

    @Test("No white space at all within the limit: cuts at the limit")
    func noWhitespace() {
        let pieces = VoiceSpeechChunker.pieces(String(repeating: "a", count: 10), limit: 4)
        #expect(pieces == ["aaaa", "aaaa", "aa"])
    }

    @Test("Every piece joins back to the trimmed original with single spaces")
    func rejoins() {
        let text =
            "Three agent requests are waiting for your approval right now. "
            + "I found the note you asked for in the open board. "
            + "The tests have finished, and all the checks passed."
        let pieces = VoiceSpeechChunker.pieces(text)
        for piece in pieces { #expect(piece.count <= 70) }
        #expect(pieces.joined(separator: " ") == text)
    }

    @Test("Empty text gives no pieces")
    func empty() {
        #expect(VoiceSpeechChunker.pieces("") == [])
        #expect(VoiceSpeechChunker.pieces("   ") == [])
    }

    @Test("A number, a file name, and a version hold no cut: only white space after a mark does")
    func noCutInsideANumberOrAName() {
        let text =
            "It took 3.5 seconds to read VoiceSession.swift, confirm 1,250 words, and record"
            + " version 0.1.41 here. The next sentence starts clean, with its own comma, too."
        // Limits at or above the longest unbreakable word
        // ("VoiceSession.swift," at 19 characters): below that, a cut
        // inside a word with no space is the already-accepted fallback
        // ("No white space at all within the limit", above), not this rule.
        for limit in [20, 25, 30, 40, 50, 60, 70] {
            let pieces = VoiceSpeechChunker.pieces(text, limit: limit)
            // Each cut drops exactly one space; a cut inside "3.5", "1,250",
            // "VoiceSession.swift" or "0.1.41" would instead drop no
            // character there, so the join would gain a space that was
            // never in `text`.
            #expect(pieces.joined(separator: " ") == text, "limit \(limit)")
        }
    }

    @Test("A real sentence end right after a closing quote still cuts there")
    func sentenceEndAfterClosingQuote() {
        let text = "She said, \"Go.\" Then she left the room for good, closing the door behind her."
        let pieces = VoiceSpeechChunker.pieces(text, limit: 20)
        #expect(pieces.first == "She said, \"Go.\"")
    }
}
