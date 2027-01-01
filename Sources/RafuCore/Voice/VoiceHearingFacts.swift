import Foundation

/// The text of one utterance, and which recognition of this Mac found it.
public nonisolated struct VoiceHeard: Equatable, Sendable {
    /// Who looked at the whole sound and answered.
    public enum Recognizer: String, Sendable {
        case nemotron, apple, both, none

        /// An empty text of Nemotron alone says nothing: it loses a short "No"
        /// or "Stop". Apple speech hears them.
        var findsShortWords: Bool { self == .apple || self == .both }
    }

    public var text: String
    public var recognizer: Recognizer

    public init(_ text: String = "", recognizer: Recognizer = .apple) {
        self.text = text
        self.recognizer = recognizer
    }
}

/// The numbers of one barge-in, or of one utterance with no words of the user,
/// for the debug transcript. Never a word that somebody said.
public nonisolated struct VoiceHearingFacts: Equatable, Sendable {
    public enum Decision: String, Sendable {
        // A barge-in.
        case userWords = "user_words"
        case resumedNoSound = "resumed_no_sound"
        case resumedOwnVoice = "resumed_own_voice"
        case stoppedUnclear = "stopped_unclear"
        /// The key, a click or the end came before the decision.
        case stoppedByHand = "stopped_by_hand"
        // An utterance that gave no request, and no barge-in.
        case noText = "no_text"
        case ownVoice = "own_voice"
        case timedOut = "timed_out"
    }

    public var decision: Decision
    public var isBargeIn = false
    /// Loud frames of the whole utterance.
    public var loudMS = 0
    /// Loud frames after the hold and its echo. -1: there was no hold.
    public var loudAfterHoldMS = -1
    public var maxRMS = 0
    /// From the first loud frame to the hold. -1: there was no hold.
    public var holdAfterMS = -1
    /// From the hold to the decision. -1: there was no hold.
    public var decidedAfterMS = -1
    public var recognizer = VoiceHeard.Recognizer.none
    public var words = 0
    public var ownWords = 0

    public init(decision: Decision) { self.decision = decision }

    public var ownShare: Double { words == 0 ? 0 : Double(ownWords) / Double(words) }
}
