import Foundation

/// Cuts the streamed answer into pieces for the voice of the Mac.
/// `VoiceTextTurnMachine` has one for each response: `push` for each text
/// delta, `finish` at the end.
public nonisolated struct VoiceSentenceSplitter: Equatable, Sendable {
    /// The first piece can stop in a sentence, so the voice starts about 330 ms
    /// earlier. After that sound is playing, so a later piece is a whole
    /// sentence, with a limit for a text that has no end mark.
    static let firstWords = 10
    static let laterWords = 30

    private static let ends: Set<Character> = [".", "!", "?", "…"]
    private static let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’"]
    private static let abbreviations: Set<String> = [
        "e.g.", "i.e.", "vs.", "mr.", "mrs.", "ms.", "dr.",
    ]

    private var rest = ""
    private var isFirst = true

    public init() {}

    /// The pieces that are complete now. An end mark counts only when white
    /// space follows, so "0.05" and "GPT-6.1" stay whole.
    public mutating func push(_ delta: String) -> [String] {
        rest += delta
        var pieces: [String] = []
        while let cut = nextCut() {
            let piece = rest[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            rest = String(rest[cut...])
            if !piece.isEmpty {
                pieces.append(piece)
                isFirst = false
            }
        }
        return pieces
    }

    /// The text after the last cut, at the end of the answer.
    public mutating func finish() -> String? {
        let piece = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        rest = ""
        isFirst = true
        return piece.isEmpty ? nil : piece
    }

    /// The end of the first piece in `rest`, on white space.
    private func nextCut() -> String.Index? {
        let limit = isFirst ? Self.firstWords : Self.laterWords
        var words = 0
        var word = ""
        for index in rest.indices {
            let character = rest[index]
            guard character.isWhitespace else {
                word.append(character)
                continue
            }
            if !word.isEmpty { words += 1 }
            if words > 0, character.isNewline || words >= limit || Self.endsSentence(word) {
                return index
            }
            word = ""
        }
        return nil
    }

    private static func endsSentence(_ word: String) -> Bool {
        var core = Substring(word)
        while let last = core.last, closers.contains(last) { core = core.dropLast() }
        guard let last = core.last, ends.contains(last) else { return false }
        // "1." starts a list row.
        return !abbreviations.contains(core.lowercased())
            && !(last == "." && core.dropLast().allSatisfy(\.isNumber) && core.count > 1)
    }
}
