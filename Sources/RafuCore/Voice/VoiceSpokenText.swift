import Foundation

/// Prepares one piece of text for a voice to speak. Pure: no clock, no
/// state kept between calls, no I/O. `VoiceTextEngine.makeSound` calls this
/// on the text that goes to `speaker.speak`; the turn machine, the
/// transcript, the timeline and the own-voice filter keep the original text.
public nonisolated enum VoiceSpokenText {
    /// Which voice is about to speak the piece.
    public enum Voice: Sendable {
        case apple
        case natural
    }

    private static let maximumInputCharacters = 300
    private static let maximumOutputCharacters = 300

    public static func prepare(_ text: String, for voice: Voice) -> String {
        String(
            spoken(String(text.prefix(maximumInputCharacters)), for: voice)
                .prefix(maximumOutputCharacters))
    }

    private static func spoken(_ text: String, for voice: Voice) -> String {
        rules.filter { $0.voices.contains(voice) }
            .reduce(VoiceEffectTags.removed(from: text)) { apply($1, to: $0) }
    }

    /// `prepare`, then cut into pieces no longer than `limit` (Supertonic
    /// 3's shortest length bucket by default), ready for `speak` frames to
    /// the helper. `prepare` can make text longer ("GPT-6.1" becomes "G P T
    /// 6 point 1"), so the cut runs after it, over the spoken form, not the
    /// original. An answer that holds only a tag (or only white space)
    /// gives no piece; the caller must not wait for one. No text is lost: a
    /// long sentence gives more pieces, so the limits of `prepare` are not used.
    public static func piecesToSpeak(_ text: String, for voice: Voice, limit: Int = 70)
        -> [String]
    {
        VoiceSpeechChunker.pieces(spoken(text, for: voice), limit: limit)
    }

    // MARK: Rules

    /// One rule: a fixed pattern, the voices it is for, and how a match
    /// becomes spoken text. Each one below is **not verified by ear**: the
    /// plan's listening pass (a WAV of each, the user's yes or no) decides
    /// which stay.
    private struct Rule: Sendable {
        let regex: NSRegularExpression
        let voices: Set<Voice>
        let replace: @Sendable ([String]) -> String
    }

    /// Applies one rule over the whole text, left to right, with no overlap
    /// (`NSRegularExpression.matches` already returns non-overlapping
    /// matches in that order).
    private static func apply(_ rule: Rule, to text: String) -> String {
        let full = NSRange(text.startIndex..., in: text)
        let matches = rule.regex.matches(in: text, range: full)
        guard !matches.isEmpty else { return text }
        var result = ""
        var cursor = text.startIndex
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[cursor..<range.lowerBound]
            let groups = (0..<match.numberOfRanges).map { index -> String in
                guard let groupRange = Range(match.range(at: index), in: text) else { return "" }
                return String(text[groupRange])
            }
            result += rule.replace(groups)
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
    }

    private static let rules: [Rule] = [
        versionRule, modelNameRule, subCentRule, dollarsAndCentsRule, fileNameRule, nameTableRule,
    ].compactMap { $0 }

    /// "v0.1.28" -> "version 0 point 1 point 28".
    private static var versionRule: Rule? {
        guard let regex = try? NSRegularExpression(pattern: "\\bv(\\d+(?:\\.\\d+)+)\\b") else {
            return nil
        }
        return Rule(regex: regex, voices: [.natural]) { groups in
            let digits = groups[1].split(separator: ".").joined(separator: " point ")
            return "version \(digits)"
        }
    }

    /// "GPT-6.1 Terra" -> "G P T 6 point 1 Terra" (the rest of the sentence,
    /// here "Terra", is outside the match and stays as it is).
    private static var modelNameRule: Rule? {
        guard
            let regex = try? NSRegularExpression(pattern: "\\b([A-Z]{2,})-(\\d+)\\.(\\d+)\\b")
        else { return nil }
        return Rule(regex: regex, voices: [.natural]) { groups in
            let letters = groups[1].map(String.init).joined(separator: " ")
            return "\(letters) \(groups[2]) point \(groups[3])"
        }
    }

    /// "$0.0006" -> "0 point 0 0 0 6 dollars" (three or more decimal digits
    /// after a zero dollar amount: a normal cents amount has exactly two).
    private static var subCentRule: Rule? {
        guard let regex = try? NSRegularExpression(pattern: "\\$0\\.(\\d{3,})\\b") else {
            return nil
        }
        return Rule(regex: regex, voices: [.natural]) { groups in
            let digits = groups[1].map(String.init).joined(separator: " ")
            return "0 point \(digits) dollars"
        }
    }

    /// "$1.25" -> "1 dollar and 25 cents"; "$1.00" -> "1 dollar".
    private static var dollarsAndCentsRule: Rule? {
        guard let regex = try? NSRegularExpression(pattern: "\\$(\\d+)\\.(\\d{2})\\b") else {
            return nil
        }
        return Rule(regex: regex, voices: [.natural]) { groups in
            let dollars = Int(groups[1]) ?? 0
            let cents = Int(groups[2]) ?? 0
            let dollarsText = "\(dollars) " + (dollars == 1 ? "dollar" : "dollars")
            guard cents > 0 else { return dollarsText }
            let centsText = "\(cents) " + (cents == 1 ? "cent" : "cents")
            return "\(dollarsText) and \(centsText)"
        }
    }

    /// Extensions a voice can read as a plain word, against the ones that
    /// need their letters spelled out because they are not a word on their
    /// own (fixed in source, never built from a file on disk).
    private static let spokenFileExtensions: Set<String> = [
        "swift", "json", "yaml", "py",
    ]

    /// "VoiceSession.swift" -> "VoiceSession dot swift";
    /// "plan.md" -> "plan dot M D".
    private static var fileNameRule: Rule? {
        guard
            let regex = try? NSRegularExpression(
                pattern: "\\b([A-Za-z0-9_-]+)\\.(swift|md|json|yaml|yml|txt|py)\\b")
        else { return nil }
        return Rule(regex: regex, voices: [.natural]) { groups in
            let name = groups[1]
            let extensionText = groups[2]
            let spoken =
                spokenFileExtensions.contains(extensionText.lowercased())
                ? extensionText
                : extensionText.uppercased().map(String.init).joined(separator: " ")
            return "\(name) dot \(spoken)"
        }
    }

    /// Short names the first spike heard dropped or wrong. Fixed in source,
    /// never built from an agent on the board (section 13 of the plan
    /// handles a board name's hint list; this handles how a name sounds).
    private static let nameSpellings: [String: String] = [
        "agy": "A G Y",
        "khadi": "Kah-dee",
    ]

    private static var nameTableRule: Rule? {
        let names = nameSpellings.keys.map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "|")
        guard
            let regex = try? NSRegularExpression(
                pattern: "\\b(?:\(names))\\b", options: .caseInsensitive)
        else { return nil }
        return Rule(regex: regex, voices: [.natural]) { groups in
            nameSpellings[groups[0].lowercased()] ?? groups[0]
        }
    }
}
