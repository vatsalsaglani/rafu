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

    /// The most bytes in one typed line.
    public static let maximumBytes = 4_096
    private static let marker = "Read these files first: "
    private static let separator = "\", \""

    /// `What is this? Read these files first: "/a/one.png", "/a/two.pdf"`
    ///
    /// The four programs record this line as it was typed (live tests of
    /// 2026-12-26), so `parse` needs one form only.
    ///
    /// - Parameter text: One line, or empty. The result can be longer than
    ///   `maximumBytes`; the caller must check it.
    public static func make(text: String, attachments: [ChatAttachmentRef]) -> String {
        guard !attachments.isEmpty else { return text }
        let paths = attachments.map(\.path).joined(separator: separator)
        return (text.isEmpty ? "" : text + " ") + marker + "\"" + paths + "\""
    }

    /// Nil when the line does not name files in the form of `make`, also when
    /// one part of it is in doubt. The chat then shows the line as it is.
    public static func parse(_ line: String) -> Parts? {
        guard line.utf8.count <= maximumBytes, line.hasSuffix("\"") else { return nil }
        // The last place that fits. A path can have the words of the marker, but
        // no path has a quote, so a place inside a path does not fit.
        var end = line.endIndex
        for _ in 0..<ChatAttachmentLimits.countPerMessage * 2 {
            guard
                let place = line.range(
                    of: marker + "\"", options: [.backwards, .literal],
                    range: line.startIndex..<end)
            else { return nil }
            if let attachments = attachments(in: line[place.upperBound...].dropLast()) {
                let text = line[..<place.lowerBound]
                guard text.isEmpty || text.hasSuffix(" ") else { return nil }
                return Parts(text: String(text.dropLast()), attachments: attachments)
            }
            end = place.lowerBound
        }
        return nil
    }

    private static func attachments(in paths: Substring) -> [ChatAttachmentRef]? {
        let paths = paths.components(separatedBy: separator)
        guard paths.count <= ChatAttachmentLimits.countPerMessage, Set(paths).count == paths.count
        else { return nil }
        let refs = paths.compactMap {
            ChatAttachmentRef(path: $0, kind: ChatAttachmentRef.kind(ofPath: $0))
        }
        return refs.count == paths.count ? refs : nil
    }
}

extension ChatAttachmentLine.Parts: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatAttachmentLine.Parts(\(text.utf8.count) bytes, \(attachments.count) attachments)"
    }
}
