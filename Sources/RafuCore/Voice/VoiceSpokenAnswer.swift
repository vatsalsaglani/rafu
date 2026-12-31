import Foundation

/// A spoken yes or no to a waiting Confirm card, compared on the Mac with a
/// fixed list: no request, no tokens. `VoiceTextTurnMachine` turns it into
/// `voice_confirm` or `voice_cancel`; `VoiceSession.resolveConfirm` still
/// decides if it counts.
public nonisolated enum VoiceSpokenAnswer: Equatable, Sendable {
    case yes
    case no

    private static let yesPhrases = [["yes"], ["allow"], ["go", "ahead"], ["do", "it"]]
    private static let noPhrases = [["no"], ["cancel"], ["stop"]]
    private static let neutral: Set<String> = ["please", "rafu", "it", "that"]

    /// `nil` unless each word belongs to the list and all of them agree: "yes,
    /// but wait" and "do not stop" are no answer.
    public init?(_ text: String) {
        var words = VoiceTextWords.words(text)[...]
        var answer: VoiceSpokenAnswer?
        var isNegated = false
        func take(_ phrases: [[String]]) -> Bool {
            guard let phrase = phrases.first(where: { words.starts(with: $0) }) else {
                return false
            }
            words = words.dropFirst(phrase.count)
            return true
        }
        while let word = words.first {
            if take([["do", "not"]]) {
                guard answer != .yes else { return nil }
                answer = .no
                isNegated = true
            } else if take(Self.yesPhrases) {
                // "Do not do it" is a no; "no, do it" is not clear.
                guard answer != .no || isNegated else { return nil }
                if answer == nil { answer = .yes }
            } else if take(Self.noPhrases) {
                guard answer != .yes, !isNegated else { return nil }
                answer = .no
            } else if Self.neutral.contains(word) {
                words = words.dropFirst()
            } else {
                return nil
            }
        }
        guard let answer else { return nil }
        self = answer
    }
}
