import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The attributed text of a reply")
@MainActor
struct ChatReplyTextBuilderTests {
    private func build(_ text: String) -> NSAttributedString {
        ChatReplyTextBuilder(
            style: .init(size: 15, text: .black, link: .blue, rule: .gray)
        ).build(text)
    }

    /// The text of the blocks, with a tab as "→".
    private func words(_ text: String) -> [String] {
        build(text).string.replacingOccurrences(of: "\t", with: "→").components(separatedBy: "\n")
    }

    @Test("Each block is a paragraph, with the mark of its list")
    func blocks() {
        #expect(
            words(
                "# A `b`\n\nsoft\nbreak\n\n3. c\n4. d\n   - e\n\n     f\n\n***\n\n```\ng\n\nh\n```")
                == ["A b", "soft break", "3.→c", "4.→d", "•→e", "f", "---", "g", "", "h"])
        #expect(words("- [ ] a\n- [x] b") == ["[ ]→a", "[x]→b"])
        #expect(words("a  \nb<br> c") == ["a\u{2028}b\u{2028}c"])
        #expect(words("1. - a").first == "1.→•→a")
        #expect(build("").length == 0)
        for sample in ChatReplyTextSamples.small + [ChatReplyTextSamples.long] {
            #expect(build(sample).string.last?.isNewline == false)
        }
    }

    @Test("An item with no text has its mark, and no letter that a copy would take")
    func emptyItems() {
        #expect(words("- a\n-\n- b") == ["•→a", "•→", "•→b"])
        #expect(words("1. a\n2.\n3. b") == ["1.→a", "2.→", "3.→b"])
        #expect(words("```\n- a\n-\n```") == ["- a", "-"])
        #expect(words("-\n  a") == ["•→a"])
        // A heading, not a list.
        #expect(words("Title\n-\n\ntext") == ["Title", "text"])
        #expect(!build("- a\n-\n- b").string.contains("\u{2060}"))
    }

    @Test("A link, a word of code and a strong word keep their form")
    func inline() throws {
        let text = build("A [link](https://example.com/a) `code` **strong** ~~old~~\n\n> quote")
        func value(_ key: NSAttributedString.Key, _ word: String) -> Any? {
            text.attribute(
                key, at: (text.string as NSString).range(of: word).location, effectiveRange: nil)
        }
        #expect(value(.link, "link") as? URL == URL(string: "https://example.com/a"))
        #expect(value(.foregroundColor, "link") as? NSColor == .blue)
        #expect(value(.link, "code") == nil)
        let code = try #require(value(.font, "code") as? NSFont)
        #expect(code.isFixedPitch && code.pointSize == 14)
        #expect(
            (value(.font, "strong") as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold)
                == true)
        #expect(value(.strikethroughStyle, "old") != nil)
        #expect(
            (value(.font, "quote") as? NSFont)?.fontDescriptor.symbolicTraits.contains(.italic)
                == true)
    }

    @Test("The colours of the code come from the highlighter, and never its text")
    func code() {
        var builder = ChatReplyTextBuilder(
            style: .init(size: 15, text: .black, link: .blue, rule: .gray))
        builder.highlight = { code, language in
            language == "swift"
                ? NSAttributedString(string: code, attributes: [.foregroundColor: NSColor.red])
                : NSAttributedString(string: "other")
        }
        let color = { (text: String) in
            builder.build(text).attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        }
        #expect(color("```swift\nlet\n```") == .red)
        #expect(color("```\nlet\n```") == .black)
        #expect(builder.build("```\nlet\n```").string == "let")
    }

    @Test(
        "The height is the one of MarkdownUI",
        arguments: [AppearanceReadingTextSize.small, .standard, .large])
    func height(reading: AppearanceReadingTextSize) async {
        var found: [String] = []
        for (index, sample) in (ChatReplyTextSamples.small + [ChatReplyTextSamples.long])
            .enumerated()
        {
            // A long line of code scrolls there and wraps here, so it gets the room.
            let isLong = index == ChatReplyTextSamples.small.count
            for width in isLong ? [900.0] : [680, 364] {
                let old = ChatReplyTextRig.rig(
                    sample, isSelectable: false, width: width, reading: reading)
                await PreviewRig.settle(old.hosting, 2)
                let new = ChatReplyTextRig.rig(
                    sample, isSelectable: true, width: width, reading: reading)
                let difference = new.size.height - old.size.height
                if abs(difference) > 1 {
                    found.append(
                        "sample \(index) at \(width): \(new.size.height), not \(old.size.height)")
                }
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }
}
