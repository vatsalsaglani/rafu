import Foundation
import Testing

@testable import RafuCore

@Suite("The runs of text in a reply")
struct ChatReplyTextRunTests {
    private func runs(_ text: String) -> [ChatReplyTextRun] { ChatReplyTextRun.runs(of: text) }

    @Test("A text with no table and no picture is one run")
    func one() {
        let text = "# A\n\n- b\n- c\n\n```\n| x |\n|---|\n```\n\n> d | e - f"
        #expect(runs(text) == [.init(isText: true, markdown: text)])
        #expect(runs("a\r\nb\rc").map(\.markdown) == ["a\nb\nc"])
        #expect(runs("").map(\.isText) == [true])
    }

    @Test("A table and a picture stand alone, and no line goes away")
    func cuts() {
        let text = """
            First.

            - a list
            - two

            | A | B |
            |---|---|
            | 1 | 2 |
            |   |   |

            ## After

            Words.
            ![](/a/one.png)

            ***

            ![Two](two.png)
            Last | line -
            """
        let found = runs(text)
        #expect(found.map(\.isText) == [true, false, true, false, true, false])
        #expect(found[1].markdown == "| A | B |\n|---|---|\n| 1 | 2 |\n|   |   |")
        #expect(found[2].startsWithHeading && found.count { $0.startsWithHeading } == 1)
        #expect(found[3].markdown == "Words.\n![](/a/one.png)")
        #expect(found[4].markdown.contains("***"))
        let words = { (text: String) in text.split(whereSeparator: \.isWhitespace) }
        #expect(words(found.map(\.markdown).joined(separator: "\n")) == words(text))
        #expect(!"\(found)".contains("After"))
    }

    @Test("A table in a list takes the whole list")
    func nested() {
        let found = runs("Before.\n\n1. one\n\n   | A |\n   |---|\n   | 1 |\n2. two\n\nAfter.")
        #expect(found.map(\.isText) == [true, false, true])
        #expect(found[1].markdown.hasPrefix("1. one") && found[1].markdown.hasSuffix("2. two"))
    }

    @Test("A link finds its address in another run")
    func references() {
        let found = runs("See [notes][n].\n\n| A |\n|---|\n| [n] |\n\n[n]: https://example.com/n")
        // The addresses alone are not a run.
        #expect(found.map(\.isText) == [true, false])
        #expect(found.allSatisfy { $0.markdown.contains("[n]: https://example.com/n") })
    }
}
