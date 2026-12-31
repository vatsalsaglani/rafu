import Foundation
import Testing

@testable import RafuCore

@Suite("The quotes of a message in the field")
struct ChatMessageQuotesTests {
    /// The message field: each change of the text goes to the quotes.
    private struct Field {
        var text = ""
        var quotes = ChatMessageQuotes()

        mutating func set(_ new: String) {
            quotes.textChanged(from: text, to: new)
            text = new
        }

        @discardableResult
        mutating func quote(_ words: String, comment: String = "") throws -> ChatQuote {
            let quote = try #require(quotes.next(words))
            set(text + quote.tag + " " + comment)
            quotes.add(quote, in: text)
            return quote
        }

        var numbers: [Int] { quotes.quotes.map(\.number) }
    }

    @Test("Each quote gets the next number, and a number is not used again")
    func numbers() throws {
        var field = Field()
        try field.quote("one", comment: "a ")
        try field.quote("two", comment: "b")
        #expect(field.text == "[Quote 1] a [Quote 2] b")
        #expect(field.numbers == [1, 2])
        field.set("[Quote 1] a b")
        #expect(field.numbers == [1])
        try field.quote("three")
        #expect(field.numbers == [1, 3])
        #expect(field.quotes.next(" \n") == nil)
        let copy = try #require(ChatQuote(number: 3, text: "x"))
        let isAdded = field.quotes.add(copy, in: field.text)
        #expect(!isAdded && field.quotes.given.count == 3)
    }

    @Test("Undo brings the tag back with its quote, and typing a tag does not")
    func undo() throws {
        var field = Field()
        try field.quote("one")
        let whole = field.text
        field.set("")
        #expect(field.numbers.isEmpty && field.quotes.given.count == 1)
        for end in 1...9 { field.set(String("[Quote 1]".prefix(end))) }
        #expect(field.text == "[Quote 1]" && field.numbers.isEmpty)
        field.set("")
        field.set(whole)
        #expect(field.numbers == [1])
        #expect(field.quotes.quotes.first?.text == "one")
        // A half of a tag is text.
        field.set("[Quote 1")
        #expect(field.numbers.isEmpty)
    }

    @Test("The order is the order of the user, not of the text")
    func order() throws {
        var field = Field()
        try field.quote("one")
        try field.quote("two")
        field.set("[Quote 2] first, then [Quote 1] and [Quote 1]")
        #expect(field.numbers == [1, 2])
    }

    @Test("A message that comes back keeps its numbers, and gives way to used ones")
    func takeBack() throws {
        let one = try #require(ChatQuote(number: 1, text: "one"))
        let two = try #require(ChatQuote(number: 2, text: "two"))
        let text = "[Quote 2] b [Quote 1] a [Quote 7]"
        let empty = try #require(ChatMessageQuotes().takeBack(text, quotes: [two, one]))
        #expect(empty.text == text && empty.quotes == [two, one])

        var field = Field()
        try field.quote("mine")
        let back = try #require(field.quotes.takeBack(text, quotes: [two, one]))
        #expect(back.text == "[Quote 2] b [Quote 3] a [Quote 7]")
        #expect(back.quotes.map(\.number) == [2, 3])
        #expect(back.quotes.map(\.text) == ["two", "one"])
        field.set(field.text + back.text)
        for quote in back.quotes { field.quotes.add(quote, in: field.text) }
        #expect(field.numbers == [1, 2, 3])
        try field.quote("new")
        #expect(field.numbers == [1, 2, 3, 4])
    }

    @Test("The last number of a tag is the end")
    func lastNumber() throws {
        var quotes = ChatMessageQuotes()
        let last = try #require(ChatQuote(number: 9_999, text: "x"))
        quotes.add(last, in: last.tag)
        #expect(quotes.quotes == [last])
        #expect(quotes.next("y") == nil)
        #expect(quotes.takeBack(last.tag, quotes: [last]) == nil)
    }

    @Test("A selection takes a tag as a whole")
    func widened() throws {
        var field = Field()
        field.set("ab ")
        try field.quote("one", comment: "cd [Quote 9]")
        let widened = { field.quotes.widened($0, in: field.text) }
        #expect(widened(NSRange(location: 5, length: 0)) == NSRange(location: 12, length: 0))
        #expect(widened(NSRange(location: 1, length: 4)) == NSRange(location: 1, length: 11))
        #expect(widened(NSRange(location: 11, length: 3)) == NSRange(location: 3, length: 11))
        #expect(widened(NSRange(location: 3, length: 0)) == NSRange(location: 3, length: 0))
        #expect(widened(NSRange(location: 18, length: 2)) == NSRange(location: 18, length: 2))
    }

