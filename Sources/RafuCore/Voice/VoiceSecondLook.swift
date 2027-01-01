import Foundation

/// Apple speech looks at the sound of a short utterance after Nemotron. Nemotron
/// loses short phrases: "Send it" became "Send", and "No" became nothing. With
/// the two together 23 of 24 short phrases were right, and not 19 (made voices,
/// 2027-01-01). The 800 ms are a first value, not a measured limit.
public nonisolated enum VoiceSecondLook {
    public static let longestSound: Duration = .milliseconds(800)

    /// - Parameter loudSound: from the first to the last loud frame.
    /// - Returns: also true for a longer spoken yes, because a Confirm card
    ///   never believes one recognition alone.
    public static func isNeeded(after nemotron: String, loudSound: Duration?) -> Bool {
        loudSound.map { $0 <= longestSound } ?? false || VoiceSpokenAnswer(nemotron) == .yes
    }

    /// - Parameter apple: "" when Apple speech found no word or cannot hear.
    public static func choose(nemotron: String, apple: String) -> VoiceHeard {
        let (first, second) = (VoiceTextWords.words(nemotron), VoiceTextWords.words(apple))
        var heard = VoiceHeard(nemotron, recognizer: .both)
        if second.isEmpty {
            heard.recognizer = .nemotron
        } else if first == second {
            heard.secondLook = .same
        } else if first.starts(with: second) {
            heard.secondLook = .longer
            heard.other = apple
        } else {
            heard.text = apple
            heard.other = nemotron
            heard.secondLook = second.starts(with: first) ? .longer : .differs
        }
        return heard
    }
}
