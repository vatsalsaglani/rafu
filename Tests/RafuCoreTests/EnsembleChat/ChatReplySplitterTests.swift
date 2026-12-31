import Foundation
import Testing

@testable import RafuCore

@Suite("A reply taken apart into text and views")
struct ChatReplySplitterTests {
    static let facts = "```rafu\nfacts\na | 1\nb | 2\n```"

    /// A short picture of the parts: `text`, the kind of a view, or `!` and the
    /// category of the reason.
    static func shape(_ reply: String) -> [String] {
        ChatReplySplitter.parts(of: reply).map { part in
            switch part {
            case .text: "text"
            case .view(let block, _): block.kind.rawValue
            case .notAView(_, let reason, _): "!" + reason.category
            }
        }
    }

    @Test("Text and views alternate, and each keeps its own lines")
    func alternate() throws {
        let reply = "One.\n\n\(Self.facts)\n\nTwo.\n\(Self.facts)\n"
        let parts = ChatReplySplitter.parts(of: reply)
        #expect(Self.shape(reply) == ["text", "facts", "text", "facts"])
        #expect(parts.first == .text("One.\n"))
        guard case .view(_, let source) = parts[1] else {
            Issue.record("Not a view")
            return
        }
        #expect(source == Self.facts)
        #expect(parts[2] == .text("\nTwo."))
    }

    @Test("A block at the start and at the end of a reply")
    func ends() {
        #expect(Self.shape(Self.facts) == ["facts"])
        #expect(Self.shape(Self.facts + "\n") == ["facts"])
        #expect(Self.shape(Self.facts + "\n\n" + Self.facts) == ["facts", "facts"])
    }

