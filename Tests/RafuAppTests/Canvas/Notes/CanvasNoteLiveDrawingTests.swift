import AppKit
import Foundation
import Testing

@testable import RafuApp

/// Live Markdown in one TextKit 2 text view.
@MainActor
@Suite("Canvas note live drawing", .serialized)
struct CanvasNoteLiveDrawingTests {
    static let sample = """
        # Board flow

        Plain **bold** and *soft* with `code` and [a link](https://example.com/a/b).

        > Type a slash for blocks.
        > Second callout line.

        - [ ] open task
        - [x] done task
        - bullet

        ![The link](pic.png)

        ---

        | Name | Role |
        | --- | --- |
        | Claude | writes **code** |
        | Codex | reviews |

        ```
        let a = **not bold**
        ```
        Last line
        """

    @MainActor
    final class Harness {
        let note: CanvasNoteBuffer
        let window: NSWindow
        var view: CanvasNoteTextView { note.textView }
        var live: CanvasNoteLiveDrawing { note.live! }
        var text: NSString { note.textView.string as NSString }

        init(
            _ source: String, live isLive: Bool = true, height: CGFloat = 760,
            width: CGFloat = 560
        ) {
            HostedMac.simulateIfAsked()
            note = CanvasNoteBuffer(snapshot: source)
            window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            note.scrollView.frame = NSRect(x: 0, y: 0, width: width, height: height)
            note.textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
            window.contentView = note.scrollView
            // A scroll bar that always shows takes its width from the text now,
            // not at a later layout of the window.
            note.scrollView.tile()
            let style = CanvasNoteEditStyle(
                palette: RafuThemeCatalog.indigo.palette, baseSize: 14)
            note.pictures.use(root: nil, pool: CanvasImagePool(), sample: Self.picture)
            note.hidesSigns = isLive
            note.apply(style: style)
            note.model.beginEditing()
            note.setKeyHandling(false)
            window.makeFirstResponder(note.textView)
            note.textView.insertionPointColor = .white
            layout()
        }

        static let picture = NSImage(size: NSSize(width: 300, height: 120), flipped: false) {
            NSColor.systemTeal.setFill()
            $0.fill()
            NSColor.systemOrange.setFill()
            NSRect(x: 20, y: 70, width: 80, height: 30).fill()  // Top left.
            return true
        }

        /// As in the app: AppKit calls `layout()` before it draws.
        func layout() {
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            view.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
        func caret(_ location: Int, _ length: Int = 0) {
            view.setSelectedRange(NSRange(location: location, length: length))
            layout()
        }
        func offset(_ needle: String) -> Int { text.range(of: needle).location }
        func type(_ string: String) {
            view.insertText(string, replacementRange: NSRange(location: NSNotFound, length: 0))
            layout()
        }
        /// Ends the undo group of this event, as the run loop does in the app.
        func endEvent() { RunLoop.main.run(until: Date()) }

        /// Displayed text of the line at `offset`; hidden characters left out.
        func shown(at offset: Int, withDecoration: Bool = false) -> String {
            guard let paragraph = live.paragraph(atOffset: offset) else { return "<none>" }
            var result = ""
            paragraph.attributedString.enumerateAttributes(
                in: NSRange(location: 0, length: paragraph.attributedString.length)
            ) { attributes, range, _ in
                if let font = attributes[.font] as? NSFont, font.pointSize < 1 { return }
                result += (paragraph.attributedString.string as NSString).substring(with: range)
            }
            return result.trimmingCharacters(in: .newlines)
                + (withDecoration ? " \(paragraph.decoration)" : "")
        }

        /// What a fresh drawing of the same text and selection shows.
        func expectConsistent(_ comment: Comment, location: SourceLocation = #_sourceLocation) {
            let fresh = Harness(view.string, height: window.frame.height)
            fresh.view.setSelectedRange(view.selectedRange())
            fresh.layout()
            var start = 0
            while start < text.length {
                let mine = shown(at: start, withDecoration: true)
                let expected = fresh.shown(at: start, withDecoration: true)
                #expect(mine == expected, comment, sourceLocation: location)
                if mine != expected { return }
                start = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
            }
        }

        var isTextKit2: Bool { view.textLayoutManager != nil }
    }

