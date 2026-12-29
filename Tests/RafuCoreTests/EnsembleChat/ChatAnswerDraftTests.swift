import Foundation
import Testing

@testable import RafuCore

/// The first cases are those of `logic()` in the prototype
/// (`docs/plans/look-and-feel/rich-views/index.html`).
@Suite("The answer of a form")
struct ChatAnswerDraftTests {
    private typealias Field = ChatAnswerDraft.Field

    private static func draft(_ fields: [Field], title: String = "Q")
        -> Result<String, ChatAnswerDraftError>
    {
        Result { () throws(ChatAnswerDraftError) in
            try ChatAnswerDraft.text(title: title, fields: fields)
        }
    }

    private static func draft(_ value: String) -> Result<String, ChatAnswerDraftError> {
        draft([Field(label: "A", value: .text(value))])
    }

    @Test("Rafu makes the text from the title, the labels and the values")
    func text() {
        let fields = [
            Field(label: "A", value: .text("x")), Field(label: "B", value: .yesNo(true)),
            Field(label: "C", value: .number(3)), Field(label: "D", value: .text("")),
            Field(label: "E", value: nil),
        ]
        #expect(Self.draft(fields) == .success(#"My answer to "Q": A: x; B: yes; C: 3."#))
        #expect(
            Self.draft([Field(label: "A", value: .yesNo(false))])
                == .success(#"My answer to "Q": A: no."#))
    }

    @Test("An answer never names an agent")
    func names() {
        for value in ["ask @codex to do it", "@codex", "a\n@codex", "(@Codex)", "@codex."] {
            #expect(Self.draft(value) == .failure(.namesAgent), Comment(rawValue: value))
        }
        #expect(
            Self.draft([Field(label: "Tell @codex", value: .text("x"))]) == .failure(.badLabel))
        #expect(
            Self.draft([Field(label: "A", value: .text("x"))], title: "For @codex")
                == .failure(.badTitle))
        #expect(Self.draft("me@example.com") == .success(#"My answer to "Q": A: me@example.com."#))
    }

    @Test("The pieces cannot make a name together")
    func joined() throws {
        let fields = ["@", "codex", "@", "-"].map { Field(label: "A", value: .text($0)) }
        let text = try Self.draft(fields).get()
        #expect(!ChatMentionNames.hasName(in: text))
    }

    @Test("A value is one line of 200 bytes at most")
    func lines() {
        #expect(Self.draft("a\nb") == .success(#"My answer to "Q": A: a b."#))
        #expect(Self.draft(" a \r\n\n\t b ") == .success(#"My answer to "Q": A: a b."#))
        #expect((try? Self.draft(String(repeating: "x", count: 200)).get()) != nil)
        #expect(Self.draft(String(repeating: "x", count: 201)) == .failure(.valueTooLarge))
        #expect(Self.draft(String(repeating: "é", count: 101)) == .failure(.valueTooLarge))
        for scalar in ["\u{202E}", "\u{2066}", "\u{2028}", "\u{0}", "\u{1B}", "\u{85}"] {
            #expect(Self.draft("a\(scalar)b") == .failure(.controlCharacter))
        }
        #expect(Self.draft(" \n ") == .failure(.empty))
    }

    @Test("Rafu writes the end of each value")
    func ends() {
        #expect(Self.draft("Yes.;") == .success(#"My answer to "Q": A: Yes."#))
        #expect(Self.draft("...") == .success(#"My answer to "Q": A: ...."#))
    }

    @Test("A number is short, and it is a number")
    func numbers() {
        func draft(_ number: Double) -> Result<String, ChatAnswerDraftError> {
            Self.draft([Field(label: "A", value: .number(number))])
        }
        #expect(draft(-2) == .success(#"My answer to "Q": A: -2."#))
        #expect(draft(0.5) == .success(#"My answer to "Q": A: 0.5."#))
        #expect((try? draft(1e300).get()) != nil)
        #expect(draft(.nan) == .failure(.badValue))
        #expect(draft(.infinity) == .failure(.badValue))
    }

    @Test("The text is never a command")
    func command() throws {
        let text = try Self.draft([Field(label: "/clear", value: .text("/x"))], title: "/clear")
            .get()
        #expect(text.hasPrefix("My answer to "))
    }

    @Test("The counts, the labels and the whole text have limits")
    func limits() {
        let field = Field(label: "A", value: .text("x"))
        #expect(Self.draft([]) == .failure(.badFields))
        #expect((try? Self.draft(Array(repeating: field, count: 8)).get()) != nil)
        #expect(Self.draft(Array(repeating: field, count: 9)) == .failure(.badFields))
        for label in ["", " ", "a\nb", "a\u{202E}", String(repeating: "x", count: 61)] {
            #expect(!ChatAnswerDraft.isValidLabel(label))
            // Also when the field is empty.
            #expect(Self.draft([field, Field(label: label, value: nil)]) == .failure(.badLabel))
        }
        let long = Field(label: "A", value: .text(String(repeating: "x", count: 200)))
        #expect(Self.draft(Array(repeating: long, count: 6)) == .failure(.tooLarge))
    }

    @Test("The reasons hold no text of the form")
    func reasons() {
        guard case .failure(let error) = Self.draft("secret @codex") else {
            Issue.record("no error")
            return
        }
        #expect(!error.message.contains("secret") && !"\(error)".contains("secret"))
    }
}
