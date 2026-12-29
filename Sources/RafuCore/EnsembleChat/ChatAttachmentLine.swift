import Foundation

/// The one typed line of a message that names files.
public enum ChatAttachmentLine {
    /// A typed line, taken apart again.
    public struct Parts: Equatable, Sendable {
        /// The text of the user, without the part that names the files.
        public let text: String
        /// They have numbers when the line has the `tagged` form.
        public let attachments: [ChatAttachmentRef]

        public init(text: String, attachments: [ChatAttachmentRef]) {
            self.text = text
            self.attachments = attachments
        }
    }

    /// How a line names its files.
    public enum Form: Equatable, Sendable {
        /// `Like [Image 1]. Read these files first: [Image 1] "/a/one.png"`
        case tagged
        /// `Like the first file. Read these files first: "/a/one.png"`
        case plain
    }

    /// The most bytes in one typed line.
    public static let maximumBytes = 4_096
    private static let marker = "Read these files first: "
    private static let ordinals = [
        "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth",
        "tenth",
    ]

    /// The four programs record the `plain` form as it was typed (live tests of
    /// 2026-12-26).
    ///
    /// - Parameters:
    ///   - text: One line, or empty. The result can be longer than
    ///     `maximumBytes`; the caller must check it.
    ///   - form: `tagged` needs a number for each file, else the line is `plain`.
    public static func make(
        text: String, attachments: [ChatAttachmentRef], form: Form = .tagged
    ) -> String {
        guard !attachments.isEmpty else { return text }
        let labels = attachments.compactMap { $0.token?.text }
        let isTagged = form == .tagged && labels.count == attachments.count
        let words = isTagged ? text : plain(text, attachments: attachments)
        let files = attachments.indices.map {
            (isTagged ? labels[$0] + " " : "") + "\"" + attachments[$0].path + "\""
        }
        return (words.isEmpty ? "" : words + " ") + marker + files.joined(separator: ", ")
    }

    /// `text` with "the first file" for the tag of the first path.
    private static func plain(_ text: String, attachments: [ChatAttachmentRef]) -> String {
        let tokens = attachments.tokens
        // A message with only files.
        let rest = ChatAttachmentToken.replacing(in: text, of: tokens) { _ in "" }
        guard !rest.allSatisfy(\.isWhitespace) else { return "" }
        return ChatAttachmentToken.replacing(in: text, of: tokens) { token in
            attachments.firstIndex { $0.token == token }
                .flatMap { ordinals.indices.contains($0) ? "the \(ordinals[$0]) file" : nil }
        }
    }

    /// Nil when the line does not name files in one of the forms of `make`, also
    /// when one part of it is in doubt. The chat then shows the line as it is.
    public static func parse(_ line: String) -> Parts? {
        guard line.utf8.count <= maximumBytes, line.hasSuffix("\"") else { return nil }
        // The last place that fits. A path can have the words of the marker, but
        // no path has a quote, so a place inside a path does not fit.
        var end = line.endIndex
        while let place = line.range(
            of: marker, options: [.backwards, .literal], range: line.startIndex..<end)
        {
            let files = line[place.upperBound...]
            if let attachments = tagged(files) ?? plain(files) {
                let text = line[..<place.lowerBound]
                guard text.isEmpty || text.hasSuffix(" ") else { return nil }
                return Parts(text: String(text.dropLast()), attachments: attachments)
            }
            end = place.lowerBound
        }
        return nil
    }

    /// `[Image 1] "/a", [File 1] "/b"`. A file can be there two times, with two
    /// numbers.
    private static func tagged(_ files: Substring) -> [ChatAttachmentRef]? {
        var rest = files
        var refs: [ChatAttachmentRef] = []
        while let match = rest.prefixMatch(of: /\[(Image|File) ([1-9][0-9]{0,3})\] "([^"]+)"/) {
            let path = String(match.output.3)
            let kind: ChatAttachmentRef.Kind = match.output.1 == "Image" ? .image : .file
            guard kind == ChatAttachmentRef.kind(ofPath: path),
                let ref = ChatAttachmentRef(
                    path: path, kind: kind, number: Int(match.output.2))
            else { return nil }
            refs.append(ref)
            rest = rest[match.range.upperBound...]
            if rest.isEmpty { return isGood(refs) && refs.tokens.count == refs.count ? refs : nil }
            guard rest.hasPrefix(", ") else { return nil }
            rest = rest.dropFirst(2)
        }
        return nil
    }

    /// `"/a", "/b"`, the form of an older Rafu.
    private static func plain(_ files: Substring) -> [ChatAttachmentRef]? {
        guard files.count > 2, files.hasPrefix("\"") else { return nil }
        let paths = files.dropFirst().dropLast().components(separatedBy: "\", \"")
        let refs = paths.compactMap {
            ChatAttachmentRef(path: $0, kind: ChatAttachmentRef.kind(ofPath: $0))
        }
        guard refs.count == paths.count, isGood(refs), Set(paths).count == paths.count
        else { return nil }
        return refs
    }

    private static func isGood(_ refs: [ChatAttachmentRef]) -> Bool {
        refs.count <= ChatAttachmentLimits.countPerMessage
    }
}

extension ChatAttachmentLine.Parts: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatAttachmentLine.Parts(\(text.utf8.count) bytes, \(attachments.count) attachments)"
    }
}
