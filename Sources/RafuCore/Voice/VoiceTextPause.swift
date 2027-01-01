import Foundation

/// When a latched turn of the local engine ends, from the loudness and the
/// partial text. `VoiceTextTurnMachine` is the only caller. Pure numbers: no
/// clock and no task.
public nonisolated enum VoiceTextPause {
    public static let wait: Duration = .milliseconds(600)
    /// After a word that asks for more words, and in a turn that the user has
    /// already continued two times.
    public static let longWait: Duration = .milliseconds(1_200)
    static let joinsForLongWait = 2

    /// A request seldom ends with one of these ("Tell Codex to").
    static let openWords: Set<String> = [
        "to", "and", "the", "a", "of", "for", "with", "then", "that",
    ]

    public static func wait(after text: String, joins: Int) -> Duration {
        if joins >= joinsForLongWait { return longWait }
        guard let last = VoiceTextWords.words(text).last else { return wait }
        return openWords.contains(last) ? longWait : wait
    }

    /// The instant at which the turn ends when nothing more happens: no loud
    /// frame and no change of the text for the whole wait. `nil` while the text
    /// has no word.
    /// - Parameter isStepped: the text comes in steps of about one second, so a
    ///   change of it says nothing about the pause. Only the loudness counts.
    public static func end(
        lastLoud: Duration, textChanged: Duration, text: String, joins: Int,
        isStepped: Bool = false
    ) -> Duration? {
        guard !VoiceTextWords.words(text).isEmpty else { return nil }
        let start = isStepped ? lastLoud : max(lastLoud, textChanged)
        return start + wait(after: text, joins: joins)
    }
}

/// Words for a comparison: lowercase, no punctuation, "don't" as two words.
nonisolated enum VoiceTextWords {
    static func words(_ text: String) -> [String] { parts(text).flatMap(\.words) }

    /// The same words, with the place at which each ends in `text`.
    static func parts(_ text: String) -> [(words: [String], end: String.Index)] {
        func isMark(_ character: Character) -> Bool { "'\u{2019}".contains(character) }
        return text.split { !($0.isLetter || $0.isNumber || isMark($0)) }.compactMap { part in
            let word = part.lowercased().filter { !isMark($0) }
            guard !word.isEmpty else { return nil }
            return (word == "dont" ? ["do", "not"] : [word], part.endIndex)
        }
    }
}
