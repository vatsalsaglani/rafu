import Foundation

/// A sound that the natural voice can make before a sentence. The text model
/// writes it as a tag, for example `<laugh>`. Rafu plays a checked recording:
/// the voice itself never gets a tag, because it can say the word.
public nonisolated enum VoiceSoundEffect: String, CaseIterable, Sendable {
    case laugh, sigh, breath

    /// For the instructions of the text model, only with the natural voice.
    /// PROVED with 16 real requests to `gpt-6.1-terra` (2026-12-31): a laugh for
    /// a joke of the user, a sigh for the third failed test, and none for lost
    /// work, a risky question or facts.
    public static let instruction =
        "Your voice can make three sounds: <laugh>, <sigh>, <breath>. Write one, exactly so, at "
        + "the start of a sentence. Use at most one in an answer, and most answers have none. "
        + "<laugh> only when the user jokes or something is truly funny. <sigh> for a small "
        + "annoyance, such as a test that fails again. <breath> before a longer answer. Never "
        + "use one with an approval, an error that lost work, a question before an action, or a "
        + "number that the user needs. The tone comes from your words: match the user, so be dry "
        + "when the user is dry and short when the user is short."
}

/// Takes the tags out of one streamed answer. Nothing that is spoken, shown or
/// stored has a tag. Only the first tag of the three effects, at the start of a
/// sentence, counts.
public nonisolated struct VoiceEffectTags: Equatable, Sendable {
    /// Words that the maker of the voice names, and that a model can invent.
    private static let words =
        "laugh|laughs|laughter|chuckle|giggle|sigh|sighs|breath|breathe|breathes|surprise|scream"
        + "|throatclear|sad|angry|cough|yawn|gasp|whisper|smirk"
    /// With the space before it, and at the start of a text with the space after it.
    private static let any: NSRegularExpression? = {
        let tag = "<\\s*/?\\s*(?:\(words))\\s*/?\\s*>"
        return try? NSRegularExpression(
            pattern: "(?<=^|\")\\s*\(tag)\\s*|\\s*\(tag)", options: .caseInsensitive)
    }()
    private static let leading = try? NSRegularExpression(
        pattern: "^\\s*<\\s*(laugh|sigh|breath)\\s*>", options: .caseInsensitive)

    private var isUsed = false
    private var isSentenceStart = true
    /// Of a piece that was only a tag. It belongs to the next piece.
    private var waiting: VoiceSoundEffect?

    public init() {}

    public static func removed(from text: String) -> String {
        guard text.contains("<"), let any else { return text }
        let clean = any.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return clean == text ? text : clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One piece of `VoiceSentenceSplitter`, in order. Nil when no word is left.
    public mutating func take(_ piece: String) -> (text: String, effect: VoiceSoundEffect?)? {
        let text = Self.removed(from: piece)
        if isSentenceStart, !isUsed, let effect = Self.effect(at: piece) {
            isUsed = true
            waiting = effect
        }
        guard !text.isEmpty else { return nil }
        isSentenceStart = Self.endsSentence(text)
        defer { waiting = nil }
        return (text, waiting)
    }

    private static func effect(at text: String) -> VoiceSoundEffect? {
        guard
            let match = leading?.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return VoiceSoundEffect(rawValue: text[range].lowercased())
    }

    private static func endsSentence(_ text: String) -> Bool {
        text.last { !"\"')]”’".contains($0) }.map { ".!?…".contains($0) } ?? true
    }
}
