import Foundation

public enum ChatAttachmentLimits {
    /// The most attachments in one message.
    public static let countPerMessage = 10
    /// The longest path, in UTF-8 bytes (macOS `PATH_MAX`).
    public static let pathBytes = 1_024
}

/// A local file that a message names. The chat sends the path, not the bytes.
public struct ChatAttachmentRef: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case image
        case file
    }

    public let path: String
    public let kind: Kind
    public let byteCount: Int64?

    /// Nil when the path is not absolute, is too long, or has a control
    /// character. A line break in a path would end the line typed into the
    /// agent's terminal.
    public init?(path: String, kind: Kind, byteCount: Int64? = nil) {
        guard path.hasPrefix("/"),
            path.utf8.count <= ChatAttachmentLimits.pathBytes,
            !path.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            })
        else { return nil }
        self.path = path
        self.kind = kind
        self.byteCount = byteCount
    }
}

extension ChatAttachmentRef: ChatRedactedDescription {
    public var redactedSummary: String { "ChatAttachmentRef(\(path.utf8.count) path bytes)" }
}
