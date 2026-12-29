import Foundation

/// The files of the message that the user writes, and their numbers. The text is
/// the authority: a file is in the message while its tag is in the text.
///
/// A number never changes after it is given, and a new file never gets a number
/// that was used before in the same message.
public struct ChatMessageFiles: Equatable, Sendable {
    /// The files whose tag is in the text, in the order of the user.
    public private(set) var attachments: [ChatAttachmentRef] = []
    /// Also the files whose tag is gone: Undo, and a paste of a text that was
    /// cut, bring the tag back with its file.
    public private(set) var given: [ChatAttachmentRef] = []
    private var nextNumbers: [ChatAttachmentRef.Kind: Int] = [:]

    public init() {}

    private func nextNumber(_ kind: ChatAttachmentRef.Kind) -> Int { nextNumbers[kind] ?? 1 }

    /// Gives the file its number. It is in the message when `text` has its tag.
    ///
    /// - Returns: Nil when the numbers are used up.
    public mutating func add(_ ref: ChatAttachmentRef, in text: String) -> ChatAttachmentRef? {
        let number = ref.number ?? nextNumber(ref.kind)
        let numbered = ref.numbered(number)
        guard let token = numbered.token, !given.tokens.contains(token) else { return nil }
        nextNumbers[ref.kind] = max(nextNumber(ref.kind), number + 1)
        given.append(numbered)
        if !ChatAttachmentToken.places(in: text, of: [token]).isEmpty {
            attachments.append(numbered)
        }
        return numbered
    }

    /// Call it for each change of the text.
    ///
    /// The tag of a file that is not in the message counts only when it came in
    /// as a whole. A tag that the user types by hand then stays plain text.
    public mutating func textChanged(from old: String, to new: String) {
        guard !given.isEmpty else { return }
        let found = Set(ChatAttachmentToken.places(in: new, of: given.tokens).map(\.token))
        let present = attachments.tokens
        guard found != present else { return }
        let length = ChatTextEdit(from: old, to: new).length
        attachments = given.filter { ref in
            guard let token = ref.token, found.contains(token) else { return false }
            return present.contains(token) || length >= token.text.utf16.count
        }
    }

    /// Prepares a message that comes back in the text field. It keeps its numbers.
    /// A number that this message used already gets a new one, in the text too.
    ///
    /// - Returns: The text, and the files to `add`.
    public mutating func takeBack(_ text: String, files: [ChatAttachmentRef])
        -> (text: String, files: [ChatAttachmentRef])
    {
        var renamed: [ChatAttachmentToken: String] = [:]
        var result: [ChatAttachmentRef] = []
        for ref in files {
            guard let token = ref.token else {
                result.append(ref)
                continue
            }
            if let same = attachments.first(where: { $0.path == ref.path })?.token {
                renamed[token] = same.text
                continue
            }
            let number = max(token.number, nextNumber(ref.kind))
            nextNumbers[ref.kind] = number + 1
            let numbered = ref.numbered(number)
            renamed[token] = numbered.token?.text
            result.append(numbered)
        }
        let words = ChatAttachmentToken.replacing(in: text, of: files.tokens) { renamed[$0] }
        return (words, result)
    }

    /// `range`, made larger so that no end of it is inside a tag.
    public func widened(_ range: NSRange, in text: String) -> NSRange {
        ChatAttachmentToken.places(in: text, of: attachments.tokens).reduce(range) {
            result, place in
            let isInside =
                result.length == 0
                ? result.location > place.range.location
                    && result.location < NSMaxRange(place.range)
                : NSIntersectionRange(result, place.range).length > 0
            guard isInside else { return result }
            // A text does not take the place of a tag that is not selected.
            return result.length == 0
                ? NSRange(location: NSMaxRange(place.range), length: 0)
                : NSUnionRange(result, place.range)
        }
    }

    /// `text` with no tag of this file, and with no double space there.
    public func removing(_ ref: ChatAttachmentRef, from text: String) -> String {
        guard let token = ref.token else { return text }
        var result = text as NSString
        for place in ChatAttachmentToken.places(in: text, of: [token]).reversed() {
            var range = place.range
            let isAfterSpace =
                range.location == 0
                || result.substring(to: range.location).last?.isWhitespace == true
            if isAfterSpace, result.substring(from: NSMaxRange(range)).first == " " {
                range.length += 1
            }
            result = result.replacingCharacters(in: range, with: "") as NSString
        }
        return result as String
    }
}

extension ChatMessageFiles: ChatRedactedDescription {
    public var redactedSummary: String { "ChatMessageFiles(\(attachments.count) attachments)" }
}
