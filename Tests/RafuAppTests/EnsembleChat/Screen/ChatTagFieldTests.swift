import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The composer in a window that never shows on the screen.
@MainActor
private struct ComposerWindow {
    let folder: ChatAttachmentTestFolder
    let model: ChatScreenModel
    let window: NSWindow
    let field: ChatMessageTextField
    let agents = ChatFixtures.agents

    init(_ draft: String = "") throws {
        folder = try ChatAttachmentTestFolder()
        model = ChatScreenModel(files: folder.files)
        model.draft = draft
        let composer = ChatComposer(
            agents: agents, model: model,
            board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
            session: WorkspaceSession(), sender: nil)
        let view = NSHostingView(rootView: VStack { composer })
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ChatMessageTextField? {
            (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
        }
        field = try #require(find(view))
    }

    func close() {
        window.close()
        folder.remove()
    }

    func focus(at place: Int? = nil) throws -> ChatMessageEditor {
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.editor)
        // The field selects all of its text first.
        let end = (editor.string as NSString).length
        editor.setSelectedRange(NSRange(location: place ?? end, length: 0))
        return editor
    }

    func picture(_ width: Int = 4) -> Data { ChatAttachmentTestFolder.picture(width: width) }
}

extension ChatMessageEditor {
    fileprivate func type(_ text: String) {
        insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }
}

@Suite("Tags of files in the message field")
@MainActor
struct ChatTagFieldTests {
    @Test("A tag goes where the paste was, also when the user writes on; pastes keep their order")
    func place() async throws {
        let composer = try ComposerWindow("The badge in is dark")
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus(at: 12)
        let first = model.addPicture(composer.picture(2_000))
        let second = model.addPicture(composer.picture())
        editor.type(" x")
        #expect(!model.canSend(in: composer.agents))
        await first.value
        await second.value
        #expect(model.draft == "The badge in [Image 1] [Image 2] x is dark")
        #expect(editor.string == model.draft)
        #expect(editor.selectedRange() == NSRange(location: 34, length: 0))
        #expect(model.attachments.map(\.number) == [1, 2])
        // The end, when the field does not have the keyboard.
        composer.window.makeFirstResponder(nil)
        await model.addFiles([try composer.folder.file("a.txt")]).value
        #expect(model.draft.hasSuffix("is dark [File 1] "))
    }

    @Test("A paste takes the place of the selection, and a file again gets a second mention")
    func selection() async throws {
        let composer = try ComposerWindow("see that now")
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        editor.setSelectedRange(NSRange(location: 4, length: 4))
        let file = try composer.folder.file("a.txt")
        await model.addFiles([file]).value
        #expect(model.draft == "see [File 1] now")
        editor.setSelectedRange(NSRange(location: 16, length: 0))
        await model.addFiles([file]).value
        #expect(model.draft == "see [File 1] now [File 1] ")
        #expect(model.attachments.count == 1)
        editor.setSelectedRange(NSRange(location: 25, length: 0))
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(model.draft == "see [File 1] now  " && model.attachments.count == 1)
    }

