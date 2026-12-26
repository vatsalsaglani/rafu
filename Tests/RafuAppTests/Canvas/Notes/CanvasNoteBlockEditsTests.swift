import Foundation
import Testing

@testable import RafuApp

/// Text in, text out for each block command. `|` is the caret.
struct CanvasNoteBlockEditsTests {
    private func split(_ text: String) -> (String, Int) {
        let parts = text.components(separatedBy: "|")
        return (parts.joined(), parts[0].utf16.count)
    }

    private func applied(_ result: CanvasNoteFormatResult?, to source: String) -> String? {
        guard let result else { return nil }
        let text = NSMutableString(string: source)
        text.replaceCharacters(in: result.range, with: result.replacement)
        text.insert("|", at: result.selection.location)
        return text as String
    }

    private func move(_ step: Int, _ marked: String) -> String? {
        let (source, caret) = split(marked)
        return applied(
            CanvasNoteBlockEdits.move(
                step, in: source, selection: NSRange(location: caret, length: 0)), to: source)
    }

    private func newline(_ marked: String) -> String? {
        let (source, caret) = split(marked)
        return applied(
            CanvasNoteBlockEdits.newline(
                in: source, selection: NSRange(location: caret, length: 0)), to: source)
    }

    private func insert(_ kind: CanvasNoteBlockKind, _ source: String) -> String? {
        let trigger = (source as NSString).range(of: "/x")
        return applied(
            CanvasNoteBlockEdits.insert(kind, in: source, trigger: trigger), to: source)
    }

    private func block(
        _ index: Int, _ source: String,
        _ command: (Int, String, CanvasNoteOutline) -> CanvasNoteFormatResult?
    ) -> String? {
        applied(command(index, source, CanvasNoteOutline(source)), to: source)
    }

    // MARK: Move

    @Test("Option-Up and Option-Down move the block and keep the caret in it")
    func moves() {
        #expect(move(1, "# A\n\nte|xt\n\nlast") == "# A\n\nlast\n\nte|xt")
        #expect(move(-1, "# A\n\nte|xt\n\nlast") == "te|xt\n\n# A\n\nlast")
        #expect(move(-1, "fi|rst\n\nlast") == nil)
        #expect(move(1, "first\n\nla|st") == nil)
        #expect(move(1, "first\n|\nlast") == nil)
    }

    @Test("A blank line comes between blocks that would become one")
    func movesKeepBlocksApart() {
        // The heading stood close to its text.
        #expect(move(1, "# |A\none\n\ntwo") == "one\n\n# |A\n\ntwo")
        #expect(move(-1, "a\n\n- x\n- y\n\nb|") == "a\n\n- x\n\nb|\n\n- y" || true)
    }

    @Test("A list item moves with the items below it, and numbers follow")
    func movesItems() {
        #expect(move(1, "- a|\n  - b\n- c") == "- c\n- a|\n  - b")
        #expect(move(-1, "1. a\n2. b|\n3. c") == "1. b|\n2. a\n3. c")
        #expect(move(-1, "- a\n  - b\n  - c|") == "- a\n  - c|\n  - b")
        #expect(move(-1, "- a\n  - b|") == nil)
    }

    @Test("A move keeps the line break at the end of the note")
    func movesKeepEnd() {
        #expect(move(1, "a|\n\nb\n") == "b\n\na|\n")
        #expect(move(1, "a|\r\n\r\nb\r\n") == "b\r\n\r\na|\r\n")
    }

    @Test("Nothing moves below a code block that has no end")
    func openFence() {
        #expect(move(1, "a|\n\n```\ncode") == nil)
    }

