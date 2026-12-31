import Foundation

/// The quotes of the message that the user writes, and their numbers. As with
/// `ChatMessageFiles`, the text is the authority: a quote is in the message while
/// its tag is in the text, and the comment of the user is the text after the tag.
///
/// A number never changes after it is given, and a new quote never gets a number
/// that was used before in the same message.
public struct ChatMessageQuotes: Equatable, Sendable {
    /// The quotes whose tag is in the text, in the order of the user.
    public private(set) var quotes: [ChatQuote] = []
    /// Also the quotes whose tag is gone: Undo, and a paste of a text that was cut,
    /// bring the tag back with its quote.
    public private(set) var given: [ChatQuote] = []
    public private(set) var nextNumber = 1

    public init() {}

    private var numbers: Set<Int> { Set(quotes.map(\.number)) }

    /// A quote with the next free number, for `add`. The caller puts its tag in the
    /// text.
    ///
    /// - Returns: Nil when there is nothing to quote, or when the numbers are used up.
    public func next(_ text: String) -> ChatQuote? { ChatQuote(number: nextNumber, text: text) }

    /// The quote is in the message when `text` has its tag.
    ///
    /// - Returns: False when its number was given before.
    @discardableResult
    public mutating func add(_ quote: ChatQuote, in text: String) -> Bool {
        guard !given.contains(where: { $0.number == quote.number }) else { return false }
        nextNumber = max(nextNumber, quote.number + 1)
        given.append(quote)
        if !ChatQuote.places(in: text, of: [quote.number]).isEmpty { quotes.append(quote) }
        return true
    }

    /// Call it for each change of the text.
    ///
    /// The tag of a quote that is not in the message counts only when it came in as
    /// a whole. A tag that the user types by hand then stays plain text.
    public mutating func textChanged(from old: String, to new: String) {
        guard !given.isEmpty else { return }
        let found = Set(
            ChatQuote.places(in: new, of: Set(given.map(\.number))).map(\.number))
        let present = numbers
        guard found != present else { return }
        let length = ChatTextEdit(from: old, to: new).length
        quotes = given.filter { quote in
            found.contains(quote.number)
                && (present.contains(quote.number) || length >= quote.tag.utf16.count)
        }
    }

    /// Prepares a message that comes back in the text field. It keeps its numbers. A
    /// number that this message used already gets a new one, in the text too.
    ///
    /// - Returns: The text, and the quotes to `add`. Nil when the numbers are used up.
    public func takeBack(_ text: String, quotes: [ChatQuote])
        -> (text: String, quotes: [ChatQuote])?
    {
        var used = Set(given.map(\.number))
        var free = max(nextNumber, (quotes.map(\.number).max() ?? 0) + 1)
        var renamed: [Int: String] = [:]
        var result: [ChatQuote] = []
        for quote in quotes {
            let number = used.contains(quote.number) ? free : quote.number
            guard let numbered = quote.numbered(number) else { return nil }
            free = max(free, number + 1)
            used.insert(number)
            renamed[quote.number] = numbered.tag
            result.append(numbered)
        }
        var words = text as NSString
        for place in ChatQuote.places(in: text, of: Set(renamed.keys)).reversed() {
            guard let tag = renamed[place.number] else { continue }
            words = words.replacingCharacters(in: place.range, with: tag) as NSString
        }
        return (words as String, result)
    }

    /// The text of this quote is in a file now. A line cannot have each path.
    ///
    /// - Returns: False when nothing changed.
    @discardableResult
    public mutating func save(_ number: Int, at path: String) -> Bool {
        guard let index = given.firstIndex(where: { $0.number == number }),
            let saved = given[index].saved(at: path)
        else { return false }
        given[index] = saved
        if let place = quotes.firstIndex(where: { $0.number == number }) { quotes[place] = saved }
        return true
    }

    // MARK: Comments

    /// What the user wrote after the tag of this quote, with the spaces around it: to
    /// the end of the line, or to the tag of the next quote. Nil with no tag.
    public func commentRange(of number: Int, in text: String) -> NSRange? {
        let places = ChatQuote.places(in: text, of: numbers.union([number]))
        guard let index = places.firstIndex(where: { $0.number == number }) else { return nil }
        let start = NSMaxRange(places[index].range)
        let end =
            index + 1 < places.count
            ? places[index + 1].range.location : (text as NSString).length
        let rest = NSRange(location: start, length: end - start)
        let line = (text as NSString).rangeOfCharacter(from: .newlines, range: rest)
        return line.location == NSNotFound
            ? rest : NSRange(location: start, length: line.location - start)
    }

    public func comment(of number: Int, in text: String) -> String {
        commentRange(of: number, in: text).map {
            (text as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces)
        } ?? ""
    }

    /// `text` with another comment after the tag of this quote.
    public func settingComment(_ comment: String, of number: Int, in text: String) -> String {
        guard let range = commentRange(of: number, in: text) else { return text }
        let source = text as NSString
        let isBeforeText =
            NSMaxRange(range) < source.length
            && !CharacterSet.newlines.contains(
                UnicodeScalar(source.character(at: NSMaxRange(range))) ?? " ")
        let words = comment.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return source.replacingCharacters(
            in: range, with: words.isEmpty ? " " : " " + words + (isBeforeText ? " " : ""))
    }

    /// `text` without the tag of this quote and without its comment. A line with
    /// nothing else goes too.
    public func removingComment(of quote: ChatQuote, from text: String) -> String {
        guard let comment = commentRange(of: quote.number, in: text) else { return text }
        let length = quote.tag.utf16.count
        var range = NSRange(
            location: comment.location - length, length: comment.length + length)
        let source = text as NSString
        let isLineStart =
            range.location > 0
            && source.substring(with: NSRange(location: range.location - 1, length: 1)) == "\n"
        let isLineEnd =
            NSMaxRange(range) == source.length
            || source.substring(with: NSRange(location: NSMaxRange(range), length: 1)) == "\n"
        if isLineStart, isLineEnd {
            range = NSRange(location: range.location - 1, length: range.length + 1)
        } else if range.location == 0, isLineEnd, NSMaxRange(range) < source.length {
            range.length += 1
        }
        return removing(quote, from: source.replacingCharacters(in: range, with: ""))
    }

    /// `range`, made larger so that no end of it is inside a tag.
    public func widened(_ range: NSRange, in text: String) -> NSRange {
        ChatTagPlaces.widened(
            range, places: ChatQuote.places(in: text, of: numbers).map(\.range))
    }

    /// `text` with no tag of this quote, and with no double space there. The comment
    /// after the tag stays: it is text of the user.
    public func removing(_ quote: ChatQuote, from text: String) -> String {
        ChatTagPlaces.removing(
            ChatQuote.places(in: text, of: [quote.number]).map(\.range), from: text)
    }
}

extension ChatMessageQuotes: ChatRedactedDescription {
    public var redactedSummary: String { "ChatMessageQuotes(\(quotes.count) quotes)" }
}
