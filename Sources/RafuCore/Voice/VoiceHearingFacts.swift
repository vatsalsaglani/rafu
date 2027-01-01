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

    /// What the second look by Apple speech said about the text of Nemotron.
    public enum SecondLook: String, Sendable {
        /// Nobody looked, or Apple speech found no word.
        case none
        case same
        /// One text is the start of the other one.
        case longer
        case differs
    }

    public var text: String
    /// The text of the other recognition, when it has other words.
    public var other: String?
    public var recognizer: Recognizer
    public var secondLook = SecondLook.none

    /// The two recognitions heard other words. To stop Rafu that is enough; for
    /// an action it is not.
    var isDoubtful: Bool { secondLook == .differs }

    /// A spoken yes needs two recognitions when there are two. Apple speech
    /// alone is the engine of a user with no Nemotron, or its helper ended.
    var canApprove: Bool { secondLook != .none || recognizer == .apple }

    public init(_ text: String = "", recognizer: Recognizer = .apple) {
        self.text = text
        self.recognizer = recognizer
    }
}

/// The numbers of one barge-in, of one utterance, or of sound that is no utterance,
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
        /// Over a sound of the wait: that is only dropped, with no decision.
        case fillDropped = "fill_dropped"
        // An utterance that gave no request, and no barge-in.
        case noText = "no_text"
        case ownVoice = "own_voice"
        case timedOut = "timed_out"
        /// Words of a voice that is not as loud as the user, over an answer.
        case otherVoice = "other_voice"
        // An utterance with words of the user.
        case heard
        /// Sound below a fifth of the level of the user. It did nothing.
        case quietSound = "quiet_sound"
    }

    public var decision: Decision
    public var isBargeIn = false
    /// Loud frames of the whole utterance.
    public var loudMS = 0
    /// Loud frames after the hold and its echo. -1: there was no hold.
    public var loudAfterHoldMS = -1
    public var maxRMS = 0
    /// The loudest 100 ms of the sound, and of the user until now. 0: not known.
    public var level = 0
    public var userLevel = 0
    /// A frame below it was not the user.
    public var gate = 0
    /// From the first loud frame to the hold. -1: there was no hold.
    public var holdAfterMS = -1
    /// From the hold to the decision. -1: there was no hold.
    public var decidedAfterMS = -1
    public var recognizer = VoiceHeard.Recognizer.none
    public var words = 0
    public var ownWords = 0
    public var secondLook = VoiceHeard.SecondLook.none

    public init(decision: Decision) { self.decision = decision }

    public var ownShare: Double { words == 0 ? 0 : Double(ownWords) / Double(words) }
}
