import Foundation

/// Facts from Rafu for the text model, in square brackets before the words of
/// the user. The user does not see them. `VoiceResponsesRequest` says what such
/// a note means.
nonisolated enum VoiceTextNotes {
    static func doubt(_ heard: VoiceHeard) -> String? {
        guard heard.isDoubtful, let other = heard.other else { return nil }
        return "[Speech recognition is not sure. It heard \(quoted(heard.text)) or "
            + "\(quoted(other)). Ask the user which one is right before any action.]"
    }

    /// - Parameter heard: the sentences that started, in order. Only the end of a
    ///   long answer: the whole answer is in the history.
    static func interruption(after heard: [String]) -> String {
        var text = heard.joined(separator: " ")
        if text.count > maximumHeard { text = "…" + text.suffix(maximumHeard) }
        return "[You were interrupted. The user heard: \(quoted(text)). The rest was not said.]"
    }

    static let maximumHeard = 300

    /// One line, and no mark that could end the note.
    static func quoted(_ text: String) -> String {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacing("\"", with: "'").replacing("[", with: "(").replacing("]", with: ")")
        return "\"\(clean)\""
    }
}
