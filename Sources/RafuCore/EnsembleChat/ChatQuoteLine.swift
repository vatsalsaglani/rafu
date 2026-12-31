import Foundation

/// The quotes in the one typed line of a message. The user sees `[Quote 1]` in the
/// message field, and the line has the quote in that place:
///
///     [Quote 1: "A difference of one is a warning."] This must stop the run.
///     [Quote 2: file "/Users/…/quote-….md"] Write this again.
///
/// The quote part goes in before `ChatFrameLine.make` and before
/// `ChatAttachmentLine.make`, so `parse` gets the text that those two leave.
public enum ChatQuoteLine {
    /// A typed line, taken apart again.
    public struct Parts: Equatable, Sendable {
        /// The text as the user wrote it, with the tags.
        public let text: String
        /// In the order of the line. A quote from the line has its plain text.
        public let quotes: [ChatQuote]

        public init(text: String, quotes: [ChatQuote]) {
            self.text = text
            self.quotes = quotes
        }
    }

    /// The most bytes of the plain text of a quote in the line. A longer one goes
    /// as a file.
    public static let inlineBytes = 600

    /// The text of a quote as one line of plain text:
    /// - each run of spaces, line breaks and control characters becomes one space;
    /// - format characters go away, because they can turn the order of the text. The
    ///   joiner of an emoji stays;
    /// - a double quote becomes a single one, so only the end of the quote has one.
    public static func plainText(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": scalars.append("'")
            case "\u{200D}": scalars.append(scalar)
            default:
                switch scalar.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                    scalars.append(" ")
                case .format: break
                default: scalars.append(scalar)
                }
            }
        }
        return String(scalars).split(separator: " ").joined(separator: " ")
    }

    /// False: the quote goes as a file. It is too long, or it has an `@` that is
    /// not alone: a program opens its list of files for a typed `@`, also for `@"`,
    /// which the end of the quote can make.
    public static func canBeInLine(_ text: String) -> Bool {
        let plain = plainText(text)
        guard plain.utf8.count <= inlineBytes else { return false }
        let words = plain.unicodeScalars
        return words.indices.allSatisfy { index in
            guard words[index] == "@" else { return true }
            let next = words.index(after: index)
            return next < words.endIndex && words[next] == " "
        }
    }

    /// `text` with each quote in the place of its first tag. A second copy of the
    /// tag stays `[Quote 1]`.
    ///
    /// - Parameters:
    ///   - text: One line, as `ChatFrameLine.make` gets it. The result can be longer
    ///     than `ChatAttachmentLine.maximumBytes`; the caller must check it.
    ///   - quotes: A quote with a `filePath` goes as a file. The caller saves each
    ///     quote that is not `canBeInLine` first.
    public static func make(text: String, quotes: [ChatQuote]) -> String {
        let forms = Dictionary(
            quotes.compactMap { quote in form(quote).map { (quote.number, $0) } },
            uniquingKeysWith: { first, _ in first })
        var seen: Set<Int> = []
        let first = ChatQuote.places(in: text, of: Set(forms.keys)).filter {
            seen.insert($0.number).inserted
        }
        var result = text as NSString
        for place in first.reversed() {
            guard let form = forms[place.number] else { continue }
            result = result.replacingCharacters(in: place.range, with: form) as NSString
        }
        return result as String
    }

    private static func form(_ quote: ChatQuote) -> String? {
        if let path = quote.filePath { return "[\(quote.name): file \"\(path)\"]" }
        return quote.text.map { "[\(quote.name): \"\(plainText($0))\"]" }
    }

    /// Nil when the line has no quote, or when one of its quotes is in doubt. The
    /// chat then shows the line as it is.
    ///
    /// - Parameter line: The text that `ChatAttachmentLine.parse` and then
    ///   `ChatFrameLine.parse` left.
    public static func parse(_ line: String) -> Parts? {
        guard line.utf8.count <= ChatAttachmentLine.maximumBytes else { return nil }
        var text = ""
        var quotes: [ChatQuote] = []
        var rest = line[...]
        // By scalars: a quote can start with a mark that joins with the `"`.
        let pattern = /\[Quote ([1-9][0-9]{0,3}): (file )?"([^"]+)"\]/
            .matchingSemantics(.unicodeScalar)
        while let match = rest.firstMatch(of: pattern) {
            let words = String(match.output.3)
            guard let number = Int(match.output.1),
                let quote = match.output.2 == nil
                    ? inLine(words, number: number)
                    : ChatQuote(number: number, text: nil, filePath: words)
            else { return nil }
            text += rest[..<match.range.lowerBound]
            // Each quote is there one time, before the copies of its tag.
            guard !quotes.contains(where: { $0.number == number }),
                ChatQuote.places(in: text, of: [number]).isEmpty
            else { return nil }
            text += quote.tag
            quotes.append(quote)
            rest = rest[match.range.upperBound...]
        }
        guard !quotes.isEmpty else { return nil }
        return Parts(text: text + rest, quotes: quotes)
    }

    /// Nil when `make` does not write this text in a line.
    private static func inLine(_ words: String, number: Int) -> ChatQuote? {
        guard plainText(words) == words, canBeInLine(words) else { return nil }
        return ChatQuote(number: number, text: words)
    }
}

extension ChatQuoteLine.Parts: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatQuoteLine.Parts(\(text.utf8.count) bytes, \(quotes.count) quotes)"
    }
}