    @Test("Removing a quote leaves the words of the user")
    func removing() throws {
        var field = Field()
        let one = try field.quote("one", comment: "keep this ")
        try field.quote("two", comment: "and this. See [Quote 1].")
        #expect(
            field.quotes.removing(one, from: field.text)
                == "keep this [Quote 2] and this. See .")
    }

    @Test("A value never prints its text")
    func redacted() throws {
        var field = Field()
        try field.quote("a secret")
        #expect("\(field.quotes)" == "ChatMessageQuotes(1 quotes)")
        #expect(!String(reflecting: field.quotes).contains("secret"))
    }

    // MARK: Comments

    /// "Look: [Quote 1] one two [Quote 2] three\nmore"
    private func commented() throws -> Field {
        var field = Field()
        field.set("Look: ")
        try field.quote("a", comment: "one two ")
        try field.quote("b", comment: "three")
        field.set(field.text + "\nmore")
        return field
    }

    @Test("A comment is the text after the tag, to the next tag or the end of the line")
    func comments() throws {
        let field = try commented()
        #expect(field.quotes.comment(of: 1, in: field.text) == "one two")
        #expect(field.quotes.comment(of: 2, in: field.text) == "three")
        #expect(field.quotes.comment(of: 3, in: field.text).isEmpty)
        #expect(field.quotes.commentRange(of: 3, in: field.text) == nil)
    }

    @Test("A comment that changes leaves the other text as it is")
    func changedComment() throws {
        let field = try commented()
        func set(_ words: String, _ number: Int) -> String {
            field.quotes.settingComment(words, of: number, in: field.text)
        }
        #expect(set("new\nline", 1) == "Look: [Quote 1] new line [Quote 2] three\nmore")
        #expect(set("four", 2) == "Look: [Quote 1] one two [Quote 2] four\nmore")
        #expect(set(" ", 1) == "Look: [Quote 1] [Quote 2] three\nmore")
        #expect(set("x", 3) == field.text)
        // The same comment is the same text, so it is no undo step.
        #expect(set("one two", 1) == field.text && set("three", 2) == field.text)
    }

    @Test("A comment goes with its quote, and with its line when nothing else is there")
    func removedComment() throws {
        let field = try commented()
        let quotes = field.quotes.quotes
        #expect(
            field.quotes.removingComment(of: quotes[0], from: field.text)
                == "Look: [Quote 2] three\nmore")
        #expect(
            field.quotes.removingComment(of: quotes[1], from: field.text)
                == "Look: [Quote 1] one two \nmore")
        #expect(
            field.quotes.removingComment(of: quotes[0], from: "a\n[Quote 1] one\nb") == "a\nb")
        #expect(field.quotes.removingComment(of: quotes[0], from: "[Quote 1] one\nb") == "b")
        #expect(field.quotes.removingComment(of: quotes[0], from: "a\n[Quote 1] one") == "a")
    }

    @Test("A quote that goes in a file keeps its number, its text and its place")
    func file() throws {
        var field = Field()
        try field.quote("one")
        try field.quote("two")
        let isSaved = field.quotes.save(1, at: "/quotes/quote-1.md")
        #expect(isSaved)
        #expect(field.quotes.quotes.map(\.filePath) == ["/quotes/quote-1.md", nil])
        #expect(field.quotes.given == field.quotes.quotes)
        #expect(field.quotes.quotes[0].text == "one")
        let isOther = field.quotes.save(3, at: "/quotes/quote-1.md")
        #expect(!isOther)
        #expect(!String(describing: field.quotes).contains("one"))
    }

    @Test("The start of a quote is one short line")
    func start() throws {
        let long = try #require(
            ChatQuote(number: 1, text: "One\n two " + String(repeating: "x", count: 900)))
        #expect(long.start(9) == "One two x…")
        #expect(ChatQuote(number: 1, text: "One\n two")?.start() == "One two")
        #expect(ChatQuote(number: 1, text: nil, filePath: "/a.md")?.start() == nil)
    }
}
