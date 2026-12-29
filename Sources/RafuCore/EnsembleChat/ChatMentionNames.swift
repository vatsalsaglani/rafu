import Foundation

/// The one rule for an `@name` in a message. The chat sends a message to the
/// agent that its text names, so each text that Rafu puts in the message field
/// for an agent must pass `hasName(in:)` first.
public enum ChatMentionNames {
    /// The names in the text, each one time and with no `@`.
    public static func names(in text: String) -> [String] {
        var names: [String] = []
        var previous: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            // "me@codex" is an address and not a name.
            guard character == "@", !(previous.map(isNameCharacter) ?? false) else {
                previous = character
                continue
            }
            let end = text[index...].firstIndex { !isNameCharacter($0) } ?? text.endIndex
            let name = key(String(text[index..<end]))
            if !name.isEmpty, !names.contains(name) { names.append(name) }
            previous = end > index ? text[text.index(before: end)] : character
            index = end
        }
        return names
    }

    /// True when the text can send a message to an agent, now or after an agent
    /// gets that name.
    public static func hasName(in text: String) -> Bool { !names(in: text).isEmpty }

    /// True when the text has an `@` at the start of a word with a path after it:
    /// `@/etc/hosts`, `@~/notes`, `@./a`. An agent program can read that as a file
    /// to attach, and no name is in it, so `hasName(in:)` does not find it. A
    /// quotation mark is here too, because a path with spaces can have one.
    public static func hasFilePath(in text: String) -> Bool {
        var previous: Character?
        var isAtSign = false
        for character in text {
            if isAtSign, "/~.\"".contains(character) { return true }
            isAtSign = character == "@" && !(previous.map(isNameCharacter) ?? false)
            previous = character
        }
        return false
    }

    /// A mention holds letters, digits and hyphens only.
    public static func isNameCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-"
    }

    /// The form of a name for a comparison.
    public static func key(_ name: String) -> String {
        folded(name).trimmingCharacters(in: CharacterSet(charactersIn: "@-"))
    }

    public static func folded(_ name: String) -> String {
        name.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .lowercased()
    }
}
