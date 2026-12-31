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

    @Test("The fixed start of an answer marks the last view with that title")
    func answeredViews() throws {
        func name(_ text: String) throws -> ChatViewName { try #require(.init(rawValue: text)) }
        let first = try name("aaaaa-22222")
        let second = try name("bbbbb-33333")
        let other = try name("ccccc-44444")
        let views = [(name: first, title: "Q"), (second, "Q"), (other, "The  other one")]
        func answered(_ message: String) -> Set<ChatViewName> {
            ChatAnswerDraft.answeredViews(in: message, among: views)
        }
        let text = try Self.draft([Field(label: "A", value: .text("x"))]).get()
        #expect(answered(text) == [second])
        // The user can write before it and after it, and an agent program can
        // change the spaces.
        #expect(answered("Yes.\n" + text + " Go on.") == [second])
        #expect(answered("My answer  to\n\"The other one\": A: y.") == [other])
        #expect(answered(text + " My answer to \"The other one\": A: y.") == [second, other])
        for message in [
            "", "Q", "My answer to \"q\": A: x.", "My answer to \"Q\"", "My answer to Q: A: x.",
            "My answer to \"Qa\": A: x.",
        ] {
            #expect(answered(message).isEmpty, Comment(rawValue: message))
        }
        #expect(ChatAnswerDraft.answeredViews(in: text, among: []).isEmpty)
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

    @Test("An answer never names a file: an agent program would attach it")
    func files() {
        for value in ["@/etc/hosts", "see @~/notes", "a\n@./a.swift", "(@/x", "@../x", "@\"a b\""] {
            #expect(ChatMentionNames.hasFilePath(in: value), Comment(rawValue: value))
            #expect(!ChatMentionNames.hasName(in: value), Comment(rawValue: value))
            #expect(Self.draft(value) == .failure(.namesFile), Comment(rawValue: value))
            #expect(!ChatAnswerDraft.isValidLabel(value.replacing("\n", with: " ")))
        }
        for text in ["me@/x", "a @ /x", "@ ~", "5 @, /x", "", "@", "/x ~/y ./z"] {
            #expect(!ChatMentionNames.hasFilePath(in: text), Comment(rawValue: text))
        }
        #expect(ChatViewEnvelope.titleProblem("Look at @/etc") != nil)
    }

    @Test("The number of a sound. A file name that names an agent or a file stays out")
    func sound() throws {
        func text(_ name: String) -> String { ChatAnswerDraft.soundText(number: 3, name: name) }
        #expect(text("cedar.wav") == "Number 3 (cedar.wav)")
        #expect(text("two (1) words.wav") == "Number 3 (two (1) words.wav)")
        for name in ["@codex.wav", "a @codex b.wav", "@~.wav", "a\nb.wav", "a\u{202E}b.wav"] {
            #expect(text(name) == "Number 3", Comment(rawValue: name))
        }
        try ChatAnswerDraft.check("Number 12")
        for other in ["Number", "Number 0", "Number 3 and more", "Number 3 ()", "/quit"] {
            #expect(throws: ChatAnswerDraftError.badTitle, Comment(rawValue: other)) {
                try ChatAnswerDraft.check(other)
            }
        }
    }

    private static func question(_ rows: [String], title: String = "Which look?") throws
        -> ChatViewBlock
    {
        let source = (["```rafu", "choice: " + title] + rows + ["```"]).joined(separator: "\n")
        guard case .view(let block, _)? = ChatReplySplitter.parts(of: source).first else {
            throw CocoaError(.coderInvalidValue)
        }
        return block
    }

    private static func choices(_ block: ChatViewBlock) -> [Result<String, ChatAnswerDraftError>] {
        guard case .choice(let answers) = block.content else { return [] }
        return answers.map { answer in
            Result { () throws(ChatAnswerDraftError) in
                try ChatAnswerDraft.text(question: block.title ?? "", answer: answer)
            }
        }
    }

    @Test("The text of a choice, and what it refuses")
    func choice() throws {
        let block = try Self.question([
            "a | Flat", "b | Quiet card. | thin line", "c | Ask @codex", "d | Read @/etc/hosts",
            "e | /clear", "f | !ls",
        ])
        #expect(
            Self.choices(block) == [
                .success(#"For "Which look?" I choose a: Flat."#),
                .success(#"For "Which look?" I choose b: Quiet card."#), .failure(.namesAgent),
                .failure(.namesFile), .success(#"For "Which look?" I choose e: /clear."#),
                .success(#"For "Which look?" I choose f: !ls."#),
            ])
        let named = try Self.question(["a | Yes", "b | No"], title: "Shall @codex do it?")
        #expect(Self.choices(named) == [.failure(.namesAgent), .failure(.namesAgent)])
        let file = try Self.question(["a | Yes", "b | No"], title: "Delete @~/x ?")
        #expect(Self.choices(file) == [.failure(.namesFile), .failure(.namesFile)])
    }

    @Test("Only a text that Rafu made passes")
    func check() {
        for text in ["/clear", "!ls", " For \"Q\" I choose a: b.", "Do it", ""] {
            #expect(throws: ChatAnswerDraftError.badTitle) { try ChatAnswerDraft.check(text) }
        }
        #expect(throws: ChatAnswerDraftError.controlCharacter) {
            try ChatAnswerDraft.check("For \"Q\" I choose a: b.\n/clear")
        }
    }

    @Test("A message tells which answer it has")
    func sent() throws {
        let block = try Self.question(["a | Flat", "b | Quiet  card", "aa | Flat"])
        func answer(_ message: String) -> String? {
            ChatAnswerDraft.answer(in: message, to: block)
        }
        #expect(answer(#"For "Which look?" I choose a: Flat."#) == "a")
        #expect(answer(#"For "Which look?" I choose aa: Flat."#) == "aa")
        // As a program can record it: one line, with one space between the words.
        #expect(answer(#"First. For "Which look?" I choose b: Quiet card. Thanks"#) == "b")
        #expect(answer(#"For "Which look?" I choose a: Flat, no"#) == nil)
        #expect(answer(#"For "Which?" I choose a: Flat."#) == nil)
        #expect(answer("a") == nil)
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