    @Test("Delete removes a tag as one character, and Undo brings it back with its file")
    func delete() async throws {
        let composer = try ComposerWindow()
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        for _ in 0..<2 { await model.addPicture(composer.picture()).value }
        let files = model.attachments
        #expect(model.draft == "[Image 1] [Image 2] ")
        editor.setSelectedRange(NSRange(location: 19, length: 0))
        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(model.draft == "[Image 1]  " && model.attachments == [files[0]])
        editor.undoManager?.undo()
        #expect(model.draft == "[Image 1] [Image 2] " && model.attachments == files)
        editor.undoManager?.redo()
        #expect(model.attachments == [files[0]])
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.doCommand(by: #selector(NSResponder.deleteForward(_:)))
        #expect(model.draft == "  " && model.attachments.isEmpty)
        // A removed number is not used again.
        await model.addPicture(composer.picture()).value
        #expect(model.attachments.map(\.number) == [3])
        for character in "[Image 1]" { editor.type(String(character)) }
        #expect(model.draft.contains("[Image 1]") && model.attachments.map(\.number) == [3])
    }

    @Test("The insertion point does not stop in a tag, and a selection has all of it")
    func movement() async throws {
        let composer = try ComposerWindow("ab ")
        defer { composer.close() }
        let editor = try composer.focus()
        await composer.model.addPicture(composer.picture()).value
        // "ab [Image 1] "
        editor.setSelectedRange(NSRange(location: 12, length: 0))
        editor.doCommand(by: #selector(NSResponder.moveLeft(_:)))
        #expect(editor.selectedRange().location == 3)
        editor.doCommand(by: #selector(NSResponder.moveRight(_:)))
        #expect(editor.selectedRange().location == 12)
        editor.doCommand(by: #selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(editor.selectedRange() == NSRange(location: 3, length: 9))
        let tags = [NSRange(location: 3, length: 9)]
        func select(_ start: Int, _ length: Int) -> NSRange {
            ChatMessageEditor.selection(
                NSRange(location: start, length: length), from: NSRange(location: 0, length: 0),
                tags: tags, jumps: false)
        }
        #expect(select(5, 0).location == 3 && select(10, 0).location == 12)
        #expect(select(4, 5) == NSRange(location: 3, length: 9))
        // Text after a tag has the font of the message.
        editor.setSelectedRange(NSRange(location: 12, length: 0))
        editor.type("z")
        #expect(
            editor.textStorage?.attribute(.font, at: 12, effectiveRange: nil) as? NSFont
                == composer.field.font)
        #expect(
            (editor.textStorage?.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)?
                .isFixedPitch == true)
    }

    @Test("A text goes in at the insertion point as one undo step, and not in a tag")
    func insert() async throws {
        let composer = try ComposerWindow("ab")
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        await model.addPicture(composer.picture()).value
        #expect(model.draft == "ab [Image 1] ")
        editor.setSelectedRange(NSRange(location: 12, length: 0))
        editor.type("!")
        // Undo has one step for each turn of the run loop.
        #expect(await waitUntil { editor.undoManager?.groupingLevel == 0 })
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        model.insert("Fix the parser test.")
        #expect(model.draft == "ab Fix the parser test. [Image 1]! ")
        #expect(editor.selectedRange().location == 23)
        editor.undoManager?.undo()
        #expect(model.draft == "ab [Image 1]! " && model.attachments.count == 1)
        composer.window.makeFirstResponder(nil)
        model.insert("End.")
        #expect(model.draft == "ab [Image 1]! End.")
    }

    @Test("A tag and a text wait for the input method")
    func markedText() async throws {
        let composer = try ComposerWindow("a ")
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        let none = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText(
            "ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        let adding = model.addPicture(composer.picture())
        await adding.value
        model.insert("Now")
        #expect(editor.hasMarkedText() && editor.string == "a ni")
        #expect(!model.canSend(in: composer.agents))
        editor.insertText("你", replacementRange: none)
        #expect(await waitUntil { model.draft == "a 你 [Image 1] Now" })
        #expect(model.addingCount == 0 && model.attachments.count == 1)
    }

    @Test("After a send the count starts at 1, and Undo brings the text and its files back")
    func send() async throws {
        let composer = try ComposerWindow("Look ")
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        await model.addPicture(composer.picture()).value
        let files = model.attachments
        model.send(
            agents: composer.agents,
            board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
            session: WorkspaceSession(), sender: ChatFixtureSender())
        #expect(model.draft.isEmpty && model.attachments.isEmpty)
        #expect(await waitUntil { editor.string.isEmpty })
        await model.addPicture(composer.picture()).value
        #expect(model.draft == "[Image 1] " && model.attachments != files)
        editor.undoManager?.undo()
        #expect(model.draft.isEmpty)
        editor.undoManager?.undo()
        #expect(model.draft == "Look [Image 1] " && model.attachments == files)
    }

    @Test("Removing a small picture takes its tags out of the text")
    func remove() async throws {
        let composer = try ComposerWindow()
        defer { composer.close() }
        let model = composer.model
        let editor = try composer.focus()
        for _ in 0..<2 { await model.addPicture(composer.picture()).value }
        editor.type("as in [Image 1]")
        model.removeAttachment(try #require(model.attachments.first))
        #expect(model.draft == "[Image 2] as in ")
        #expect(editor.string == model.draft && model.attachments.map(\.number) == [2])
        editor.undoManager?.undo()
        #expect(model.attachments.map(\.number) == [1, 2])
    }

    // MARK: Look

    @Test("The text does not move when the field gets the keyboard, and the tag keeps its colour")
    func look() async throws {
        let composer = try ComposerWindow("The badge in is not clear. Make the row of it larger.")
        defer { composer.close() }
        await composer.model.addPicture(composer.picture()).value
        #expect(await waitUntil { composer.field.stringValue == composer.model.draft })
        let tag = try #require(
            ChatAttachmentToken.places(
                in: composer.model.draft, of: composer.model.attachments.tokens
            ).first)
        func color() throws -> NSColor {
            let field = composer.field
            let bitmap = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
            field.cacheDisplay(in: field.bounds, to: bitmap)
            let box = try #require(field.boxes(of: tag.range).first)
            let scale = CGFloat(bitmap.pixelsWide) / field.bounds.width
            return try #require(
                bitmap.colorAt(x: Int((box.minX + 2) * scale), y: Int(box.midY * scale)))
        }
        let boxes = composer.field.boxes(of: tag.range)
        #expect(boxes.count == 1)
        let without = try color()
        #expect(without.alphaComponent > 0)
        _ = try composer.focus()
        #expect(composer.field.boxes(of: tag.range) == boxes)
        #expect(try color() == without)
        composer.window.makeFirstResponder(nil)
        #expect(try color() == without)
        #expect(composer.field.boxes(of: tag.range) == boxes)
    }

    @Test("A tag does not break, and the height has room for it")
    func height() throws {
        let text = "The badge in [Image 3] is not clear. Make it like [Image 1], and [Image 2]."
        let refs = try (1...3).map { (number: Int) in
            try #require(
                ChatAttachmentRef(path: "/\(number).png", kind: .image, number: number))
        }
        let tags = ChatAttachmentToken.places(in: text, of: refs.tokens).map(\.range)
        #expect(tags.count == 3)
        let look = ChatTagLook(font: ChatMessageField.font(.standard))
        for width in stride(from: 90.0, through: 600, by: 7) {
            let laid = ChatTagText(text, tags: tags, look: look, width: width + 4, lineLimit: 20)
            for tag in tags { #expect(laid.layout.boxes(of: tag).count == 1) }
            #expect(
                laid.height == ChatMessageField.height(of: text, width: width, tags: tags)
                    || laid.height > ChatMessageField.height(
                        of: String(repeating: "\n", count: 20), width: width) - 1
            )
        }
    }

    @Test("The words in a tag are readable in each theme")
    func contrast() {
        for choice in RafuThemeChoice.allCases {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let ui = theme.ui
            let text = ChatTone(hex: ui.textPrimary)
            let info = ChatTone(hex: ui.info ?? RafuTheme.defaultInfoHex)
            for surface in [ChatTone(hex: ui.elevatedBackground), ChatStyle.userBubble(ui: ui)] {
                let fill = surface.mixed(with: info, ChatStyle.tagFillPart)
                #expect(text.contrast(with: fill) >= 4.5, "\(theme.name)")
            }
        }
    }
}
