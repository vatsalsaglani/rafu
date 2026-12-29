import Foundation
import Testing

@testable import RafuCore

@Suite("The name of a rich view, and the block with it")
struct ChatViewReferenceTests {
    /// SplitMix64. A generator that always gives one value never ends
    /// `Int.random(in:using:)`, which draws again for some values.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let name = "k7m2q-9xdp4"

    private static func parts(_ block: [String], fence: String = "```") -> [ChatReplyPart] {
        ChatReplySplitter.parts(
            of: ([fence + "rafu"] + block + [fence]).joined(separator: "\n"))
    }

    private static func reason(_ block: [String]) -> ChatViewBlockError? {
        guard case .notAView(_, let reason, _) = parts(block).first else { return nil }
        return reason
    }

    @Test("Only the strict form is a name")
    func form() {
        #expect(ChatViewName(rawValue: Self.name)?.rawValue == Self.name)
        for text in [
            "", "k7m2q9xdp4", "k7m2q-9xdp", "k7m2q-9xdp44", "K7m2q-9xdp4", "k7m2q_9xdp4",
            "k7m20-9xdp4", "k7m21-9xdp4", "../..-a/b", "..../-....", "__proto__", "k7m2q-9xdp\n",
            "k7m2é-9xdp", "k7m2q\u{2010}9xdp4", "kkkkk-kkkk\0",
        ] {
            #expect(ChatViewName(rawValue: text) == nil, Comment(rawValue: text))
        }
    }

    @Test("A name comes from the generator, and always has the form", .timeLimit(.minutes(1)))
    func random() {
        var first = Seeded(state: 1)
        var same = Seeded(state: 1)
        let name = ChatViewName.random(using: &first)
        #expect(name == ChatViewName.random(using: &same))
        #expect(name != ChatViewName.random(using: &first))
        var system = SystemRandomNumberGenerator()
        let names = (0..<200).map { _ in ChatViewName.random(using: &system) }
        #expect(names.allSatisfy { ChatViewName(rawValue: $0.rawValue) != nil })
        #expect(Set(names).count == 200)
    }

    @Test("A coded name with another form is refused")
    func coding() throws {
        let name = try #require(ChatViewName(rawValue: Self.name))
        let data = try JSONEncoder().encode([name])
        #expect(try JSONDecoder().decode([ChatViewName].self, from: data) == [name])
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode([ChatViewName].self, from: Data(#"["../../../a"]"#.utf8))
        }
    }

    @Test("The head line and one name make a view")
    func good() throws {
        for (head, look, title) in [
            ("view: State", nil, "State"), ("view card: State", ChatViewLook.card, "State"),
            ("view", nil, nil),
        ] as [(String, ChatViewLook?, String?)] {
            guard case .view(let block, _) = Self.parts([head, Self.name]).first else {
                Issue.record("not a view")
                continue
            }
            #expect(block.kind == .view && block.look == look && block.title == title)
            #expect(block.content == .view(name: try #require(ChatViewName(rawValue: Self.name))))
            #expect(block.plainText == (title.map { "View: " + $0 } ?? "View"))
        }
    }

    @Test("Another count of lines, or another form of name, stays text")
    func bad() {
        #expect(Self.reason(["view: A"]) == .tooFewRows(minimum: 1))
        #expect(Self.reason(["view: A", Self.name, "x"]) == .tooManyRows(maximum: 1))
        #expect(Self.reason(["view: A", Self.name + " | x"]) == .cellCount(.view, found: 2))
        #expect(Self.reason(["view: A", " " + Self.name]) == .rowNotAtLeftEdge)
        #expect(Self.reason(["view: A", "K7M2Q-9XDP4"]) == .badViewName)
        #expect(Self.reason(["view: A", "../..-a/b"]) == .badViewName)
        #expect(Self.reason(["view: A", #"{"root":"r"}"#]) == .badViewName)
    }

    @Test("A block in a quote or in a longer fence is text")
    func quoted() {
        let block = "```rafu\nview: A\n\(Self.name)\n```"
        let quote = block.split(separator: "\n").map { "> " + $0 }.joined(separator: "\n")
        for reply in [quote, "````\n\(block)\n````"] {
            #expect(ChatReplySplitter.parts(of: reply) == [.text(reply)])
        }
    }

    @Test("A reply shows six views at most")
    func count() {
        let block = "```rafu\nview: A\n\(Self.name)\n```"
        let parts = ChatReplySplitter.parts(
            of: Array(repeating: block, count: 7).joined(separator: "\n"))
        #expect(parts.count == 7)
        #expect(parts.dropLast().allSatisfy { if case .view = $0 { true } else { false } })
        guard case .notAView(_, .tooManyViews, _) = parts.last else {
            Issue.record("block 7 is a view")
            return
        }
    }
}
