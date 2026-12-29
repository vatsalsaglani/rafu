import Foundation

/// The tag of a file in a message: `[Image 1]` or `[File 1]`. It is plain text.
/// It is a tag only while the message has the file with that number; else it is
/// text that the user typed.
public struct ChatAttachmentToken: Hashable, Sendable {
    /// A tag in a text, as a range of UTF-16 units (`NSRange`).
    public struct Place: Equatable, Sendable {
        public let token: ChatAttachmentToken
        public let range: NSRange
    }

    public static let maximumNumber = 9_999

    public let kind: ChatAttachmentRef.Kind
    public let number: Int

    public init?(kind: ChatAttachmentRef.Kind, number: Int) {
        guard (1...Self.maximumNumber).contains(number) else { return nil }
        self.kind = kind
        self.number = number
    }

    /// "Image 1", for a label and for VoiceOver.
    public var name: String { "\(kind.word) \(number)" }
    /// `[Image 1]`
    public var text: String { "[\(name)]" }

    private static let pattern = try? NSRegularExpression(
        pattern: #"\[(Image|File) ([1-9][0-9]{0,3})\]"#)

    /// The tags in `text`, from the start to the end.
    public static func places(in text: String, of tokens: Set<ChatAttachmentToken>) -> [Place] {
        guard !tokens.isEmpty, let pattern else { return [] }
        let source = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
            .compactMap { match in
                let isImage = source.substring(with: match.range(at: 1)) == "Image"
                guard let number = Int(source.substring(with: match.range(at: 2))),
                    let token = ChatAttachmentToken(kind: isImage ? .image : .file, number: number),
                    tokens.contains(token)
                else { return nil }
                return Place(token: token, range: match.range)
            }
    }

    /// `text` with other words for its tags. Nil keeps a tag.
    static func replacing(
        in text: String, of tokens: Set<ChatAttachmentToken>,
        with words: (ChatAttachmentToken) -> String?
    ) -> String {
        var result = text as NSString
        for place in places(in: text, of: tokens).reversed() {
            guard let words = words(place.token) else { continue }
            result = result.replacingCharacters(in: place.range, with: words) as NSString
        }
        return result as String
    }
}

extension ChatAttachmentRef.Kind {
    fileprivate var word: String {
        switch self {
        case .image: "Image"
        case .file: "File"
        }
    }
}

extension ChatAttachmentRef {
    public var token: ChatAttachmentToken? {
        number.flatMap { ChatAttachmentToken(kind: kind, number: $0) }
    }
}

extension Sequence<ChatAttachmentRef> {
    public var tokens: Set<ChatAttachmentToken> { Set(compactMap(\.token)) }
}
