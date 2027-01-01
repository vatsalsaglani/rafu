import Foundation

/// Takes the voice of Rafu, which came back through the microphone, out of the
/// heard words. What is left is the user. `VoiceTextTurnMachine` gives the
/// words that really played, never a sentence that still waits for its turn.
///
/// Echo comes first and in the order in which Rafu said it. Single words in
/// common say nothing: "can you stop" is the user, also when a long answer has
/// each of these words somewhere. This rule does not protect a Confirm card;
/// its time rule does (`VoiceTextTurnMachine.answerAfterSpeech`).
public nonisolated enum VoiceOwnVoiceFilter {
    /// What the microphone did while the words were heard.
    public enum Sound: Sendable {
        case noHold
        /// Rafu became silent in it, and the sound ended with the echo.
        case hold
        /// Rafu became silent, and the sound went on. That part is no echo.
        case wentOnAfterHold
    }

    static let commands: Set<String> = ["stop", "wait", "no", "cancel"]
    /// Words beside a command that change nothing in it.
    static let fillers: Set<String> = ["please", "okay", "ok", "hey", "rafu"]

    /// - Parameter played: what Rafu said until now, in order.
    /// - Returns: the end of `heard` that is from the user, or "".
    public static func userText(heard: String, played: [String], sound: Sound) -> String {
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = VoiceTextWords.parts(text)
        let words = parts.flatMap(\.words)
        guard !words.isEmpty else { return "" }
        if sound != .noHold, isCommand(words) { return text }
        if isNearlyOwn(words, played: played, sound: sound) { return "" }
        var own = longestRun(of: words, in: played.flatMap(VoiceTextWords.words))
        if sound == .wentOnAfterHold, let command = words.firstIndex(where: commands.contains) {
            own = min(own, command)
        }
        // One word in common is chance, unless it is all that was heard.
        guard own > 1 || own == words.count else { return text }
        guard own < words.count else { return "" }
        var count = 0
        for part in parts {
            count += part.words.count
            guard count >= own else { continue }
            return String(text[part.end...].drop { !$0.isLetter && !$0.isNumber })
        }
        return text
    }

    /// The hold cuts Rafu in the middle of a word, and two tenths of a second of
    /// echo are hard to hear: "Codex runs" came back as "X runs", "I opened" as
    /// "I hope", "are four" as "R four" (measured with the real models). So this
    /// compares letters, not words, and one letter of five can be wrong.
    ///
    /// Never for a command, and never when the sound went on after the echo.
    /// Without a hold, only for a text of some words: there the user can answer
    /// with a word of the question.
    private static func isNearlyOwn(_ words: [String], played: [String], sound: Sound) -> Bool {
        guard sound != .wentOnAfterHold, !hasCommand(words),
            sound == .hold || words.count >= 4
        else { return false }
        let heard = Array(words.joined().utf8)
        let said = played.flatMap(VoiceTextWords.words).joined().utf8.suffix(2_000)
        guard (4...400).contains(heard.count) else { return false }
        // The smallest number of changes to any part of `said`.
        var row = Array(0...heard.count)
        var best = heard.count
        for letter in said {
            var diagonal = row[0]
            for index in heard.indices {
                let above = row[index + 1]
                row[index + 1] = min(
                    diagonal + (heard[index] == letter ? 0 : 1), above + 1, row[index] + 1)
                diagonal = above
            }
            best = min(best, row[heard.count])
        }
        return best <= heard.count / 5
    }

    static func hasCommand(_ words: [String]) -> Bool { words.contains(where: commands.contains) }

    private static func isCommand(_ words: [String]) -> Bool {
        hasCommand(words)
            && words.allSatisfy { commands.contains($0) || fillers.contains($0) }
    }

    /// How many words from the start of `words` stand in `played` side by side.
    private static func longestRun(of words: [String], in played: [String]) -> Int {
        played.indices.map { start in
            zip(words, played[start...]).prefix { $0 == $1 }.count
        }.max() ?? 0
    }
}