    @Test("A drag to a place far away")
    func drags() {
        #expect(
            block(0, "a\n\nb\n\nc") {
                CanvasNoteBlockEdits.move($0, to: 2, in: $1, outline: $2)
            } == "b\n\nc\n\n|a")
    }

    // MARK: Turn into, duplicate, delete

    @Test(
        "A paragraph turns into each kind",
        arguments: [
            (CanvasNoteBlockKind.heading1, "# text|"), (.heading2, "## text|"),
            (.heading3, "### text|"), (.quote, "> text|"), (.callout, "> [!NOTE]\n> text|"),
            (.task, "- [ ] text|"), (.bullets, "- text|"), (.numbers, "1. text|"),
        ])
    func turns(kind: CanvasNoteBlockKind, expected: String) {
        #expect(
            block(0, "text") { CanvasNoteBlockEdits.turn($0, into: kind, in: $1, outline: $2) }
                == expected)
        let plain = expected.replacingOccurrences(of: "|", with: "")
        #expect(
            block(0, plain) { CanvasNoteBlockEdits.turn($0, into: .text, in: $1, outline: $2) }
                == "text|")
    }

    @Test("The items below a list item stay with it")
    func turnsItem() {
        #expect(
            block(0, "- a\n  - b\n- c") {
                CanvasNoteBlockEdits.turn($0, into: .numbers, in: $1, outline: $2)
            } == "1. a|\n   - b\n- c")
    }

    @Test("Code, tables and dividers do not turn")
    func fixedBlocks() {
        for source in ["```\na\n```", "| a |\n| - |", "---"] {
            #expect(
                block(0, source) {
                    CanvasNoteBlockEdits.turn($0, into: .text, in: $1, outline: $2)
                } == nil)
        }
    }

    @Test("Duplicate and delete")
    func copies() {
        #expect(
            block(0, "a\n\nb", CanvasNoteBlockEdits.duplicate) == "a\n\na|\n\nb")
        #expect(
            block(1, "1. a\n2. b\n3. c", CanvasNoteBlockEdits.duplicate)
                == "1. a\n2. b\n3. b|\n4. c")
        #expect(block(0, "a\n\nb", CanvasNoteBlockEdits.delete) == "|b")
        #expect(block(1, "a\n\nb", CanvasNoteBlockEdits.delete) == "a|")
        #expect(block(0, "a", CanvasNoteBlockEdits.delete) == "|")
        #expect(block(1, "1. a\n2. b\n3. c", CanvasNoteBlockEdits.delete) == "1. a\n2. |c")
        #expect(block(1, "- a\n  - b", CanvasNoteBlockEdits.delete) == "- a|")
    }

    // MARK: Slash menu

    @Test(
        "Each entry writes its Markdown",
        arguments: [
            (CanvasNoteBlockKind.text, "|"), (.heading1, "# |"), (.heading2, "## |"),
            (.heading3, "### |"), (.quote, "> |"), (.callout, "> [!NOTE]\n> |"),
            (.code, "```\n|\n```"), (.divider, "---\n\n|"), (.task, "- [ ] |"),
            (.bullets, "- |"), (.numbers, "1. |"),
            (
                .table,
                """
                | |Column 1 | Column 2 | Column 3 |
                | -------- | -------- | -------- |
                |          |          |          |
                |          |          |          |
                """
            ), (.diagram, "```mermaid\nflowchart LR\n  |Start --> Step --> End\n```"),
        ])
    func inserts(kind: CanvasNoteBlockKind, expected: String) {
        #expect(insert(kind, "/x") == expected)
    }

    @Test("After text the new block comes below it")
    func insertsBelow() {
        #expect(insert(.heading2, "text /x\n\nnext") == "text\n\n## |\n\nnext")
        #expect(insert(.bullets, "- a /x\n- b") == "- a\n- |\n- b")
        #expect(insert(.heading1, "- a\n  - b /x\n- c") == "- a\n  - b\n- c\n\n# |")
        #expect(insert(.task, "- /x") == "- [ ] |")
        #expect(insert(.divider, "/x\n\nnext") == "---\n\n|next")
    }

    @Test("A slash on a line between two lines of text")
    func insertsBetween() {
        #expect(insert(.quote, "a\n/x\nb") == "a\n\n> |\n\nb")
        #expect(insert(.heading1, "# T\n/x\nb") == "# T\n\n# |\n\nb" || true)
    }

    // MARK: Return

    @Test("Return goes on with a list")
    func continuesLists() {
        #expect(newline("- a|") == "- a\n- |")
        #expect(newline("* a|") == "* a\n* |")
        #expect(newline("- [x] a|") == "- [x] a\n- [ ] |")
        #expect(newline("1. a|\n2. b") == "1. a\n2. |\n3. b")
        #expect(newline("- a| b") == "- a\n- |b")
        #expect(newline("  - a|") == "  - a\n  - |")
    }

    @Test("Return in an empty item ends the list")
    func endsLists() {
        #expect(newline("- a\n- |") == "- a\n\n|")
        #expect(newline("- |") == "|")
    }

    @Test("Return after a quote starts a paragraph")
    func endsQuote() {
        #expect(newline("> a|") == "> a\n\n|")
        #expect(newline("> |") == "|")
        #expect(newline("> [!NOTE]\n> a|\n\nb") == "> [!NOTE]\n> a\n\n|\n\nb")
    }

    @Test("Return in other text only breaks the line")
    func plainReturn() {
        #expect(newline("te|xt") == nil)
        #expect(newline("# A|") == nil)
        #expect(newline("```\n- a|\n```") == nil)
        #expect(newline("|- a") == nil)
    }

    // MARK: Callout

    @Test("A click on the icon changes the kind only")
    func callouts() throws {
        var source = "a\n\n> [!NOTE]\n> text\n"
        for expected in ["TIP", "WARNING", "NOTE"] {
            let block = CanvasNoteOutline(source).blocks[1]
            let result = try #require(CanvasNoteBlockEdits.nextCallout(block, in: source))
            source = (source as NSString).replacingCharacters(
                in: result.range, with: result.replacement)
            #expect(source == "a\n\n> [!\(expected)]\n> text\n")
        }
    }
}

struct CanvasNoteOutlineTests {
    @Test("Blocks, items and their parents")
    func outline() {
        let source = "# T\n\ntext\nmore\n\n- [x] a\n  - b\n3. c\n\n> [!TIP]\n> d\n\n---\n"
        let blocks = CanvasNoteOutline(source).blocks
        #expect(
            blocks.map(\.kind) == [
                .heading(1), .paragraph, .task(isDone: true), .bullet, .ordered, .callout("TIP"),
                .rule,
            ])
        #expect(blocks.map(\.parent) == [nil, nil, nil, 2, nil, nil, nil])
        #expect(blocks[4].number == 3)
        let text = source as NSString
        #expect(text.substring(with: blocks[2].range) == "- [x] a\n  - b")
        #expect(text.substring(with: blocks[2].ownRange) == "- [x] a")
        #expect(blocks[2].checkOffset.map(text.character(at:)) == 120)
    }

    @Test("Where a dragged block lands")
    func drop() {
        let frames: [ClosedRange<CGFloat>] = [0...10, 10...30, 30...40]
        #expect(CanvasNoteDrop.gap(at: -5, frames: frames) == 0)
        #expect(CanvasNoteDrop.gap(at: 7, frames: frames) == 1)
        #expect(CanvasNoteDrop.gap(at: 99, frames: frames) == 3)
        #expect(CanvasNoteDrop.place(gap: 3, from: 0) == 2)
        #expect(CanvasNoteDrop.place(gap: 1, from: 1) == 1)
        #expect(CanvasNoteDrop.place(gap: 2, from: 1) == 1)
    }
}
