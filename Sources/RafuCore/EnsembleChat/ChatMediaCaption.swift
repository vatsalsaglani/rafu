/// The words of one row of the sound list. The agent writes one caption, "Cedar,
/// low": the part before the first comma is the name, and the rest is a note.
public struct ChatMediaCaption: Equatable, Sendable {
    public let title: String
    public let note: String?

    /// - Parameter caption: Text of the agent. Nil gives the name of the file.
    public init(caption: String?, name: String) {
        guard let caption else {
            title = name
            note = nil
            return
        }
        let parts = caption.split(separator: ", ", maxSplits: 1).map(String.init)
        // A caption that starts with a comma has no name before it.
        if parts.count == 2, caption.hasPrefix(parts[0]), !parts[0].isEmpty, !parts[1].isEmpty {
            title = parts[0]
            note = parts[1]
        } else {
            title = caption
            note = nil
        }
    }
}
