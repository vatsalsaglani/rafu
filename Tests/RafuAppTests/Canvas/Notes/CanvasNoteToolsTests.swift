import AppKit
import SwiftUI
import Testing

@testable import RafuApp

@MainActor
struct CanvasNoteToolsTests {
    private func editing(_ text: String, caret: Int? = nil) -> CanvasNoteBuffer {
        let buffer = CanvasNoteBuffer(snapshot: text)
        buffer.model.beginEditing()
        buffer.setKeyHandling(false)
        buffer.textView.setSelectedRange(
            NSRange(location: caret ?? text.utf16.count, length: 0))
        return buffer
    }

    private func type(_ text: String, into buffer: CanvasNoteBuffer) {
        for character in text {
            buffer.textView.insertText(
                String(character), replacementRange: buffer.textView.selectedRange())
        }
    }

    private func pick(_ title: String, in buffer: CanvasNoteBuffer) throws {
        let menu = try #require(buffer.tools.menu)
        menu.pick(try #require(menu.items.first { $0.title == title }))
    }

    // MARK: Bytes

    @Test(
        "Open, show, style and close never change the saved text",
        arguments: [
            "", "\n\n", "a\r\nb\r\n", "* x\n+ y\n1) z\n", "Title\n=====\n\ntext  \nmore\\\nend",
            "```\nopen fence", "> [!note]\n> a\n>\n> b", "|a|\n|-|", "\t- tab\n\t\t- [X] b",
            "a ==b== <b>c</b> ![p](x.png)", "e\u{301} 日本語 👩‍👩‍👧",
        ])
    func bytesStay(source: String) throws {
        let buffer = CanvasNoteBuffer(snapshot: source)
        var edits = 0
        buffer.edited = { edits += 1 }
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            buffer.apply(
                style: CanvasNoteEditStyle(
                    palette: theme.palette, layout: CanvasNoteLayout(.panel, reading: .large)))
            _ = CanvasNoteRow.rows(
                in: buffer.markdown, layout: CanvasNoteLayout(.card), baseURL: nil)
        }
        buffer.model.beginEditing()
        buffer.model.endEditing()
        #expect(Array(try buffer.snapshot().utf8) == Array(source.utf8))
        #expect(edits == 0)
        #expect(buffer.revision == 0)
        #expect(!buffer.canUndo)
    }

    // MARK: Slash menu

