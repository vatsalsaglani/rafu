import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The name of an action of AppKit that has no declaration.
@objc private protocol EditMenu { func undo(_ sender: Any?) }

@Suite("Quotes and comments in the chat", .serialized)
@MainActor
struct ChatQuoteTests {
    // MARK: The bar

    @Test("A selection changes no height, and the bar goes while the user drags")
    func selection() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        let text = try await rig.text()
        try await rig.settle()
        let (height, frame) = (rig.height, text.frame)
        try await rig.select("The loom", to: "is a warning")
        #expect(rig.model.canQuote && !rig.model.selection.isBarHidden)
        #expect(
            rig.model.selection.selectedText?.hasSuffix("• A difference of one is a warning")
                == true)
        text.setSelectedRanges(
            [NSValue(range: NSRange(location: 0, length: 9))], affinity: .downstream,
            stillSelecting: true)
        #expect(!rig.model.canQuote)
        text.setSelectedRange(NSRange(location: 0, length: 9))
        #expect(rig.model.canQuote)
        for action in [ChatQuoteAction.add, .comment] {
            rig.model.perform(action)
            try await rig.settle()
            #expect(rig.height == height && text.frame == frame)
        }
        #expect(rig.card != nil && rig.model.draft == "[Quote 1] ")
    }

    @Test("Only one reply has a selection, and a click takes it away")
    func oneSelection() async throws {
        let rig = try ChatQuoteRig([
            .agentReply(text: "The first reply."), .userMessage(text: "Go on.", attachments: []),
            .agentReply(text: "The second reply."),
        ])
        defer { rig.close() }
        #expect(try await rig.wait { rig.texts.count == 2 })
        let texts = rig.texts
        texts[0].setSelectedRange(NSRange(location: 4, length: 5))
        texts[1].setSelectedRange(NSRange(location: 4, length: 6))
        #expect(texts[0].selectedRange().length == 0 && texts[1].selectedRange().length == 6)
        #expect(rig.model.selection.selectedText?.isEmpty == false)
        texts[1].setSelectedRange(NSRange(location: 2, length: 0))
        #expect(!rig.model.canQuote)
        // A blank is nothing to quote.
        texts[1].setSelectedRange(NSRange(location: 3, length: 1))
        #expect(!rig.model.canQuote)
    }

    @Test("A click on a button of the bar, on a number and on a mark goes to the right part")
    func pointer() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        let text = try await rig.select("The old plans have no reed entry")
        var line = try #require(text.frames(of: text.selectedRange()).first)
        try await rig.settle()
        // The first button: 3 points in the bar, which is 6 points above the line.
        try await rig.clickOver(CGPoint(x: line.minX + 16, y: line.minY - 22), in: text)
        #expect(rig.model.draft == "[Quote 1] " && rig.model.selection.isBarHidden)
        #expect(text.selectedRange().length > 0)
        try await rig.settle()
        // The number is in the margin.
        try await rig.clickOver(CGPoint(x: -14, y: line.midY), in: text)
        #expect(rig.model.selection.card?.number == 1)
        rig.model.closeComment()
        #expect(try await rig.wait { rig.card == nil })
        try rig.clickText(CGPoint(x: line.minX + 30, y: line.midY), in: text)
        #expect(rig.model.selection.card?.number == 1 && !rig.model.canQuote)
        rig.model.closeComment()
        #expect(try await rig.wait { rig.card == nil })
        line = try #require(text.frames(of: text.blocks[1]).first)
        try rig.clickText(CGPoint(x: line.minX + 30, y: line.midY), in: text)
        #expect(rig.model.selection.card == nil)
    }

    // MARK: Add and ask

    @Test("Add puts a tag at the insertion point, and the selection and the keyboard stay")
    func add() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        rig.model.draft = "Is this right"
        let text = try await rig.select("A difference of one is a warning.")
        rig.model.perform(.add)
        #expect(rig.model.draft == "Is this right [Quote 1] ")
        #expect(rig.model.quotes.quotes.map(\.text) == ["A difference of one is a warning."])
        #expect(rig.window.firstResponder === text && text.selectedRange().length > 0)
        #expect(rig.model.selection.isBarHidden && rig.sender.sent.isEmpty)
        // The same text again is the same quote.
        text.setSelectedRange(text.selectedRange())
        rig.model.perform(.add)
        #expect(rig.model.quotes.quotes.count == 1)
        rig.window.makeFirstResponder(nil)
        rig.window.makeFirstResponder(rig.field)
        #expect(rig.field?.editor != nil)
        #expect(text.selectedRange().length > 0)
    }

    @Test("Ask adds the quote and gives the message field the keyboard")
    func ask() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.select("The old plans have no reed entry")
        rig.model.perform(.ask)
        #expect(rig.model.draft == "[Quote 1] " && !rig.model.canQuote)
        let editor = try #require(rig.field?.editor)
        #expect(rig.window.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: 10, length: 0))
        #expect(rig.sender.sent.isEmpty)
    }

    // MARK: Comments

    @Test("Return adds the quote and the comment on a line of their own, and Escape nothing")
    func comment() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        rig.model.draft = "Two points:"
        try await rig.select("A difference of one is a warning.")
        rig.model.perform(.comment)
        #expect(rig.model.draft == "Two points:")
        #expect(try await rig.wait { rig.card?.editor != nil })
        let editor = try #require(rig.card?.editor)
        editor.insertText("Not this", replacementRange: NSRange(location: 0, length: 0))
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(rig.model.draft == "Two points:" && rig.model.selection.card == nil)
        #expect(try await rig.wait { rig.card == nil && rig.field?.editor != nil })

        try await rig.select("A difference of one is a warning.")
        rig.model.perform(.comment)
        #expect(try await rig.wait { rig.card?.editor != nil })
        let second = try #require(rig.card?.editor)
        #expect(second.string.isEmpty)
        second.insertText("This must\nstop too.", replacementRange: NSRange(location: 0, length: 0))
        second.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(rig.model.draft == "Two points:\n[Quote 1] This must stop too.")
        #expect(try await rig.wait { rig.card == nil && rig.field?.editor != nil })
        #expect(rig.sender.sent.isEmpty)
        // One step of Undo takes all of it out.
        rig.field?.editor?.undoManager?.undo()
        #expect(rig.model.draft == "Two points:" && rig.model.quotes.quotes.isEmpty)
        rig.field?.editor?.undoManager?.redo()
        #expect(rig.model.quotes.quotes.count == 1)
    }

    @Test("Several comments collect, and a number opens its comment again")
    func comments() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.comment("Stop here too.", on: "A difference of one")
        try await rig.comment("Say which half.", on: "The old plans", to: "last run.")
        #expect(rig.model.draft == "[Quote 1] Stop here too.\n[Quote 2] Say which half.")
        let text = try await rig.text()
        #expect(text.marks.map(\.number) == [1, 2] && !text.marks.contains(where: \.isHot))
        rig.model.openComment(of: 1)
        try await rig.settle()
        #expect(rig.card?.stringValue == "Stop here too.")
        #expect(text.marks.first?.isHot == true)
        rig.model.putComment("Stop.")
        #expect(rig.model.draft == "[Quote 1] Stop.\n[Quote 2] Say which half.")
        rig.model.openComment(of: 2)
        rig.model.removeComment()
        #expect(rig.model.draft == "[Quote 1] Stop.")
        try await rig.settle()
        #expect(text.marks.map(\.number) == [1])
        // The x of a row keeps the words of the user.
        rig.model.removeQuote(try #require(rig.model.quotes.quotes.first))
        #expect(rig.model.draft == "Stop." && rig.model.quotes.quotes.isEmpty)
        try await rig.settle()
        #expect(text.marks.isEmpty)
    }

    @Test("A comment that the user began is not lost when he comments on another text")
    func unfinished() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.select("A difference of one")
        rig.model.perform(.comment)
        rig.model.selection.comment = "Half of a thought"
        try await rig.select("The old plans")
        rig.model.perform(.comment)
        #expect(rig.model.draft == "[Quote 1] Half of a thought")
        #expect(rig.model.selection.comment.isEmpty)
        func number() -> Int? { rig.model.selection.card.map(rig.model.number) }
        #expect(number() == 2)
        // Another quote takes the number while the card is open, and a send starts again.
        try await rig.select("the last run")
        rig.model.perform(.add)
        #expect(number() == 3)
        rig.send()
        #expect(number() == 1 && rig.model.quotes.quotes.isEmpty)
        try await rig.settle()
        #expect(rig.texts.last?.marks.map(\.number) == [1])
        // An empty card goes away with nothing.
        try await rig.select("What I changed")
        rig.model.perform(.comment)
        #expect(rig.model.quotes.quotes.isEmpty)
    }

    // MARK: The send

    @Test("The line has the quotes, the pictures and the text, and the chat shows them apart")
    func send() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.comment("Stop here too.", on: "A difference of one is a warning.")
        await rig.model.addPicture(ChatAttachmentTestFolder.picture()).value
        #expect(rig.model.draft == "[Quote 1] Stop here too. [Image 1] ")
        rig.send()
        #expect(rig.sender.quotes.first?.map(\.number) == [1])
        #expect(rig.model.quotes.quotes.isEmpty && rig.model.selection.places.isEmpty)
        #expect(try await rig.wait { rig.texts.last?.marks.isEmpty == true })
        let line = ChatMessageSender.typedLine(
            rig.sender.sent[0].text, quotes: rig.sender.quotes[0], frame: nil, target: "claude",
            agents: [])
        #expect(
            line == "[Quote 1: \"A difference of one is a warning.\"] Stop here too. [Image 1]")

        // Undo in the empty field, as with the files.
        let editor = try #require(rig.field?.editor)
        editor.undoManager?.undo()
        #expect(rig.model.draft == "[Quote 1] Stop here too. [Image 1] ")
        #expect(rig.model.quotes.quotes.count == 1 && rig.model.attachments.count == 1)
        #expect(try await rig.wait { rig.texts.last?.marks.count == 1 })
    }

    @Test("A message that was not sent comes back with its quotes and its marks")
    func putBack() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        rig.sender.hold = .question
        try await rig.comment("Stop here too.", on: "A difference of one is a warning.")
        rig.send()
        let id = try #require(rig.conversation.pending.first?.id)
        rig.conversation.updatePending(id: id, state: .notSent("No terminal"))
        // The message field has a quote with the same number now.
        try await rig.comment("Why?", on: "The old plans have no reed entry")
        let rows = ChatRowMapper(events: [], pending: rig.conversation.pending).content().rows
        let row = try #require(rows.last)
        #expect(row.quotes.map(\.text) == ["A difference of one is a warning."])
        await rig.model.takeBack(row, of: rig.agent.id).value
        #expect(rig.model.draft == "[Quote 1] Why?\n[Quote 2] Stop here too.")
        #expect(
            rig.model.quotes.quotes.map(\.text) == [
                "The old plans have no reed entry", "A difference of one is a warning.",
            ])
        #expect(try await rig.wait { rig.texts.last?.marks.count == 2 })
    }

    @Test("A line of an earlier run shows its quotes as rows")
    func parsedLine() async throws {
        let quote = try #require(ChatQuote(number: 1, text: "One \"wrong\" thread"))
        let line = ChatMessageSender.typedLine(
            "[Quote 1] Why?", quotes: [quote], frame: nil, target: "", agents: [])
        let rows = ChatRowMapper(
            events: ChatFixtures.events([.userMessage(text: line, attachments: [])])
        ).content().rows
        guard case .user(let text, _, _) = rows.last?.content else {
            Issue.record("No row")
            return
        }
        #expect(text == "[Quote 1] Why?")
        #expect(rows.last?.quotes.map(\.text) == ["One 'wrong' thread"])
    }

    // MARK: Long quotes

    @Test("A long quote goes as a private file, and the send waits for it")
    func longQuote() async throws {
        let long = Array(repeating: "One thread moves the pattern.", count: 40)
            .joined(separator: "\n\n")
        let rig = try ChatQuoteRig([.agentReply(text: long)])
        defer { rig.close() }
        let text = try await rig.text()
        text.setSelectedRange(NSRange(location: 0, length: (text.string as NSString).length))
        rig.model.perform(.add)
        #expect(!rig.model.canSend(in: [rig.agent]))
        #expect(try await rig.wait { rig.model.addingCount == 0 })
        let quote = try #require(rig.model.quotes.quotes.first)
        let path = try #require(quote.filePath)
        #expect(path.hasPrefix(rig.folder.files.root.path(percentEncoded: false)))
        let saved = try String(contentsOfFile: path, encoding: .utf8)
        #expect(saved.hasPrefix("One thread moves the pattern.\nOne thread"))
        #expect(rig.folder.files.pathsInUse.contains(path))
        #expect(rig.model.canSend(in: [rig.agent]))
        rig.send()
        #expect(rig.sender.quotes[0].map(\.filePath) == [path])
    }

    @Test("Many short quotes: the longest goes in a file, so that the line is not too long")
    func longLine() async throws {
        let words = (0..<9).map { index in
            "Point \(index): " + String(repeating: "thread ", count: 70 + index)
        }
        let rig = try ChatQuoteRig([.agentReply(text: words.joined(separator: "\n\n"))])
        defer { rig.close() }
        for index in 0..<9 {
            let text = try await rig.text()
            try #require(text.blocks.count == 9)
            text.setSelectedRange(text.blocks[index])
            rig.model.perform(.add)
        }
        #expect(
            try await rig.wait {
                rig.model.canSend(in: [rig.agent])
                    && rig.model.quotes.quotes.contains { $0.filePath != nil }
            })
        let inFiles = rig.model.quotes.quotes.filter { $0.filePath != nil }.map(\.number)
        #expect(inFiles.contains(9) && inFiles.count < 5)
    }

    @Test("A quote that Rafu cannot save is not in the message, and the user reads why")
    func noFile() async throws {
        let rig = try ChatQuoteRig([
            .agentReply(text: String(repeating: "thread ", count: 200))
        ])
        defer { rig.close() }
        // The folder of the files is a file.
        try Data().write(to: rig.folder.files.root)
        let text = try await rig.text()
        text.setSelectedRange(NSRange(location: 0, length: 1_000))
        rig.model.perform(.add)
        #expect(try await rig.wait { rig.model.attachmentNotice != nil })
        #expect(rig.model.attachmentNotice == ChatScreenModel.quoteFileReason)
        #expect(rig.model.quotes.quotes.isEmpty && rig.model.isDraftEmpty)
    }

    // MARK: The voice

    @Test("The voice does not send a message with quotes, and it does not take them away")
    func voice() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.comment("Stop here too.", on: "A difference of one")
        let draft = rig.model.draft
        _ = rig.model.write(
            .init(
                text: "Run the tests.", mode: .replace, position: 1, card: rig.agent.id, turn: 1,
                isVisible: true))
        #expect(rig.model.draft == draft)
        #expect(
            rig.model.voiceSendGuard(turn: 2, isVisible: true, agents: [rig.agent]) != .ready)
        let waiting = try #require(rig.model.voice.waiting.first)
        rig.model.take(waiting)
        #expect(rig.model.draft == draft + "\nRun the tests.")
        #expect(rig.model.quotes.quotes.count == 1)
        rig.send()
        #expect(rig.sender.quotes.first?.count == 1)
    }

    // MARK: The keys

    @Test("The frame goes over the blocks of a reply, and each key does its work")
    func keys() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        let text = try await rig.text()
        try await rig.settle()
        rig.model.selectInNewestReply()
        let blocks = text.blocks
        #expect(blocks.count == 6 && rig.window.firstResponder === text)
        #expect(rig.model.selection.block?.range == blocks.last)
        let (up, down) = (try rig.key("", code: 126), try rig.key("", code: 125))
        text.keyDown(with: up)
        #expect(rig.model.selection.block?.range == blocks[4])
        let moreUp = try rig.key("", code: 126, shift: true)
        text.keyDown(with: moreUp)
        #expect(text.selectedRange() == NSUnionRange(blocks[3], blocks[4]))
        text.keyDown(with: try rig.key("", code: 125, shift: true))
        #expect(text.selectedRange() == blocks[4])
        text.keyDown(with: down)
        #expect(text.selectedRange() == blocks[5])
        text.keyDown(with: try rig.key("q", code: 12))
        #expect(rig.model.draft == "[Quote 1] " && rig.field?.editor != nil)
        rig.model.selectInNewestReply()
        text.keyDown(with: try rig.key("\u{1B}", code: 53))
        #expect(rig.window.firstResponder === rig.field?.editor && !rig.model.canQuote)
        rig.model.selectInNewestReply()
        text.keyDown(with: up)
        text.keyDown(with: try rig.key("c", code: 8))
        #expect(try await rig.wait { rig.card?.editor != nil })
        #expect(rig.model.quotes.quotes.count == 1)
    }

    @Test("The context menu of a reply has the three actions")
    func menu() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        let text = try await rig.select("The old plans")
        let frame = try #require(text.frames(of: text.selectedRange()).first)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: text.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: rig.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(text.menu(for: event))
        #expect(menu.items.prefix(3).map(\.title) == ChatQuoteAction.allCases.map(\.title))
        menu.update()
        #expect(menu.items.prefix(3).allSatisfy { $0.isEnabled })
        menu.performActionForItem(at: 0)
        #expect(rig.model.quotes.quotes.first?.text == "The old plans")
    }

    // MARK: Undo

    @Test("Undo is for the field with the keyboard, and never for a text that is gone")
    func undo() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        // As Edit > Undo.
        func undo() { rig.window.perform(#selector(EditMenu.undo(_:)), with: nil) }
        _ = try await rig.text()
        rig.window.makeFirstResponder(rig.field)
        rig.field?.editor?.insertText(
            "Is this right", replacementRange: NSRange(location: 0, length: 0))
        #expect(rig.model.draft == "Is this right")
        // The reply has the keyboard, and the field is empty for AppKit.
        try await rig.select("The old plans")
        undo()
        #expect(rig.model.draft == "Is this right")
        rig.window.makeFirstResponder(rig.field)
        rig.model.draft = ""
        try await rig.settle()
        rig.field?.editor?.insertText(
            "A long text of the user", replacementRange: NSRange(location: 0, length: 0))
        try await rig.select("The old plans")
        rig.model.perform(.add)
        rig.model.draft = "x"
        try await rig.settle()
        rig.window.makeFirstResponder(rig.field)
        undo()
        #expect(rig.model.draft == "x")
        // The steps of the card go with the card.
        try await rig.select("A difference of one")
        rig.model.perform(.comment)
        #expect(try await rig.wait { rig.card?.editor != nil })
        rig.card?.editor?.insertText("Why", replacementRange: NSRange(location: 0, length: 0))
        undo()
        #expect(rig.card?.editor?.string == "")
        #expect(rig.model.draft == "x")
        rig.card?.editor?.insertText("Why?", replacementRange: NSRange(location: 0, length: 0))
        rig.model.closeComment()
        #expect(try await rig.wait { rig.card == nil })
        undo()
        #expect(rig.model.draft == "x")
    }

    // MARK: The rest

    @Test("Two boards do not share a selection, a card or a quote")
    func twoBoards() async throws {
        let (first, second) = (try ChatQuoteRig(), try ChatQuoteRig())
        defer {
            first.close()
            second.close()
        }
        try await first.comment("Stop.", on: "A difference of one")
        try await second.select("The old plans")
        #expect(second.model.quotes.quotes.isEmpty && second.model.isDraftEmpty)
        #expect(second.texts.allSatisfy { $0.marks.isEmpty })
        #expect(!first.model.canQuote && second.model.canQuote)
    }

    @Test("The selection and the marks stay while the reply gets longer, and go with their text")
    func growth() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.comment("Stop.", on: "A difference of one")
        let text = try await rig.select("The old plans have no reed entry")
        func show(_ reply: String) async throws {
            rig.conversation.events = ChatFixtures.events([
                .userMessage(text: "Make the loom check the plan.", attachments: []),
                .agentReply(text: reply),
            ])
            try await rig.settle()
        }
        try await show(ChatQuoteRig.reply + "\n\nOne more paragraph.")
        #expect(rig.texts.last === text && text.string.hasSuffix("paragraph."))
        #expect(rig.model.canQuote && text.selectedRange().length > 0)
        #expect(text.marks.allSatisfy { text.has($0.place) } && text.marks.count == 1)
        try await show("Another answer.")
        #expect(!rig.model.canQuote && !text.marks.contains { text.has($0.place) })
        // The message keeps its quote.
        #expect(rig.model.quotes.quotes.count == 1)
    }

    @Test("No description has a word of a quote")
    func redaction() async throws {
        let rig = try ChatQuoteRig()
        defer { rig.close() }
        try await rig.comment("Stop.", on: "A difference of one")
        let place = try #require(rig.model.selection.places[1])
        for text in ["\(place)", "\(rig.model.quotes)", "\(rig.model.quotes.quotes)"] {
            #expect(!text.contains("difference"))
        }
        let mark = try #require(rig.texts.last?.marks.first)
        #expect(!"\(mark)".contains("difference"))
    }

    @Test("Text on a mark and on a selection reaches 4.5:1 in each bundled theme")
    func contrast() {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let text = ChatTone(hex: theme.ui.textPrimary)
            let background = ChatTone(hex: theme.ui.editorBackground)
            let tones = ChatQuoteInk.tones(ui: theme.ui, isDark: theme.isDark)
            for (name, tone) in [
                ("mark", tones.mark), ("hot", tones.hot), ("selection", tones.selection),
            ] {
                #expect(text.contrast(with: tone) >= 4.5, "\(theme.name), \(name)")
                #expect(tone != background, "\(theme.name), \(name) does not show")
            }
        }
    }

    @Test("The bar stays above the text, and the card below it, where the user can see them")
    func layout() {
        let area = CGRect(x: 0, y: 0, width: 360, height: 900)
        let visible = CGRect(x: 0, y: 300, width: 360, height: 400)
        func place(_ y: CGFloat, _ x: CGFloat = 40, isBar: Bool) -> CGRect {
            let size = isBar ? CGSize(width: 93, height: 33) : CGSize(width: 248, height: 120)
            let line = CGRect(x: x, y: y, width: 100, height: 20)
            let origin = ChatReplyFloatLayout.origin(
                size, isBar: isBar, first: line, last: line, area: area, visible: visible)
            return CGRect(origin: origin, size: size)
        }
        #expect(place(500, isBar: true).maxY == 494)
        #expect(place(500, isBar: false).minY == 526)
        // No room above, or below.
        #expect(place(305, isBar: true).minY == 331)
        #expect(place(660, isBar: false).maxY == 654)
        for isBar in [true, false] {
            for y in stride(from: 290.0, through: 690, by: 25) {
                for x in stride(from: 0.0, through: 300, by: 60) {
                    let frame = place(y, x, isBar: isBar)
                    #expect(visible.contains(frame), "\(isBar) \(x) \(y)")
                }
            }
        }
    }
}
