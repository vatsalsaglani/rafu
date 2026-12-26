import Foundation
import Testing

@testable import RafuApp

struct CanvasNoteSlashTests {
    private func query(_ marked: String) -> String? {
        let parts = marked.components(separatedBy: "|")
        return CanvasNoteTrigger.find(in: parts.joined(), caret: parts[0].utf16.count)?.query
    }

    @Test("The menu opens at the start of a line and after a space")
    func opens() {
        #expect(query("/|") == "")
        #expect(query("a\n/he|") == "he")
        #expect(query("text /h|") == "h")
        #expect(query("- /|") == "")
        #expect(query("hi @co|") == "co")
    }

    @Test("A path, a date, a word with a slash and code open nothing")
    func staysClosed() {
        #expect(query("and/or|") == nil)
        #expect(query("/usr/bin|") == nil)
        #expect(query("12/26|") == nil)
        #expect(query("/head |") == nil)
        #expect(query("me@example|") == nil)
        #expect(query("```\n/|\n```") == nil)
        #expect(query("/" + String(repeating: "a", count: 19) + "|") == nil)
        #expect(query("|/") == nil)
    }

    @Test("Groups and order of the prototype; no entry for pictures")
    func order() {
        let items = CanvasNoteMenuItem.slash
        #expect(
            items.map(\.title) == [
                "Text", "Heading 1", "Heading 2", "Heading 3", "Quote", "Callout", "Code",
                "Divider", "To-do list", "Bulleted list", "Numbered list", "Table", "Diagram",
                "Link to an agent or card",
            ])
        var groups: [String] = []
        for item in items where groups.last != item.group { groups.append(item.group) }
        #expect(groups == ["Basic", "Lists", "Media", "Rafu"])
        #expect(CanvasNoteMenuItem.filtered("image").isEmpty)
        #expect(CanvasNoteMenuItem.filtered("picture").isEmpty)
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test("The filter puts a word that starts with it before the rest")
    func filter() {
        #expect(
            CanvasNoteMenuItem.filtered("HE").map(\.title)
                == ["Heading 1", "Heading 2", "Heading 3"])
        #expect(CanvasNoteMenuItem.filtered("todo").map(\.title) == ["To-do list"])
        #expect(CanvasNoteMenuItem.filtered("zzz").isEmpty)
    }

    @Test("The menu of a block does not offer its own kind")
    func blockMenu() {
        let heading = CanvasNoteMenuItem.block(.heading(2))
        #expect(!heading.contains { $0.title == "Heading 2" })
        #expect(heading.contains { $0.title == "Heading 1" })
        #expect(heading.suffix(4).map(\.title) == ["Move up", "Move down", "Duplicate", "Delete"])
        #expect(CanvasNoteMenuItem.block(.rule).count == 4)
    }

    @Test("A link to an agent is a normal Markdown link")
    func mentions() throws {
        let agent = CanvasNoteMentionTarget(
            id: UUID(), title: "Co[de]x", isAgent: true, hint: "Agent", icon: .agent(.codex))
        let card = CanvasNoteMentionTarget(
            id: UUID(), title: "Plan", isAgent: false, hint: "Note", icon: .drawn(.text))
        #expect(
            agent.markdown == "[@Codex](rafu://node/\(agent.id.uuidString.lowercased()))")
        #expect(
            CanvasNoteMenuItem.mentions([card, agent], "").map(\.group) == [
                "Agents", "Board items",
            ])
        #expect(CanvasNoteMenuItem.mentions([card, agent], "pl").map(\.title) == ["Plan"])
        let inline = try #require(CanvasNoteInline(agent.markdown, baseURL: nil))
        #expect(inline.runs.map(\.node) == [agent.id])
        #expect(CanvasNoteMentionTarget.node(of: URL(string: "https://node/x")!) == nil)
    }
}

struct CanvasNoteInlineTests {
    private func runs(_ text: String) -> [CanvasNoteInline.Run] {
        CanvasNoteInline(text, baseURL: nil)?.runs ?? []
    }

    @Test("Bold, italic, code, strikethrough and links")
    func styles() {
        let found = runs("a **b** *c* `d` ~~e~~ [f](https://example.com)")
        #expect(found.map(\.text).joined() == "a b c d e f")
        #expect(found.filter(\.isBold).map(\.text) == ["b"])
        #expect(found.filter(\.isItalic).map(\.text) == ["c"])
        #expect(found.filter(\.isCode).map(\.text) == ["d"])
        #expect(found.filter(\.isStruck).map(\.text) == ["e"])
        #expect(found.last?.link?.absoluteString == "https://example.com")
    }

    @Test("Highlights")
    func highlights() {
        #expect(runs("a ==b **c**== d").filter(\.isHighlighted).map(\.text) == ["b ", "c"])
        #expect(runs("a ==b").map(\.text).joined() == "a ==b")
        #expect(runs("if a==b or c==d").map(\.text).joined() == "if a==b or c==d")
        #expect(runs("`a ==b==`").map(\.text) == ["a ==b=="])
        #expect(runs("a === b === c").map(\.text).joined() == "a === b === c")
    }

    @Test("Line breaks as in Markdown")
    func breaks() {
        #expect(CanvasNoteInline("a\nb", baseURL: nil)?.plain == "a b")
        #expect(CanvasNoteInline("a  \nb", baseURL: nil)?.plain == "a\nb")
        #expect(CanvasNoteInline("a\\\nb", baseURL: nil)?.plain == "a\nb")
    }

    @Test("Pictures and HTML go to the other renderer")
    func others() {
        #expect(CanvasNoteInline("![a](b.png)", baseURL: nil) == nil)
        #expect(CanvasNoteInline("a <b>c</b>", baseURL: nil) == nil)
    }
}

struct CanvasNoteRowsTests {
    private func rows(_ source: String) -> [CanvasNoteRow] {
        CanvasNoteRow.rows(in: source, layout: CanvasNoteLayout(.panel), baseURL: nil)
    }

    @Test("One row for each block, with its text")
    func rows() {
        let found = rows(
            "# Title ##\n\ntext\n\n- [x] a\n  - b\n\n> [!WARNING]\n> c\n\n```swift\nd\n```\n")
        #expect(found[0].face == .heading(1, isTitle: true))
        #expect(found[0].inline?.plain == "Title")
        #expect(found[2].face == .task(isDone: true, checkOffset: 21))
        #expect(found[3].face == .bullet)
        #expect(found[3].depth == 1)
        #expect(found[4].face == .callout(.warning, name: "WARNING"))
        #expect(found[4].inline?.plain == "c")
        #expect(found[5].face == .code)
        #expect(found[5].inline == nil)
    }

    @Test("Numbers go on from the first one, also after nested items")
    func numbers() {
        let faces = rows("3. a\n   1. x\n   1. y\n3. b\n\ntext\n\n1. c").map(\.face)
        #expect(
            faces == [.number(3), .number(1), .number(2), .number(4), .paragraph, .number(1)])
    }

    @Test("A heading 1 is the title only at the top")
    func title() {
        #expect(rows("text\n\n# A")[1].face == .heading(1, isTitle: false))
    }
}