    @Test("CRLF line breaks give the same views")
    func crlf() throws {
        let reply = "One.\nTwo.\n\(Self.facts)\nThree.".replacingOccurrences(of: "\n", with: "\r\n")
        let parts = ChatReplySplitter.parts(of: reply)
        #expect(Self.shape(reply) == ["text", "facts", "text"])
        #expect(parts.first == .text("One.\r\nTwo."))
        #expect(parts.last == .text("Three."))
        guard case .view(let block, let source) = parts[1] else {
            Issue.record("Not a view")
            return
        }
        #expect(source == Self.facts)
        #expect(
            block.content
                == .facts([
                    .init(mark: nil, label: "a", value: "1"),
                    .init(mark: nil, label: "b", value: "2"),
                ]))
    }

    @Test(
        "A reply with no block is one text part, unchanged",
        arguments: [
            "", "  \n", "Plain.\r\n\r\nText.\n", "Write ```rafu in a line.", "```swift\nlet a\n```",
            "```rafu \nfacts\na | 1\nb | 2\n```", "````rafu\nfacts\n````", " ```rafu\nfacts\n ```",
            "```rafu-json\n{}\n```", "> ```rafu\n> facts\n> a | 1\n> b | 2\n> ```",
            "````markdown\n```rafu\nfacts\na | 1\nb | 2\n```\n````",
            "~~~\n```rafu\nfacts\na | 1\nb | 2\n```\n~~~",
            "````\n\n```rafu\nfacts\n```",
        ])
    func noBlock(reply: String) {
        #expect(ChatReplySplitter.parts(of: reply) == [.text(reply)])
    }

    @Test("A block in a list is not a view")
    func list() {
        let reply = "- item\n  ```rafu\n  facts\n  a | 1\n  b | 2\n  ```"
        #expect(ChatReplySplitter.parts(of: reply) == [.text(reply)])
    }

    @Test("A block after a quote, a list or a closed fence is at the top level")
    func after() {
        for start in [
            "> quote", "- item", "```swift\nlet a\n```", "```\n~~~\n```", "~~~~\n```\n~~~~~  ",
            "1. Run:\n\n   ```bash\n   make\n   ```", "```make``` runs the build.",
        ] {
            #expect(Self.shape(start + "\n" + Self.facts) == ["text", "facts"], "\(start)")
        }
    }

    @Test("A block with no end line holds the rest of the reply")
    func noEndLine() {
        for reply in ["Now:\n```rafu\nsteps\n+ a", "Now:\n```rafu\nsteps\n+ a\n\n"] {
            #expect(
                ChatReplySplitter.parts(of: reply).last
                    == .notAView(source: "```rafu\nsteps\n+ a", reason: .noEndLine, line: nil))
        }
        #expect(Self.shape("```rafu") == ["!noEndLine"])
        // The end line is exact too.
        #expect(Self.shape("```rafu\nfacts\na | 1\nb | 2\n``` ") == ["!noEndLine"])
    }

    @Test("A wrong block has its source, its reason and the line of the fault")
    func wrongBlock() {
        let source = "```rafu\nchoice: Which?\na | Beta\nThe other one\n```"
        #expect(
            ChatReplySplitter.parts(of: source)
                == [
                    .notAView(source: source, reason: .cellCount(.choice, found: 1), line: 3)
                ])
        let empty = "```rafu\n```"
        #expect(
            ChatReplySplitter.parts(of: empty)
                == [.notAView(source: empty, reason: .noKind, line: 1)])
    }

    @Test("The wrong reply of the prototype: one block is repaired, one stays text")
    func wrongReply() {
        let reply = [
            "The plan has three steps.", "",
            "```rafu", "steps: Plan", "+ Read the code", "Write the parser", "- Test", "```", "",
            "The work in time:", "",
            "```rafu", "gantt: Work", "Parser | Mon | Wed", "Views | Wed | Fri", "```", "",
            "This is how I write a view:", "",
            "````markdown", "```rafu", "facts: Example", "Version | 1.8.2", "Passed | 412", "```",
            "````",
        ].joined(separator: "\n")
        #expect(
            Self.shape(reply) == ["text", "steps", "text", "!unknownKind", "text"])
    }

    @Test("A reply has six views; block seven and later stay text")
    func viewsPerReply() {
        func reply(_ count: Int) -> String {
            Array(repeating: Self.facts, count: count).joined(separator: "\n\ntext\n\n")
        }
        func views(_ reply: String) -> [String] { Self.shape(reply).filter { $0 != "text" } }
        #expect(views(reply(6)) == Array(repeating: "facts", count: 6))
        #expect(
            views(reply(8))
                == Array(repeating: "facts", count: 6) + ["!tooManyViews", "!tooManyViews"])
        // A wrong block counts too.
        #expect(
            views("```rafu\ngantt\n```\n" + reply(6))
                == ["!unknownKind"] + Array(repeating: "facts", count: 5) + ["!tooManyViews"])
    }

    @Test("A reply of more than 24,000 bytes is plain text")
    func replyBytes() {
        let start = Self.facts + "\n"
        let full = start + String(repeating: "x", count: 24_000 - start.utf8.count)
        #expect(full.utf8.count == 24_000)
        #expect(Self.shape(full) == ["facts", "text"])
        #expect(ChatReplySplitter.parts(of: full + "x") == [.text(full + "x")])
    }

    @Test("Much hostile input gives parts and stops")
    func hostile() {
        #expect(Self.shape(String(repeating: "```rafu\n", count: 3_000)) == ["!noEndLine"])
        #expect(
            Self.shape(String(repeating: "```\n", count: 5_000) + "```rafu")
                == ["text", "!noEndLine"])
        #expect(
            Self.shape(String(repeating: "```rafu\n```\n", count: 2_000)).count == 2_000)
    }

    @Test("Printing the parts shows none of the reply")
    func redaction() {
        let parts = ChatReplySplitter.parts(
            of: "secret\n```rafu\nfacts\nsecret | 1\nb | 2\n```\n```rafu\nsecret\n```")
        var printed = "\(parts)"
        dump(parts, to: &printed)
        #expect(parts.count == 3)
        #expect(!printed.contains("secret"))
    }
}