    @Test("The menu opens, filters, takes the keys and writes the block")
    func slash() throws {
        let buffer = editing("")
        type("/", into: buffer)
        #expect(buffer.tools.menu?.items.count == CanvasNoteMenuItem.slash.count)
        type("he", into: buffer)
        #expect(
            buffer.tools.menu?.items.map(\.title) == ["Heading 1", "Heading 2", "Heading 3"])
        #expect(buffer.tools.handleKey(125, hasModifiers: false))
        #expect(buffer.tools.menu?.selected?.title == "Heading 2")
        #expect(buffer.tools.handleKey(126, hasModifiers: false))
        #expect(buffer.tools.handleKey(126, hasModifiers: false))
        #expect(buffer.tools.menu?.selected?.title == "Heading 3")
        #expect(buffer.tools.handleKey(36, hasModifiers: false))
        #expect(buffer.markdown == "### ")
        #expect(buffer.tools.menu == nil)
        buffer.undo()
        #expect(buffer.tools.menu == nil)
    }

    @Test("Escape closes the menu and leaves the text")
    func escape() {
        let buffer = editing("")
        type("/he", into: buffer)
        #expect(buffer.tools.handleKey(53, hasModifiers: false))
        #expect(buffer.markdown == "/he")
        type("a", into: buffer)
        #expect(buffer.tools.menu == nil)
        // The next Escape is not for the menu.
        #expect(!buffer.tools.handleKey(53, hasModifiers: false))
    }

    @Test("A space or a second slash closes the menu; no match keeps Return")
    func closes() {
        let buffer = editing("")
        type("/ ", into: buffer)
        #expect(buffer.tools.menu == nil)
        type("/usr/", into: buffer)
        #expect(buffer.tools.menu == nil)
        type(" /zz", into: buffer)
        #expect(buffer.tools.menu?.items.isEmpty == true)
        #expect(!buffer.tools.handleKey(36, hasModifiers: false))
        #expect(buffer.tools.menu == nil)
    }

    @Test("A change by an agent, a paste of a path and undo open no menu")
    func onlyTyping() {
        let buffer = editing("")
        buffer.replace(NSRange(location: 0, length: 0), with: "/")
        #expect(buffer.tools.menu == nil)
        buffer.textView.insertText(" /usr", replacementRange: buffer.textView.selectedRange())
        #expect(buffer.tools.menu == nil)
    }

    @Test("The entry for a link opens the list of agents and cards")
    func mention() throws {
        let buffer = editing("")
        let target = CanvasNoteMentionTarget(
            id: UUID(), title: "Codex", isAgent: true, hint: "Agent", icon: .agent(.codex))
        buffer.tools.targets = { [target] }
        type("/link", into: buffer)
        try pick("Link to an agent or card", in: buffer)
        #expect(buffer.markdown == "@")
        #expect(buffer.tools.menu?.kind == .mention)
        type("co", into: buffer)
        try pick("Codex", in: buffer)
        #expect(buffer.markdown == target.markdown + " ")
    }

    // MARK: Input methods

    @Test("No command runs while an input method composes")
    func markedText() {
        let buffer = editing("- a\n- b")
        type("/", into: buffer)
        buffer.tools.closeAll()
        buffer.textView.setMarkedText(
            "に", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: buffer.textView.selectedRange())
        #expect(buffer.textView.hasMarkedText())
        let source = buffer.markdown
        buffer.tools.moveSelection(-1)
        #expect(!buffer.tools.perform(.delete, on: 0))
        #expect(!buffer.tools.move(0, to: 1))
        #expect(!buffer.tools.handleKey(36, hasModifiers: false))
        #expect(
            !buffer.textView(
                buffer.textView, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        buffer.perform(.bold)
        #expect(buffer.markdown == source)
        #expect(buffer.textView.hasMarkedText())
        #expect(buffer.tools.menu == nil)
    }

    @Test("A slash that is only marked text opens nothing until it is typed")
    func markedSlash() {
        let buffer = editing("")
        buffer.textView.setMarkedText(
            "/", selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: 0))
        #expect(buffer.tools.menu == nil)
        buffer.textView.insertText("/", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(buffer.tools.menu?.kind == .slash)
    }

    @Test("The handle finds the first line of a block, below blank lines")
    func blockFrames() throws {
        let buffer = editing("# Title\n\nfirst\n\nsecond", caret: 0)
        buffer.scrollView.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        buffer.textView.setFrameSize(CGSize(width: 400, height: 300))
        buffer.apply(
            style: CanvasNoteEditStyle(
                palette: RafuThemeCatalog.indigo.palette, layout: CanvasNoteLayout(.panel)))
        let blocks = CanvasNoteOutline(buffer.markdown).blocks
        let lines = try blocks.map {
            try #require(buffer.textView.firstLine(at: $0.range.location))
        }
        #expect(lines[0].minX == 32)
        #expect(lines[1].minY > lines[0].maxY + 14)
        #expect(lines[2].minY > lines[1].maxY + 14)
        for (block, line) in zip(blocks, lines) {
            #expect(buffer.textView.offset(atHeight: line.midY) == block.range.location)
            let frame = try #require(buffer.textView.frame(of: block.range))
            #expect(abs(frame.midY - line.midY) < 1)
        }
    }

    // MARK: Undo and the limit

    @Test("Each command is one undo step")
    func undo() {
        let source = "# A\n\n- [ ] a\n- b\n\n> [!NOTE]\n> c"
        let commands: [(String, (CanvasNoteBuffer) -> Void)] = [
            ("move", { $0.tools.moveSelection(-1) }),
            ("drag", { $0.tools.move(0, to: 2) }),
            ("turn", { $0.tools.perform(.block(.quote), on: 0) }),
            ("duplicate", { $0.tools.perform(.duplicate, on: 1) }),
            ("delete", { $0.tools.perform(.delete, on: 1) }),
            ("bold", { $0.perform(.bold) }),
            ("strike", { $0.perform(.strikethrough) }),
            ("highlight", { $0.perform(.highlight) }),
            ("task", { $0.toggleCheck(at: 8) }),
            (
                "return",
                {
                    $0.textView.setSelectedRange(NSRange(location: 12, length: 0))
                    $0.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                }
            ),
        ]
        for (name, command) in commands {
            let buffer = editing(source)
            var edits = 0
            buffer.edited = { edits += 1 }
            command(buffer)
            #expect(buffer.markdown != source, "\(name)")
            #expect(edits == 1, "\(name)")
            buffer.undo()
            #expect(buffer.markdown == source, "\(name)")
            #expect(!buffer.canUndo, "\(name)")
            buffer.redo()
            #expect(buffer.markdown != source, "\(name)")
        }
    }

    @Test("No command goes over 64 KiB")
    func limit() {
        let filler = String(repeating: "x", count: CanvasLimits.noteBytes - 4)
        let source = "/\n\n" + filler
        let buffer = editing(source, caret: 0)
        #expect(!buffer.tools.perform(.duplicate, on: 1))
        #expect(!buffer.tools.perform(.block(.callout), on: 1))
        #expect(buffer.markdown == source)
        #expect(!buffer.canUndo)
        #expect(buffer.tools.perform(.moveDown, on: 0))
    }

    // MARK: Format bar

    @Test("The bar shows over selected text only, and the option turns it off")
    func bar() {
        let buffer = editing("some text\n\n```\ncode\n```")
        buffer.tools.pressedMouseButtons = { 0 }
        #expect(buffer.tools.bar == nil)
        buffer.textView.setSelectedRange(NSRange(location: 0, length: 4))
        #expect(buffer.tools.bar != nil)
        buffer.tools.bar?.perform(.bold)
        #expect(buffer.markdown.hasPrefix("**some** text"))
        #expect(buffer.tools.bar != nil)
        let code = (buffer.markdown as NSString).range(of: "code")
        buffer.textView.setSelectedRange(code)
        #expect(buffer.tools.bar == nil)
        buffer.tools.showsFormatBar = false
        buffer.textView.setSelectedRange(NSRange(location: 0, length: 8))
        #expect(buffer.tools.bar == nil)
    }

    @Test("The link field")
    func link() {
        let buffer = editing("see docs")
        buffer.textView.setSelectedRange(NSRange(location: 4, length: 4))
        buffer.tools.bar?.beginLink()
        #expect(buffer.tools.bar?.isLink == true)
        buffer.tools.bar?.endLink("example.com/a (b)")
        #expect(buffer.markdown == "see [docs](https://example.com/a%20%28b%29)")
        #expect(buffer.tools.bar?.isLink != true)
        let empty = NSRange(location: 0, length: 0)
        #expect(CanvasNoteLinkEdit.apply("a", to: "b", selection: empty) == nil)
        let all = NSRange(location: 0, length: 1)
        #expect(CanvasNoteLinkEdit.apply(" ", to: "b", selection: all) == nil)
        #expect(
            CanvasNoteLinkEdit.apply("mailto:a@b.c", to: "b", selection: all)?.replacement
                == "[b](mailto:a@b.c)")
    }

    @Test("Option with an arrow moves; other keys stay as they are")
    func shortcuts() {
        func step(_ key: UInt16, command: Bool = false, shift: Bool = false, option: Bool = true)
            -> Int?
        {
            CanvasNoteShortcuts.move(
                keyCode: key, command: command, shift: shift, option: option, control: false)
        }
        #expect(step(126) == -1)
        #expect(step(125) == 1)
        #expect(step(126, shift: true) == nil)
        #expect(step(126, command: true) == nil)
        #expect(step(125, option: false) == nil)
        #expect(step(124) == nil)
    }

    // MARK: Empty note, places, colours

    @Test("A start tile writes one block in an empty note only")
    func start() {
        let buffer = editing("")
        buffer.start(.task)
        #expect(buffer.markdown == "- [ ] ")
        buffer.start(.heading2)
        #expect(buffer.markdown == "- [ ] ")
    }

    @Test("Menus stay on the screen")
    func places() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 256, height: 292)
        let high = CGRect(x: 100, y: 700, width: 10, height: 20)
        #expect(
            CanvasNotePanelPlace.menu(size, anchor: high, screen: screen)
                == CGPoint(x: 100, y: 402))
        let low = CGRect(x: 990, y: 100, width: 10, height: 20)
        #expect(
            CanvasNotePanelPlace.menu(size, anchor: low, screen: screen)
                == CGPoint(x: 736, y: 126))
        let bar = CGSize(width: 180, height: 30)
        #expect(CanvasNotePanelPlace.bar(bar, anchor: high, screen: screen).y == 726)
        let top = CGRect(x: 100, y: 780, width: 10, height: 18)
        #expect(CanvasNotePanelPlace.bar(bar, anchor: top, screen: screen).y == 742)
    }

    @Test("The three sizes, and the text size option")
    func sizes() {
        #expect(CanvasNoteLayout(.panel).body == 14)
        #expect(CanvasNoteLayout(.panel).title == 22)
        #expect(CanvasNoteLayout(.card).body == 12.5)
        #expect(CanvasNoteLayout(.card).title == 16)
        #expect(
            CanvasNoteLayout(.card, reading: .large).body
                == AppearanceReadingTextSize.large.size(12.5))
        #expect(
            CanvasNoteSummaryFace.screenPoints(14, floor: 11, cardWidth: 412, scale: 0.5) == 14)
        #expect(
            CanvasNoteSummaryFace.screenPoints(14, floor: 11, cardWidth: 300, scale: 0.25) == 11)
    }

    @Test("Text on the callout and the highlight is readable in each theme")
    func contrast() {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let palette = theme.palette
            let base = NSColor(palette.editorBackground)
            let text = NSColor(palette.textPrimary)
            for kind in CanvasNoteCallout.allCases {
                let color = NSColor(CanvasNoteColors(palette: palette).callout(kind))
                let fill = mixed(color, base, CanvasNoteColors.calloutShare)
                #expect(ratio(text, fill) >= 4.5, "\(choice) \(kind)")
                #expect(ratio(color, fill) >= 3, "\(choice) \(kind) icon")
            }
            let link = NSColor(CanvasNoteColors(palette: palette).link)
            #expect(ratio(link, base) >= 4.5, "\(choice) link")
            #expect(ratio(NSColor(palette.textSecondary), base) >= 4.5, "\(choice) quote")
            let highlight = mixed(
                NSColor(palette.accent), base, CanvasNoteColors.highlightShare)
            #expect(ratio(text, highlight) >= 4.5, "\(choice) highlight")
            #expect(
                ratio(NSColor(palette.onAccent), NSColor(palette.accent)) >= 3,
                "\(choice) check")
            #expect(
                ratio(
                    NSColor(palette.onAccent), NSColor(CanvasNoteColors(palette: palette).button))
                    >= 4.5, "\(choice) Apply")
            // The words of an agent change: the banner, the chip and the diff.
            let colors = CanvasNoteColors(palette: palette)
            for (share, ground) in [
                (0.09, mixed(NSColor(palette.violet), base, 0.09)),
                (0.12, mixed(NSColor(palette.violet), base, CanvasNoteColors.agentShare)),
                (0, NSColor(palette.elevatedBackground)),
            ] {
                for (name, color) in [
                    ("text", palette.textPrimary), ("word", colors.agentWord(palette.accent)),
                    ("new", colors.agentWord(palette.success)),
                    ("old", colors.agentWord(palette.error)),
                ] {
                    #expect(ratio(NSColor(color), ground) >= 4.5, "\(choice) \(name) \(share)")
                }
            }
        }
    }

    private func parts(_ color: NSColor) -> [CGFloat] {
        let color = color.usingColorSpace(.sRGB) ?? color
        return [color.redComponent, color.greenComponent, color.blueComponent]
    }

    private func mixed(_ top: NSColor, _ base: NSColor, _ share: CGFloat) -> NSColor {
        let values = zip(parts(top), parts(base)).map { $0 * share + $1 * (1 - share) }
        return NSColor(srgbRed: values[0], green: values[1], blue: values[2], alpha: 1)
    }

    private func ratio(_ one: NSColor, _ two: NSColor) -> CGFloat {
        let light = [one, two].map { color in
            let linear = parts(color).map {
                $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        return (max(light[0], light[1]) + 0.05) / (min(light[0], light[1]) + 0.05)
    }
}
