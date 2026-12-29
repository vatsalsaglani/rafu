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
    /// The number in the tag of the file (`ChatAttachmentToken`). Nil in a line
    /// of an older Rafu, and before the message gives it one.
    public private(set) var number: Int?

    /// Why Rafu cannot name a path in the line that it types.
    public enum PathProblem: Hashable, Sendable {
        case notAbsolute
        case tooLong
        /// A control character or a line break would end the line in the agent's
        /// terminal. A quote or a backslash would make the end of the path
        /// unclear. Rafu does not change such a path, because an agent can read
        /// an escape in a wrong way.
        case character
    }

    public static func problem(inPath path: String) -> PathProblem? {
        guard path.hasPrefix("/") else { return .notAbsolute }
        guard path.utf8.count <= ChatAttachmentLimits.pathBytes else { return .tooLong }
        let isUnsafe = path.unicodeScalars.contains {
            $0 == "\"" || $0 == "\\" || CharacterSet.controlCharacters.contains($0)
                || CharacterSet.newlines.contains($0)
        }
        return isUnsafe ? .character : nil
    }

    private static let imageExtensions: Set<String> = [
        "avif", "bmp", "gif", "heic", "heif", "jpeg", "jpg", "png", "tif", "tiff", "webp",
    ]

    /// The kind by the name of the file, with no file access.
    public static func kind(ofPath path: String) -> Kind {
        let name = path.split(separator: "/").last ?? ""
        guard let dot = name.lastIndex(of: ".") else { return .file }
        let fileExtension = name[name.index(after: dot)...].lowercased()
        return imageExtensions.contains(fileExtension) ? .image : .file
    }

    /// The last part of the path.
    public var name: String { String(path.split(separator: "/").last ?? "/") }

    /// Nil when the path has a `PathProblem`.
    public init?(path: String, kind: Kind, byteCount: Int64? = nil, number: Int? = nil) {
        guard Self.problem(inPath: path) == nil else { return nil }
        self.number = number
        self.path = path
        self.kind = kind
        self.byteCount = byteCount
    }

    public func numbered(_ number: Int?) -> ChatAttachmentRef {
        var copy = self
        copy.number = number
        return copy
    }
}

extension ChatAttachmentRef: ChatRedactedDescription {
    public var redactedSummary: String { "ChatAttachmentRef(\(path.utf8.count) path bytes)" }
}
