import Foundation

public enum ChatSharedFileLimits {
    /// The most files of one share. The others count in `droppedCount`.
    public static let files = 24
    /// The UTF-8 size of a caption.
    public static let captionBytes = 500
}

/// One file that an agent gave to the user, as its program recorded it. The
/// file can be different now, or gone.
public struct ChatSharedFile: Equatable, Sendable {
    public let path: String
    public let kind: ChatAttachmentRef.Kind
    public let byteCount: Int64?
    /// In pixels. Both or none.
    public let width: Int?
    public let height: Int?
    /// SHA-256 as 64 small hexadecimal digits.
    public let checksum: String?

    /// Nil when the path has a `ChatAttachmentRef.PathProblem`: a control
    /// character must not get in a label or on the pasteboard.
    public init?(
        path: String, kind: ChatAttachmentRef.Kind, byteCount: Int64? = nil, width: Int? = nil,
        height: Int? = nil, checksum: String? = nil
    ) {
        guard ChatAttachmentRef.problem(inPath: path) == nil else { return nil }
        self.path = path
        self.kind = kind
        self.byteCount = byteCount.flatMap { $0 > 0 ? $0 : nil }
        let pixels = 1...1_000_000
        if let width, let height, pixels.contains(width), pixels.contains(height) {
            (self.width, self.height) = (width, height)
        } else {
            (self.width, self.height) = (nil, nil)
        }
        let digits = checksum?.lowercased()
        self.checksum =
            digits?.utf8.count == 64 && digits?.allSatisfy(\.isHexDigit) == true ? digits : nil
    }

    /// The last part of the path.
    public var name: String { String(path.split(separator: "/").last ?? "/") }

    /// Width divided by height. Nil when the program recorded no size.
    public var aspect: Double? {
        guard let width, let height else { return nil }
        return Double(width) / Double(height)
    }
}

extension ChatSharedFile: ChatRedactedDescription {
    public var redactedSummary: String { "ChatSharedFile(\(path.utf8.count) path bytes)" }
}

/// The files that an agent gave to the user in one call.
public struct ChatSharedFiles: Equatable, Sendable {
    /// The call that this takes the place of.
    public let callID: String?
    /// Text of the agent. Show it as plain text.
    public let caption: String?
    public let files: [ChatSharedFile]
    /// The files that Rafu does not name: too many, or with a path problem.
    public let droppedCount: Int

    public init(
        callID: String?, caption: String?, files: [ChatSharedFile], droppedCount: Int = 0
    ) {
        self.callID = callID
        let words = caption.map {
            $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        self.caption = words.flatMap { words in
            guard !words.isEmpty else { return nil }
            let cut = ChatReaderText.cut(words, bytes: ChatSharedFileLimits.captionBytes)
            return cut.isTruncated ? cut.text + "…" : cut.text
        }
        self.files = Array(files.prefix(ChatSharedFileLimits.files))
        self.droppedCount = droppedCount + files.count - self.files.count
    }

    /// "2 pictures, 1 file"
    public var countText: String {
        func words(_ count: Int, _ noun: String) -> String? {
            count > 0 ? "\(count) \(noun)\(count == 1 ? "" : "s")" : nil
        }
        let pictures = files.count { $0.kind == .image }
        return [words(pictures, "picture"), words(files.count - pictures, "file")]
            .compactMap(\.self).joined(separator: ", ")
    }

    /// The two pictures that can be compared: one size in pixels that exactly two
    /// pictures have. Nil when that is not clear. Never a guess from a name or
    /// from the caption.
    public var comparablePair: (first: Int, second: Int)? {
        struct Size: Hashable {
            let width: Int
            let height: Int
        }
        var groups: [Size: [Int]] = [:]
        for (index, file) in files.enumerated() where file.kind == .image {
            guard let width = file.width, let height = file.height else { continue }
            groups[Size(width: width, height: height), default: []].append(index)
        }
        let same = groups.values.filter { $0.count > 1 }
        guard same.count == 1, let pair = same.first, pair.count == 2 else { return nil }
        return (pair[0], pair[1])
    }

    var textByteCount: Int {
        (caption?.utf8.count ?? 0) + files.reduce(0) { $0 + $1.path.utf8.count }
    }
}

extension ChatSharedFiles: ChatRedactedDescription {
    public var redactedSummary: String { "sharedFiles, \(files.count) files" }
}
