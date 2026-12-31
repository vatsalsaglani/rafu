import Foundation

public enum ChatSharedFileLimits {
    /// The most files of one share. The others count in `droppedCount`.
    public static let files = 24
    /// The UTF-8 size of a caption.
    public static let captionBytes = 500
}

/// One file that an agent gave to the user, as its program recorded it. The
/// file can be different now, or gone.
public struct ChatSharedFile: Hashable, Sendable {
    public let path: String
    public let kind: ChatAttachmentRef.Kind
    public let byteCount: Int64?
    /// In pixels. Both or none.
    public let width: Int?
    public let height: Int?
    /// SHA-256 as 64 small hexadecimal digits.
    public let checksum: String?
    /// What the agent wrote about this file. Show it as plain text.
    public let caption: String?

    /// Nil when the path has a `ChatAttachmentRef.PathProblem`: a control
    /// character must not get in a label or on the pasteboard.
    public init?(
        path: String, kind: ChatAttachmentRef.Kind, byteCount: Int64? = nil, width: Int? = nil,
        height: Int? = nil, checksum: String? = nil, caption: String? = nil
    ) {
        guard ChatAttachmentRef.problem(inPath: path) == nil else { return nil }
        self.path = path
        self.kind = kind
        self.caption = ChatSharedFiles.caption(caption)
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

    /// The same file with the size that Rafu read. Both numbers or none.
    public func sized(width: Int, height: Int) -> ChatSharedFile {
        ChatSharedFile(
            path: path, kind: kind, byteCount: byteCount, width: width, height: height,
            checksum: checksum, caption: caption) ?? self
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
public struct ChatSharedFiles: Hashable, Sendable {
    /// The call that this takes the place of.
    public let callID: String?
    /// Text of the agent. Show it as plain text.
    public let caption: String?
    public let files: [ChatSharedFile]
    /// The files that Rafu does not name: too many, or with a path problem.
    public let droppedCount: Int
    /// The pictures that the agent marked as one picture, before and after.
    public let pairs: [Pair]

    /// Two places in `files`.
    public struct Pair: Hashable, Sendable {
        public let first: Int
        public let second: Int

        public init(first: Int, second: Int) {
            self.first = first
            self.second = second
        }
    }

    public init(
        callID: String?, caption: String?, files: [ChatSharedFile], droppedCount: Int = 0,
        pairs: [Pair] = []
    ) {
        self.callID = callID
        self.caption = Self.caption(caption)
        self.files = Array(files.prefix(ChatSharedFileLimits.files))
        self.droppedCount = droppedCount + files.count - self.files.count
        let count = self.files.count
        self.pairs = pairs.filter { 0..<count ~= $0.first && 0..<count ~= $0.second }
    }

    /// One paragraph of at most `ChatSharedFileLimits.captionBytes`.
    static func caption(_ text: String?) -> String? {
        guard let words = text?.split(whereSeparator: \.isWhitespace), !words.isEmpty else {
            return nil
        }
        let cut = ChatReaderText.cut(
            words.joined(separator: " "), bytes: ChatSharedFileLimits.captionBytes)
        return cut.isTruncated ? cut.text + "…" : cut.text
    }

    /// "2 pictures, 5 sounds, 1 video, 1 file"
    public var countText: String { Self.countText(files[...]) }

    public static func countText(_ files: ArraySlice<ChatSharedFile>) -> String {
        func words(_ count: Int, _ noun: String) -> String? {
            count > 0 ? "\(count) \(noun)\(count == 1 ? "" : "s")" : nil
        }
        let pictures = files.count { $0.kind == .image }
        let sounds = files.count { $0.kind == .file && ChatMediaKind(path: $0.path) == .sound }
        let videos = files.count { $0.kind == .file && ChatMediaKind(path: $0.path) == .video }
        let others = files.count - pictures - sounds - videos
        return [
            words(pictures, "picture"), words(sounds, "sound"), words(videos, "video"),
            words(others, "file"),
        ].compactMap(\.self).joined(separator: ", ")
    }

    /// The two pictures to compare while the file at `index` shows: the pair that the
    /// agent marked, else `comparablePair`.
    public func pair(at index: Int) -> (first: Int, second: Int)? {
        if let pair = pairs.first(where: { $0.first == index || $0.second == index }) {
            return (pair.first, pair.second)
        }
        return comparablePair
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
        (caption?.utf8.count ?? 0)
            + files.reduce(0) { $0 + $1.path.utf8.count + ($1.caption?.utf8.count ?? 0) }
    }
}

extension ChatSharedFiles: ChatRedactedDescription {
    public var redactedSummary: String { "sharedFiles, \(files.count) files" }
}
