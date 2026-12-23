import Foundation

public enum ChatPeerText {
    /// The text as a session file reader gives it: trimmed, and cut at the
    /// reader's limit. The message bridge keeps the full text, so both sides
    /// must pass here before a comparison. A second pass changes nothing.
    public static func comparable(_ text: String) -> String {
        ChatReaderText.message(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
