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
}