    @Test("Markers hide away from the caret and show at the caret")
    func hideAndShow() throws {
        let harness = Harness(Self.sample)
        harness.caret(harness.text.length)
        #expect(harness.shown(at: 0) == "Board flow")
        let plain = harness.offset("Plain")
        #expect(harness.shown(at: plain) == "Plain bold and soft with code and a link.")
        #expect(harness.shown(at: harness.offset("- bullet")) == "• bullet")
        #expect(harness.shown(at: harness.offset("- [ ]")) == "\u{FFFC} open task")
        #expect(harness.shown(at: harness.offset("![The")) == "")
        #expect(harness.shown(at: harness.offset("---")) == "")
        harness.caret(harness.offset("bold") + 1)
        #expect(harness.shown(at: plain) == "Plain **bold** and soft with code and a link.")
        harness.caret(harness.offset("![The") + 3)
        #expect(harness.shown(at: plain) == "Plain bold and soft with code and a link.")
        #expect(harness.shown(at: harness.offset("![The")) == "![The link](pic.png)")
        harness.caret(harness.offset("Claude"))
        #expect(harness.shown(at: harness.offset("| Codex")) == "| Codex | reviews |")
        #expect(harness.view.string == Self.sample)
        #expect(harness.isTextKit2)
    }

    @Test("The saved bytes are the same after open, caret moves and close")
    func bytes() throws {
        for source in [
            Self.sample, Self.sample + "\n", "a\r\n**b**\r\n- [ ] c\r\n",
            "e\u{301} **\u{1F468}\u{200D}\u{1F469}** \u{FFFC} \u{2028} *x*\n\n\n",
        ] {
            let harness = Harness(source)
            for location in 0...harness.text.length { harness.caret(location) }
            harness.view.selectAll(nil)
            harness.caret(0)
            harness.note.model.endEditing()
            #expect(Data(try harness.note.snapshot().utf8) == Data(source.utf8))
            #expect(!harness.note.canUndo)
            #expect(harness.note.revision == 0)
        }
    }

    @Test("Undo and redo take one step for each edit and keep the drawing correct")
    func undo() {
        let harness = Harness(Self.sample)
        harness.caret(harness.offset("bold") + 4)
        harness.type("er")
        harness.endEvent()
        harness.view.breakUndoCoalescing()
        let first = harness.view.string
        harness.caret(harness.offset("Last"))
        harness.type("```\n")
        harness.endEvent()
        harness.expectConsistent("after a new fence")
        let second = harness.view.string
        harness.note.toggleCheck(at: harness.offset("[ ]") + 1)
        harness.endEvent()
        let third = harness.view.string
        #expect(third.contains("- [x] open task"))
        harness.expectConsistent("after a check")
        harness.note.undo()
        #expect(harness.view.string == second)
        harness.expectConsistent("undo 1")
        harness.note.undo()
        #expect(harness.view.string == first)
        harness.expectConsistent("undo 2")
        harness.note.undo()
        #expect(harness.view.string == Self.sample)
        harness.expectConsistent("undo 3")
        #expect(!harness.note.canUndo)
        harness.note.redo()
        #expect(harness.view.string == first)
        harness.note.redo()
        #expect(harness.view.string == second)
        harness.expectConsistent("redo 2")
        harness.note.redo()
        #expect(harness.view.string == third)
        harness.expectConsistent("redo 3")
    }

