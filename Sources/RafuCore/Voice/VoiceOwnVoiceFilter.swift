import Foundation

/// Tells if heard words are the voice of Rafu that came back through the
/// microphone. `VoiceTextTurnMachine` asks for the sentences that Rafu speaks
/// or spoke a moment ago. It also stops an answer that contains "yes" from
/// answering a Confirm card.
public nonisolated enum VoiceOwnVoiceFilter {
    public static let share = 0.6

    /// True when 60% or more of the heard words are in the spoken sentences.
    public static func isOwnVoice(heard: String, spoken: [String]) -> Bool {
        let words = VoiceTextWords.words(heard)
        let own = Set(spoken.flatMap(VoiceTextWords.words))
        guard !words.isEmpty, !own.isEmpty else { return false }
        return Double(words.filter(own.contains).count) >= share * Double(words.count)
    }
}
