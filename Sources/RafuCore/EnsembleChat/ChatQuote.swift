import Foundation

/// A part of a reply that the user quotes in a message. Its number is its place
/// in the text of the message: `[Quote 1]`.
public struct ChatQuote: Hashable, Sendable {
    public let number: Int
    /// The exact text, with its line breaks. Nil for a quote that came back from a
    /// sent line as a file: the text is then in the file.
    public let text: String?
    /// The file that has the text, when the text is not in the line.
    public private(set) var filePath: String?

    /// Nil when there is nothing to quote, or when a line cannot have the path.
    public init?(number: Int, text: String?, filePath: String? = nil) {
        guard (1...ChatAttachmentToken.maximumNumber).contains(number) else { return nil }
        if let filePath {
            guard ChatAttachmentRef.problem(inPath: filePath) == nil else { return nil }
        } else if ChatQuoteLine.plainText(text ?? "").isEmpty {
            return nil
        }
        self.number = number
        self.text = text
        self.filePath = filePath
    }

    /// "Quote 1", for a label and for VoiceOver.
    public var name: String { "Quote \(number)" }
    /// `[Quote 1]`
    public var tag: String { Self.tag(number) }

    /// The start of the text in one line, for a row. Nil when only a file has the text.
    public func start(_ limit: Int = 160) -> String? {
        guard let text else { return nil }
        // The text of a long reply is not read to its end.
        let plain = ChatQuoteLine.plainText(String(text.prefix(limit * 4)))
        return plain.count > limit ? plain.prefix(limit) + "…" : plain
    }

    static func tag(_ number: Int) -> String { "[Quote \(number)]" }

    /// Nil when the new values break a rule of `init`.
    func numbered(_ number: Int) -> ChatQuote? {
        ChatQuote(number: number, text: text, filePath: filePath)
    }

    /// The quote with its text in a file. Nil when a line cannot have the path.
    public func saved(at path: String) -> ChatQuote? {
        ChatQuote(number: number, text: text, filePath: path)
    }

    /// A tag in a text, as a range of UTF-16 units (`NSRange`).
    public struct Place: Equatable, Sendable {
        public let number: Int
        public let range: NSRange
    }

    private static let pattern = try? NSRegularExpression(
        pattern: #"\[Quote ([1-9][0-9]{0,3})\]"#)

    /// The tags in `text` of quotes with these numbers, from the start to the end.
    public static func places(in text: String, of numbers: Set<Int>) -> [Place] {
        guard !numbers.isEmpty, let pattern else { return [] }
        let source = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
            .compactMap { match in
                guard let number = Int(source.substring(with: match.range(at: 1))),
                    numbers.contains(number)
                else { return nil }
                return Place(number: number, range: match.range)
            }
    }
}

extension ChatQuote: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatQuote(\(text?.utf8.count ?? 0) bytes\(filePath == nil ? "" : ", in a file"))"
    }
}