    @Test(
        "Marked text next to hidden markers",
        arguments: [
            (
                "Japanese", ["\u{306B}", "\u{306B}\u{307B}", "\u{306B}\u{307B}\u{3093}"],
                "\u{65E5}\u{672C}"
            ),
            ("Chinese", ["n", "ni", "ni h", "ni hao"], "\u{4F60}\u{597D}"),
            ("Dead key", ["\u{B4}"], "\u{E9}"),
        ])
    func markedText(name: String, steps: [String], final: String) {
        let source = "x **bold** y\n**a** b\n"
        // Before, inside and after the markers, and in the plain text.
        for location in [0, 1, 2, 3, 4, 6, 8, 9, 10, 11, 12, 13, 15, 16, 18] {
            let harness = Harness(source)
            harness.caret(location)
            for step in steps {
                harness.view.setMarkedText(
                    step, selectedRange: NSRange(location: step.utf16.count, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0))
                harness.layout()
                #expect(harness.view.hasMarkedText())
                #expect(
                    harness.view.markedRange()
                        == NSRange(location: location, length: step.utf16.count))
                #expect(
                    harness.view.string
                        == (source as NSString).replacingCharacters(
                            in: NSRange(location: location, length: 0), with: step))
                var actual = NSRange()
                let rect = harness.view.firstRect(
                    forCharacterRange: harness.view.markedRange(), actualRange: &actual)
                #expect(rect.width > 1 && rect.height > 5, "candidate window rect at \(location)")
            }
            harness.type(final)
            #expect(!harness.view.hasMarkedText())
            #expect(
                harness.view.string
                    == (source as NSString).replacingCharacters(
                        in: NSRange(location: location, length: 0), with: final))
            #expect(
                harness.view.selectedRange()
                    == NSRange(location: location + final.utf16.count, length: 0))
            harness.expectConsistent("\(name) at \(location)")
            harness.endEvent()
            harness.note.undo()
            #expect(harness.view.string == source, "one undo step at \(location)")
        }
        // Escape: unmark, then delete.
        let harness = Harness(source)
        harness.caret(4)
        harness.view.setMarkedText(
            "ab", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.view.setMarkedText(
            "", selectedRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.view.unmarkText()
        #expect(harness.view.string == source)
        harness.expectConsistent("cancelled")
    }

    @Test("Arrow keys pass each character once and pass the image")
    func arrows() {
        let harness = Harness(Self.sample)
        harness.caret(0)
        var seen = [0]
        for _ in 0..<harness.text.length {
            harness.view.moveRight(nil)
            harness.layout()
            seen.append(harness.view.selectedRange().location)
        }
        #expect(seen == Array(0...harness.text.length))
        var back = [harness.text.length]
        for _ in 0..<harness.text.length {
            harness.view.moveLeft(nil)
            harness.layout()
            back.append(harness.view.selectedRange().location)
        }
        #expect(back == Array((0...harness.text.length).reversed()))

        func lines(_ move: () -> Void) -> [Int] {
            var result: [Int] = []
            for _ in 0..<40 {
                let caret = harness.view.selectedRange().location
                let line = harness.text.substring(to: caret).filter { $0 == "\n" }.count
                if result.last != line { result.append(line) }
                move()
                harness.layout()
            }
            return result
        }
        harness.caret(0)
        let down = lines { harness.view.moveDown(nil) }
        let up = lines { harness.view.moveUp(nil) }
        let count = harness.text.components(separatedBy: "\n").count
        #expect(down == Array(0..<count))
        #expect(up == Array((0..<count).reversed()))
    }

    @Test("Copy gives Markdown and find selects a hidden match")
    func copyAndFind() throws {
        let harness = Harness(Self.sample)
        let board = NSPasteboard(name: .init("rafu-note-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        harness.view.selectAll(nil)
        harness.layout()
        #expect(harness.view.writeSelection(to: board, types: harness.view.writablePasteboardTypes))
        #expect(board.string(forType: .string) == Self.sample)
        // Shift and arrows over the hidden markers of one line.
        harness.caret(harness.offset("Plain"))
        for _ in 0..<14 { harness.view.moveRightAndModifySelection(nil) }
        board.clearContents()
        #expect(harness.view.writeSelection(to: board, types: harness.view.writablePasteboardTypes))
        #expect(board.string(forType: .string) == "Plain **bold**")

        harness.caret(0)
        harness.view.usesFindBar = true
        harness.view.isIncrementalSearchingEnabled = true
        let hidden = harness.text.range(of: "example.com")
        harness.view.setSelectedRange(hidden)
        harness.view.scrollRangeToVisible(hidden)
        harness.view.showFindIndicator(for: hidden)
        harness.layout()
        #expect(harness.shown(at: hidden.location).contains("(https://example.com/a/b)"))
        #expect(harness.isTextKit2)
    }

    @Test(
        "Random edits, caret moves, marked text and undo always match a fresh drawing",
        arguments: [42, 7, 1_234])
    func randomEdits(start: UInt64) async {
        var seed = start
        func random(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(1, limit)))
        }
        let pieces = [
            "a", " ", "\n", "**", "*", "`", "```\n", "| a | b |\n| --- | --- |\n", "- [ ] ", "> ",
            "# ", "---\n", "![x](pic.png)\n", "\u{65E5}", "\u{1F468}\u{200D}\u{1F469}", "|",
        ]
        // All lines are visible: only visible lines have the last check.
        let harness = Harness(Self.sample, height: 6_000)
        for step in 0..<150 {
            // Other tests of the main actor get a turn.
            await Task.yield()
            let length = harness.text.length
            switch random(8) {
            case 0, 1, 2: harness.type(pieces[random(pieces.count)])
            case 3: harness.caret(random(length + 1))
            case 4:
                let start = random(length)
                harness.caret(start, random(min(30, length - start)))
            case 5:
                harness.view.deleteBackward(nil)
                harness.layout()
            case 6:
                let before = harness.view.string
                harness.view.setMarkedText(
                    "ni", selectedRange: NSRange(location: 2, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0))
                harness.layout()
                harness.view.setMarkedText(
                    "ni h", selectedRange: NSRange(location: 4, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0))
                harness.layout()
                #expect(harness.text.length >= (before as NSString).length - 30)
                harness.type("\u{4F60}")
            default:
                harness.endEvent()
                if random(3) == 0 { harness.note.redo() } else { harness.note.undo() }
                harness.layout()
            }
            // A fresh drawing takes about 25 ms.
            guard step.isMultiple(of: 3) else { continue }
            harness.expectConsistent("step \(step), changes \(harness.live.invalidations)")
        }
        harness.endEvent()
        while harness.note.canUndo { harness.note.undo() }
        #expect(harness.view.string == Self.sample)
    }

    @Test("A click maps to the right source offset beside hidden markers")
    func clickOffsets() {
        let harness = Harness(Self.sample)
        harness.caret(harness.text.length)
        let line = harness.offset("Plain")
        let hidden = Set([6, 7, 12, 13, 19].map { line + $0 })
        var result: [Int] = []
        for offset in line..<(line + 24) where !hidden.contains(offset) {
            let rect = harness.window.convertFromScreen(
                harness.view.firstRect(
                    forCharacterRange: NSRange(location: offset, length: 1), actualRange: nil))
            let local = harness.view.convert(rect, from: nil)
            let hit = harness.view.characterIndexForInsertion(
                at: CGPoint(x: local.minX + 0.5, y: local.midY))
            if hit != offset { result.append(offset - line) }
        }
        #expect(result.isEmpty)
    }

    @Test("Selection by lines, a held pointer, and a narrower view")
    func selectionAndWidth() throws {
        let harness = Harness(Self.sample)
        harness.caret(harness.offset("bold") + 1)
        for _ in 0..<12 {
            harness.view.moveDownAndModifySelection(nil)
            harness.layout()
        }
        #expect(harness.view.selectedRange().location == harness.offset("bold") + 1)
        #expect(harness.shown(at: harness.offset("Plain")).hasPrefix("Plain bold"))
        // While the pointer is down the lines do not move.
        harness.caret(0)
        harness.live.isFrozen = true
        let count = harness.live.invalidations
        harness.caret(harness.offset("bold") + 1)
        #expect(harness.live.invalidations == count)
        #expect(harness.shown(at: harness.offset("Plain")).hasPrefix("Plain bold"))
        harness.live.isFrozen = false
        harness.live.refresh()
        #expect(harness.shown(at: harness.offset("Plain")).hasPrefix("Plain **bold**"))
        // A picture follows the width of the text.
        func pictureWidth() -> CGFloat {
            let line = harness.live.paragraph(atOffset: harness.offset("![The"))
            if case .picture(_, let size, _)? = line?.decoration { return size.width }
            return 0
        }
        let wide = pictureWidth()
        harness.view.setFrameSize(NSSize(width: 240, height: 760))
        harness.layout()
        let container = try #require(harness.view.textContainer?.size.width)
        #expect(wide > container)
        #expect(pictureWidth() == container)
    }

    // MARK: The option, and the step 1 styles

    @Test("With the option off only a picture is drawn, and each sign stays")
    func optionOff() {
        let harness = Harness(Self.sample, live: false)
        harness.caret(harness.text.length)
        #expect(harness.live.paragraph(atOffset: 0) == nil)
        #expect(harness.live.paragraph(atOffset: harness.offset("- bullet")) == nil)
        let line = harness.live.paragraph(atOffset: harness.offset("![The"))
        #expect(line?.attributedString.string == "![The link](pic.png)\n")
        #expect(harness.shown(at: harness.offset("![The")) == "![The link](pic.png)")
        #expect(harness.view.string == Self.sample)
    }

    @Test("Each display line has the length of its source line")
    func equalLength() {
        let source =
            Self.sample
                + """


                > [!WARNING]
                > One **line**.
                > Two

                1. One
                   - [x] Below ~~it~~ ==mark==

                # 🧵 Heading

                ![]()

                ```swift
                open
                """
        for isLive in [true, false] {
            let harness = Harness(source, live: isLive, height: 3_000)
            for caret in stride(from: 0, through: harness.text.length, by: 7) {
                harness.caret(caret)
                var start = 0
                while start < harness.text.length {
                    let line = harness.text.lineRange(for: NSRange(location: start, length: 0))
                    if let shown = harness.live.paragraph(atOffset: start) {
                        #expect(shown.attributedString.length == line.length)
                    }
                    start = NSMaxRange(line)
                }
            }
            #expect(harness.view.string == source)
        }
    }

    @Test("The label of a callout and the fences of code hide away from the caret")
    func boxes() {
        let source = "# T\n\n> [!TIP]\n> Type it.\n\n```swift\nlet a = 1\n```\n\nEnd"
        let harness = Harness(source)
        harness.caret(harness.text.length)
        #expect(harness.shown(at: harness.offset("> [!TIP]")) == "")
        #expect(harness.shown(at: harness.offset("> Type")) == "Type it.")
        #expect(harness.shown(at: harness.offset("```swift")) == "")
        #expect(harness.shown(at: harness.offset("let a")) == "let a = 1")
        harness.caret(harness.offset("[!TIP]"))
        #expect(harness.shown(at: harness.offset("> [!TIP]")) == "> [!TIP]")
        harness.caret(harness.offset("```swift") + 3)
        #expect(harness.shown(at: harness.offset("```swift")) == "```swift")
        // A click on the icon of the callout changes its kind.
        harness.caret(0)
        let icon = harness.live.visibleWidgets().first {
            if case .callout = $0.kind { true } else { false }
        }
        #expect(
            icon.map { harness.note.tools.click(at: CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
                == true)
        #expect(harness.view.string.contains("> [!WARNING]"))
        #expect(harness.view.selectedRange().location == 0)
    }

    @Test("No command runs while the input method has marked text")
    func noCommandInMarkedText() {
        let harness = Harness("x ![](p.png)\n\n![](p.png)\n\n- [ ] a\n")
        harness.caret(0)
        harness.view.setMarkedText(
            "ni", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        let text = harness.view.string
        #expect(!harness.note.insert([CanvasNotePicture(path: "p.png")], at: .caret(0)))
        harness.note.tools.change(.width(.small), at: harness.offset("\n![]") + 1)
        #expect(!harness.note.tools.setIcon("🧵", title: "x"))
        #expect(harness.view.string == text)
        #expect(harness.view.hasMarkedText())
    }

    // MARK: Accessibility

    @Test("VoiceOver hears no hidden sign, and finds the picture and the boxes")
    func accessibility() throws {
        let harness = Harness(Self.sample)
        harness.caret(harness.text.length)
        let plain = NSRange(location: harness.offset("Plain"), length: 14)
        #expect(harness.view.accessibilityString(for: plain)?.utf16.count == 14)
        #expect(
            harness.view.accessibilityString(for: plain)?
                .replacingOccurrences(of: CanvasNoteLiveDrawing.silent, with: "") == "Plain bold")
        #expect(harness.view.accessibilityAttributedString(for: plain)?.length == 14)
        let children = (harness.view.accessibilityChildren() ?? []).compactMap {
            $0 as? CanvasNoteWidgetElement
        }
        #expect(children.map { $0.accessibilityRole() } == [.checkBox, .checkBox, .image])
        #expect(
            children.map { $0.accessibilityLabel() ?? "" } == [
                "open task", "done task", "The link",
            ])
        #expect(children[1].accessibilityValue() as? Int == 1)
        #expect(children[0].accessibilityPerformPress())
        #expect(harness.view.string.contains("- [x] open task"))
    }

    @Test(
        "A client that writes back what it read cannot put a silent sign into the note",
        arguments: ["value", "selected text", "insertText", "old value", "old selected text"])
    func silentSigns(way: String) throws {
        let harness = Harness(Self.sample)
        harness.caret(harness.text.length)
        let line = harness.text.lineRange(
            for: NSRange(location: harness.offset("Plain"), length: 0))
        func write(_ text: String, over range: NSRange) {
            switch way {
            case "value": harness.view.setAccessibilityValue(text)
            case "selected text":
                harness.view.setAccessibilitySelectedTextRange(range)
                harness.view.setAccessibilitySelectedText(text)
            case "insertText": harness.view.insertText(text, replacementRange: range)
            default:
                // The way of a client that uses the older calls of AppKit.
                if way == "old selected text" {
                    harness.view.setAccessibilitySelectedTextRange(range)
                }
                harness.view.perform(
                    NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: text,
                    with: way == "old value" ? "AXValue" : "AXSelectedText")
            }
            harness.layout()
        }
        let all = NSRange(location: 0, length: harness.text.length)
        let range = way.hasSuffix("value") ? all : line
        let spoken = try #require(harness.view.accessibilityString(for: range))
        #expect(spoken.contains(CanvasNoteLiveDrawing.silent))
        write(spoken, over: range)
        #expect(harness.view.string == Self.sample)
        // A client that also changes the words.
        harness.caret(harness.text.length)
        let next = try #require(harness.view.accessibilityString(for: range))
        write(next.replacingOccurrences(of: "bold", with: "fat"), over: range)
        #expect(!harness.view.string.contains(CanvasNoteLiveDrawing.silent))
        #expect(harness.view.string.contains("Plain **fat** and *soft*"))
        // A client that loses a sign: all of them go away, and no strange sign stays.
        harness.caret(harness.text.length)
        write("a" + CanvasNoteLiveDrawing.silent + "b", over: NSRange(location: 0, length: 0))
        #expect(!harness.view.string.contains(CanvasNoteLiveDrawing.silent))
    }

    @Test("A click on a check box toggles it and leaves the caret")
    func checkboxClick() throws {
        let harness = Harness(Self.sample)
        harness.caret(3)
        let box = try #require(harness.live.visibleWidgets().first)
        let point = CGPoint(x: box.frame.midX, y: box.frame.midY)
        #expect(box.offset == harness.offset("[ ]"))
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: harness.view.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: harness.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        harness.view.mouseDown(with: event)
        #expect(harness.view.string.contains("- [x] open task"))
        #expect(harness.view.selectedRange().location == 3)
    }

    @Test("A key in a 64 KiB note makes only a few lines again")
    func typingCost() {
        var source = ""
        while source.utf8.count < CanvasLimits.noteBytes - Self.sample.utf8.count - 400 {
            source += Self.sample + "\n\n"
        }
        let harness = Harness(source)
        let middle = harness.text.length / 2
        let place = harness.text.range(
            of: "bold", options: [],
            range: NSRange(location: middle, length: harness.text.length - middle)
        ).location
        harness.caret(place + 2)
        harness.view.scrollRangeToVisible(harness.view.selectedRange())
        harness.layout()
        let made = harness.live.paragraphsMade
        for _ in 0..<40 { harness.type("a") }
        #expect(harness.live.paragraphsMade - made < 40 * 8)
        #expect(harness.isTextKit2)
    }

    @Test("Signs that hide or show, and a new text size, keep the line at the top")
    func keepsPlace() throws {
        let source = (0..<12).map { "Part \($0)\n\n\(Self.sample)" }.joined(separator: "\n\n")
        let harness = Harness(source, live: false, height: 300)
        let note = harness.note
        let layout = try #require(harness.view.textLayoutManager)
        func top() -> Int {
            let y =
                note.scrollView.contentView.bounds.minY - harness.view.textContainerOrigin.y + 0.5
            let start = layout.textLayoutFragment(for: CGPoint(x: 0, y: y))?.rangeInElement.location
            return start.map { layout.offset(from: layout.documentRange.location, to: $0) } ?? -1
        }
        layout.ensureLayout(for: layout.documentRange)
        harness.view.sizeToFit()
        layout.textViewportLayoutController.layoutViewport()
        let wanted = harness.offset("Part 6")
        let location = try #require(
            layout.location(layout.documentRange.location, offsetBy: wanted))
        let line = try #require(layout.textLayoutFragment(for: location)).layoutFragmentFrame
        harness.view.scroll(CGPoint(x: 0, y: line.minY + harness.view.textContainerOrigin.y + 2))
        #expect(top() == wanted)
        for (hides, size) in [(true, 14.0), (true, 18), (false, 18), (false, 14)] {
            note.hidesSigns = hides
            note.apply(
                style: CanvasNoteEditStyle(
                    palette: RafuThemeCatalog.indigo.palette, baseSize: size))
            #expect(top() == wanted, "\(hides) \(size)")
        }
        #expect(harness.view.string == source && !note.canUndo)
    }
}
