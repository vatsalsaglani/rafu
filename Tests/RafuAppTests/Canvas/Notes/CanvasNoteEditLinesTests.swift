import AppKit
import Testing

@testable import RafuApp

/// Edit mode as a user has it: most of it with Live Markdown off.
@Suite("The lines of a note in Edit mode", .serialized)
@MainActor
struct CanvasNoteEditLinesTests {
    typealias Harness = CanvasNoteLiveDrawingTests.Harness

    // MARK: The last line

    /// The fragments of the layout, from the top.
    private func fragments(_ harness: Harness) -> [NSTextLayoutFragment] {
        var result: [NSTextLayoutFragment] = []
        harness.view.textLayoutManager?.enumerateTextLayoutFragments(
            from: nil, options: [.ensuresLayout, .ensuresExtraLineFragment]
        ) {
            result.append($0)
            return true
        }
        return result
    }

    @Test(
        "A box or a picture is below its line, also on the last line of the note",
        arguments: ["![]()", "![A caption](a.png)"], [false, true])
    func boxBelow(line: String, isLive: Bool) throws {
        var heights: [CGFloat] = []
        for end in ["", "\n", "\n\nText"] {
            // Many lines: the view must also grow for the last one.
            let harness = Harness(
                String(repeating: "One\n\n", count: 30) + line + end, live: isLive, height: 200)
            harness.caret(harness.offset("!["))
            harness.view.scrollToEndOfDocument(nil)
            harness.layout()
            let widget = try #require(
                harness.live.visibleWidgets().first {
                    switch $0.kind {
                    case .emptyFrame, .picture: true
                    default: false
                    }
                }, "\(end.debugDescription)")
            let source = try #require(harness.view.firstLine(at: harness.offset("![")))
            #expect(widget.frame.minY >= source.maxY, "\(end.debugDescription)")
            #expect(harness.view.frame.height >= widget.frame.maxY, "\(end.debugDescription)")
            if !end.isEmpty {
                // The caret below has its own space.
                let last = try #require(fragments(harness).last)
                let below =
                    last.layoutFragmentFrame.maxY + harness.view.textContainerOrigin.y
                    - (last.textLineFragments.last?.typographicBounds.height ?? 0)
                #expect(below >= widget.frame.maxY, "\(end.debugDescription)")
            }
            heights.append(widget.frame.minY - source.maxY)
        }
        #expect(abs(heights[0] - heights[1]) < 0.5)
        #expect(abs(heights[0] - heights[2]) < 0.5)
    }

    @Test(
        "The box of a callout, code or a table ends with its last line",
        arguments: [
            "> [!NOTE]\n> a", "```\na\n```", "```mermaid\nflowchart LR\n  A --> B\n```",
            "| a |\n| - |\n| b |", "> a",
        ])
    func boxEnds(block: String) throws {
        func height(_ end: String) throws -> CGFloat {
            let harness = Harness("One\n\n" + block + end)
            harness.caret(0)
            let last = fragments(harness).last {
                $0 is CanvasNoteLiveFragment
            }
            return try #require(last as? CanvasNoteLiveFragment).ownHeight
        }
        let normal = try height("\n\nText")
        #expect(abs(try height("") - normal) < 0.5)
        #expect(abs(try height("\n") - normal) < 0.5)
    }

    // MARK: The empty frame

    @Test("Return in the empty frame chooses its picture; Down starts a line below it")
    func frameKeys() {
        let harness = Harness("One\n\n![]()", live: false)
        var asked: [Int] = []
        harness.note.tools.choosePicture = { asked.append(harness.view.selectedRange().location) }
        harness.caret(10)
        harness.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(asked == [5])
        #expect(harness.view.string == "One\n\n![]()")
        // The picture goes into the frame, from each place of the caret in it.
        for caret in [5, 10] {
            #expect(harness.note.insert([CanvasNotePicture(path: "p.png")], at: .caret(caret)))
            #expect(harness.view.string == "One\n\n![](p.png)\n\n")
            harness.note.undo()
        }
        harness.caret(10)
        harness.view.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(harness.view.string == "One\n\n![]()\n")
        #expect(harness.view.selectedRange().location == 11)
        harness.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(harness.view.string == "One\n\n![]()\n\n")
        #expect(asked == [5])
    }

    @Test("The source of the empty frame is dim, and other text is not")
    func frameIsDim() throws {
        let harness = Harness("One\n\n![]()\n", live: false)
        harness.caret(0)
        let color =
            harness.live.paragraph(atOffset: 5)?.attributedString
            .attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let style = CanvasNoteEditStyle(palette: RafuThemeCatalog.indigo.palette, baseSize: 14)
        #expect(color == style.muted)
        let stored =
            harness.view.textStorage?.attribute(.foregroundColor, at: 5, effectiveRange: nil)
            as? NSColor
        #expect(stored != style.muted)
    }

    @Test(
        "A click on the frame opens the panel, in the side panel and on a zoomed card",
        .timeLimit(.minutes(5)), arguments: MountedNotes.Place.allCases, ["", "\n"])
    fileprivate func frameClick(place: MountedNotes.Place, end: String) async throws {
        let mounted = try await MountedNotes(place, text: "One\n\n![]()" + end)
        defer { mounted.close() }
        if place == .board {
            var viewport = mounted.board.viewport
            viewport.scale = 1.25
            mounted.board.setViewport(viewport)
            await mounted.rest()
        }
        let note = try await mounted.edit()
        await mounted.rest()
        var asked = 0
        note.tools.choosePicture = { asked += 1 }
        let widget = try #require(
            note.live?.visibleWidgets().first { $0.kind == .emptyFrame })
        for x in [0.06, 0.5, 0.95] {
            let place = note.textView.convert(
                CGPoint(
                    x: widget.frame.minX + x * widget.frame.width, y: widget.frame.midY), to: nil)
            // The board and the card must not take the click.
            let content = try #require(mounted.window.contentView)
            let hit = content.hitTest(content.superview?.convert(place, from: nil) ?? place)
            #expect(hit === note.textView, "\(String(describing: hit))")
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: place, modifierFlags: [], timestamp: 0,
                    windowNumber: mounted.window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1))
            hit?.mouseDown(with: event)
        }
        #expect(asked == 3)
        #expect(note.model.isEditing)
    }

    // MARK: Emphasis with underscores

    private func styled(_ line: String, _ style: CanvasNoteSyntax.Style) -> [String] {
        CanvasNoteSyntax.runs(in: line, restrictedTo: nil).runs.filter { $0.style == style }
            .map { (line as NSString).substring(with: $0.range) }
    }

    @Test("Underscores make italic and bold text, but not inside a word")
    func underscores() {
        #expect(styled("_hello_ you", .emphasis) == ["hello"])
        #expect(styled("(_hello_), *hi*", .emphasis) == ["hello", "hi"])
        #expect(styled("__bold__ and **strong**", .strong) == ["bold", "strong"])
        #expect(styled("_a snake_case name_", .emphasis) == ["a snake_case name"])
        for plain in [
            "snake_case_name", "a_b_ c", "_a_b", "__init__py", "_ a _", "_a", "`_a_`", "a__b__c",
            "[x](a_b_c)",
        ] {
            #expect(styled(plain, .emphasis).isEmpty, "\(plain)")
            #expect(styled(plain, .strong).isEmpty, "\(plain)")
        }
        // One sign does not close the other.
        #expect(styled("*a_ b", .emphasis).isEmpty)
    }

    // MARK: Links to agents and cards

    private static let node = UUID()
    private static let link = "[@Codex — Mahjong](rafu://node/\(node.uuidString.lowercased()))"

    @Test("The links of a line, without code and other links")
    func findMentions() {
        let line = "Ask \(Self.link) and **\(Self.link)**, `\(Self.link)`, [a](https://b.c)"
        let found = CanvasNoteSyntax.mentions(in: line)
        #expect(found.map(\.name) == ["Codex — Mahjong", "Codex — Mahjong"])
        #expect(found.allSatisfy { $0.node == Self.node })
        #expect((line as NSString).substring(with: found[0].range) == Self.link)
        #expect((line as NSString).substring(with: found[0].label) == "Codex — Mahjong")
        #expect(CanvasNoteSyntax.mentions(in: "[@a](rafu://node/no-id)").isEmpty)
    }

    @Test("A link is one pill in both modes, and the saved text stays", arguments: [false, true])
    func pill(isLive: Bool) throws {
        let source = "Ask \(Self.link) first\n\n```\n\(Self.link)\n```\n"
        let harness = Harness(source, live: isLive)
        for caret in [0, 4, 4 + Self.link.utf16.count] {
            harness.caret(caret)
            #expect(harness.shown(at: 0) == "Ask \u{FFFC} first")
        }
        #expect(harness.view.string == source)
        let code = harness.offset("```\n") + 4
        #expect(harness.live.mentions(near: code).isEmpty)
        // The card goes away: only its name stays.
        harness.live.node = { _ in .missing }
        harness.live.drawMentionsAgain()
        harness.layout()
        #expect(harness.shown(at: 0) == "Ask Codex — Mahjong first")
        // VoiceOver reads the name and no address.
        #expect(!harness.live.spokenText(in: NSRange(location: 0, length: 60)).contains("rafu"))
        #expect(harness.live.spokenText(in: NSRange(location: 0, length: 60)).contains("Mahjong"))
    }

    @Test("A link that comes out of a code block becomes a pill")
    func outOfCode() {
        let harness = Harness("```\n\(Self.link)\n```\n", live: false)
        #expect(harness.shown(at: 4) == Self.link)
        harness.note.replace(NSRange(location: 0, length: 4), with: "")
        harness.layout()
        #expect(harness.shown(at: 0) == "\u{FFFC}")
    }

    @Test("The caret passes a link in one step, and one key takes it away in one Undo step")
    func oneUnit() {
        let source = "Ask \(Self.link) first"
        let start = 4
        let end = start + Self.link.utf16.count
        let harness = Harness(source, live: false)
        harness.caret(start)
        harness.view.moveRight(nil)
        #expect(harness.view.selectedRange() == NSRange(location: end, length: 0))
        harness.view.moveLeft(nil)
        #expect(harness.view.selectedRange() == NSRange(location: start, length: 0))
        harness.view.moveRightAndModifySelection(nil)
        #expect(harness.view.selectedRange() == NSRange(location: start, length: end - start))
        harness.view.moveLeftAndModifySelection(nil)
        #expect(harness.view.selectedRange().length == 0)

        harness.caret(end)
        harness.view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(harness.view.string == "Ask  first")
        harness.endEvent()
        harness.note.undo()
        #expect(harness.view.string == source)
        harness.caret(start)
        harness.view.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(harness.view.string == "Ask  first")
    }

    @Test("Command-click goes to the card, and a click does not")
    func follow() throws {
        let harness = Harness("Ask \(Self.link) first", live: false)
        var opened: [UUID] = []
        harness.note.tools.openNode = { opened.append($0) }
        let widget = try #require(harness.live.visibleWidgets().first)
        #expect(widget.frame.width > 60)
        let place = CGPoint(x: widget.frame.midX, y: widget.frame.midY)
        #expect(!harness.note.tools.click(at: place))
        #expect(harness.note.tools.click(at: place, follows: true))
        #expect(opened == [Self.node])
        harness.note.tools.pointerMoved(to: place)
        #expect(harness.view.toolTip == "Go to Codex — Mahjong")
        harness.live.node = { _ in .missing }
        harness.live.drawMentionsAgain()
        harness.layout()
        let name = try #require(harness.live.visibleWidgets().first)
        harness.note.tools.pointerMoved(to: CGPoint(x: name.frame.midX, y: name.frame.midY))
        #expect(harness.view.toolTip == "This card is not on the board any more")
        #expect(opened == [Self.node])
    }
}
