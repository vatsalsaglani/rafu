import Foundation

/// The one typed line of a message that names files.
public enum ChatAttachmentLine {
    /// A typed line, taken apart again.
    public struct Parts: Equatable, Sendable {
        /// The text of the user, without the part that names the files.
        public let text: String
        public let attachments: [ChatAttachmentRef]

        public init(text: String, attachments: [ChatAttachmentRef]) {
            self.text = text
            self.attachments = attachments
        }
    }

    /// Nil when the line does not name files in the form that Rafu writes. The
    /// chat then shows the line as it is. Rafu does not write that form yet, so
    /// the result is always nil.
    public static func parse(_ line: String) -> Parts? { nil }
}

extension ChatAttachmentLine.Parts: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatAttachmentLine.Parts(\(text.utf8.count) bytes, \(attachments.count) attachments)"
    }
}
