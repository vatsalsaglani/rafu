import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The cover and the icon of a note", .serialized)
@MainActor
struct CanvasNoteLookTests {
    private static func png() throws -> Data {
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    private final class Folder {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory
                .appending(path: "rafu-note-look-\(UUID())").resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        func has(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: url.appending(path: path).path)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    /// A terminal card that Codex runs in, and a note.
    static func agentCard() -> CanvasCard {
        var card = CanvasCard(
            title: "Codex — Mahjong", content: .terminal(groupID: TerminalGroupID()))
        card.startedBy = .user(.codex)
        return card
    }
    static func plainCard() -> CanvasCard {
        CanvasCard(title: "Plan", content: .note(snapshot: "Plan"))
    }

    /// The note of the shared fixture.
    @MainActor private struct Note {
        let fixture: CanvasAgentFixture
        let id: CanvasCardID
        let buffer: CanvasNoteBuffer
        var session: WorkspaceSession { fixture.session }
        var board: CanvasBoardState { fixture.board }
        var card: CanvasCard { board.cards.first { $0.id == id }! }
    }

    private func note() async throws -> Note {
        let fixture = try await CanvasAgentFixture()
        let card = fixture.cards[1]
        let buffer = try #require(
            fixture.session.canvasResources[fixture.board.id]?.note(for: card))
        return Note(fixture: fixture, id: card.id, buffer: buffer)
    }

    // MARK: Values

    @Test("The saved value of a cover is a name or a file of the workspace")
    func coverValues() {
        #expect(CanvasNoteCover.allCases.count == 12)
        for cover in CanvasNoteCover.allCases {
            #expect(CanvasNoteCoverChoice(value: cover.rawValue) == .drawn(cover))
            #expect(CanvasNoteCoverChoice.drawn(cover).value == cover.rawValue)
        }
        let file = CanvasNoteCoverChoice.picture("docs/a b.png")
        #expect(file.value == "file:docs/a b.png")
        #expect(CanvasNoteCoverChoice(value: file.value) == file)
        #expect(file.picture?.path == "docs/a%20b.png")
        for wrong in [
            "a cover from later", "", "file:", "file:/etc/a.png", "file:../a.png", "file:a/../b",
            "file:" + String(repeating: "a", count: 512),
        ] { #expect(CanvasNoteCoverChoice(value: wrong) == nil) }
        #expect(CanvasNoteCoverChoice(value: nil) == nil)
    }

    @Test("The emoji of the title wins, and an unknown symbol shows nothing")
    func iconValues() {
        #expect(CanvasNoteHeaderIcon(emoji: "🧵", symbol: "star") == .emoji("🧵"))
        #expect(CanvasNoteHeaderIcon(emoji: nil, symbol: "star") == .symbol("star"))
        #expect(CanvasNoteHeaderIcon(emoji: nil, symbol: nil) == nil)
        #expect(CanvasNoteHeaderIcon(emoji: nil, symbol: "not a name\n") == nil)
        #expect(CanvasNoteHeaderIcon.symbol("star").isAvailable)
        #expect(!CanvasNoteHeaderIcon.symbol("rafu.no.such.symbol").isAvailable)
    }

    @Test("Each emoji of the picker goes into a title and is found there again")
    func eachEmoji() throws {
        var lost: [String] = []
        for entry in AgentProfileIconCatalogue.bundled.emoji {
            let change = CanvasNoteTitleIcon.set(
                entry.value, in: "# Plan", title: "Plan", selection: NSRange())
            let source = change.map {
                ("# Plan" as NSString).replacingCharacters(in: $0.range, with: $0.replacement)
            }
            if source.flatMap(CanvasNoteTitleIcon.find(inNote:)) != entry.value {
                lost.append(entry.value)
            }
        }
        #expect(lost == [])
    }

    @Test("Edit mode without Live Markdown shows the emoji one time")
    func rawEdit() {
        let raw = CanvasNoteHeaderLook.panel(cover: nil, icon: .emoji("🧵"), isRawEdit: true)
        #expect(raw.icon == nil)
        #expect(raw.hasIconInTitle)
        #expect(!raw.hidesTitleEmoji)
        let read = CanvasNoteHeaderLook.panel(cover: nil, icon: .emoji("🧵"), isRawEdit: false)
        #expect(read.icon == .emoji("🧵"))
        #expect(read.hidesTitleEmoji)
        // A symbol is not in the text, so it stays, and the title keeps its words.
        let symbol = CanvasNoteHeaderLook.panel(cover: nil, icon: .symbol("star"), isRawEdit: true)
        #expect(symbol.icon == .symbol("star"))
        #expect(!symbol.hidesTitleEmoji)
    }

    @Test("A card of a later or an older Rafu opens")
    func files() throws {
        var card = CanvasCard(title: "Note", content: .note(snapshot: "x"))
        #expect(!String(decoding: try JSONEncoder().encode(card), as: UTF8.self).contains("Icon"))
        card.noteIcon = "star"
        let copy = try JSONDecoder().decode(CanvasCard.self, from: JSONEncoder().encode(card))
        #expect(copy.noteIcon == "star")
    }

    // MARK: Undo

    @Test("A cover is one Undo step in the note and one on the board")
    func coverUndo() async throws {
        let note = try await note()
        let text = note.buffer.markdown
        note.session.setNoteCover(.drawn(.weave), of: note.id, on: note.board)
        #expect(note.card.noteCover == "weave")
        note.buffer.undo()
        #expect(note.card.noteCover == nil)
        note.buffer.redo()
        #expect(note.card.noteCover == "weave")
        #expect(note.buffer.markdown == text)

        note.session.setNoteCover(nil, of: note.id, on: note.board)
        #expect(note.card.noteCover == nil)
        note.board.performUndo()
        #expect(note.card.noteCover == "weave")
        // The same cover again is no step.
        let revision = note.board.revision
        note.session.setNoteCover(.drawn(.weave), of: note.id, on: note.board)
        #expect(note.board.revision == revision)
    }

    @Test("A symbol takes the place of the emoji in one step; Remove takes both away")
    func iconUndo() async throws {
        let note = try await note()
        note.session.setNoteIcon(.emoji("🚀"), of: note.id, on: note.board)
        #expect(note.buffer.markdown.hasPrefix("# 🚀 Plan\n"))
        #expect(note.buffer.model.titleIcon == "🚀")
        #expect(note.card.noteIcon == nil)
        await note.buffer.undoStepEnds()

        note.session.setNoteIcon(.symbol("star"), of: note.id, on: note.board)
        #expect(note.buffer.markdown.hasPrefix("# Plan\n"))
        #expect(note.card.noteIcon == "star")
        note.buffer.undo()
        #expect(note.buffer.markdown.hasPrefix("# 🚀 Plan\n"))
        #expect(note.buffer.model.titleIcon == "🚀")
        #expect(note.card.noteIcon == nil)
        note.buffer.redo()
        #expect(note.buffer.markdown.hasPrefix("# Plan\n"))
        #expect(note.card.noteIcon == "star")

        note.session.setNoteIcon(.emoji("🧵"), of: note.id, on: note.board)
        await note.buffer.undoStepEnds()
        note.session.setNoteIcon(nil, of: note.id, on: note.board)
        #expect(note.buffer.markdown.hasPrefix("# Plan\n"))
        #expect(note.card.noteIcon == nil)
    }

    @Test("A copy of a card has its cover and its icon")
    func duplicate() async throws {
        let note = try await note()
        note.session.setNoteCover(.picture("a.png"), of: note.id, on: note.board)
        note.session.setNoteIcon(.symbol("star"), of: note.id, on: note.board)
        note.session.duplicateCanvasCard(note.board.id, note.id)
        let copy = try #require(note.board.cards.last)
        #expect(copy.id != note.id)
        #expect(copy.noteCover == "file:a.png")
        #expect(copy.noteIcon == "star")
    }

    // MARK: Files

    @Test("A cover from outside the workspace needs consent, and puts nothing in the text")
    func upload() async throws {
        let note = try await note()
        let root = try Folder()
        let outside = try Folder()
        let file = outside.url.appending(path: "photo.png")
        try Self.png().write(to: file)
        note.session.descriptor = WorkspaceDescriptor(
            displayName: "Notes",
            location: .local(LocalWorkspaceReference(path: root.url.path)))
        let text = note.buffer.markdown
        let target = CanvasNotePictureTarget(card: note.id, isCover: true)
        await note.session.addNotePictures(
            files: [file], to: target, on: note.board.id,
            preferences: CanvasAssetImportPreferences(
                suiteName: TestDefaultsSuite.name("dev.rafu.note-cover-consent")))
        let request = try #require(note.board.pendingAssetImport)
        #expect(request.note == target)
        #expect(note.card.noteCover == nil)
        note.board.pendingAssetImport = nil
        await note.session.importNotePictures(request)
        guard case .picture(let path) = CanvasNoteCoverChoice(card: note.card) else {
            Issue.record("No cover")
            return
        }
        #expect(path.hasPrefix(CanvasNotePictureFiles.folder))
        #expect(root.has(path))
        #expect(note.buffer.markdown == text)
        // The clean-up sees the file, on the card and in the Undo steps.
        #expect(note.card.noteTexts.contains { $0.contains(path) })
        note.session.setNoteCover(nil, of: note.id, on: note.board)
        #expect(!note.card.noteTexts.contains { $0.contains(path) })
        #expect(note.board.historyNoteTexts.contains { $0.contains(path) })
    }

    @Test("Paste in Read mode adds the picture at the end and starts Edit mode")
    func pasteInReadMode() async throws {
        let note = try await note()
        let board = NSPasteboard(name: .init("rafu-note-look-\(UUID())"))
        defer { board.releaseGlobally() }
        var added: [CanvasNotePasteboard.Content] = []
        note.buffer.textView.addPictures = { added.append($0) }
        board.clearContents()
        board.setString("plain", forType: .string)
        #expect(!note.buffer.pastePicture(from: board))
        #expect(!note.buffer.model.isEditing)
        let png = try Self.png()
        board.clearContents()
        board.setData(png, forType: .png)
        #expect(note.buffer.pastePicture(from: board))
        #expect(added == [.data(png)])
        #expect(note.buffer.model.isEditing)
        #expect(
            note.buffer.textView.selectedRange().location
                == (note.buffer.markdown as NSString).length)
    }

    // MARK: Menus and panels

    @Test("The slash menu has Icon and Cover only while the option is on")
    func slash() {
        #expect(CanvasNoteMenuItem.filtered("icon").map(\.title) == ["Icon"])
        #expect(CanvasNoteMenuItem.filtered("emoji").map(\.title) == ["Icon"])
        #expect(CanvasNoteMenuItem.filtered("cover").map(\.title) == ["Cover"])
        #expect(CanvasNoteMenuItem.filtered("cover", hasHeader: false).isEmpty)
        #expect(!CanvasNoteMenuItem.filtered("", hasHeader: false).contains { $0.group == "Note" })
    }

    @Test("The keys go through the covers and then the buttons")
    func gallery() {
        var chosen: [CanvasNoteCoverGalleryModel.Item] = []
        let new = CanvasNoteCoverGalleryModel(selected: nil) { chosen.append($0) }
        #expect(new.items.count == 13)
        #expect(new.isHighlighted(.cover(.thread)))
        new.move(.right)
        new.move(.down)
        new.chooseHighlighted()
        #expect(chosen == [.cover(CanvasNoteCover.allCases[5])])
        for _ in 0..<3 { new.move(.down) }
        #expect(new.isHighlighted(.upload))
        new.move(.right)
        #expect(new.isHighlighted(.upload))

        let has = CanvasNoteCoverGalleryModel(selected: .drawn(.mist)) { chosen.append($0) }
        #expect(has.isHighlighted(.cover(.mist)))
        has.move(.right)
        has.move(.right)
        has.chooseHighlighted()
        #expect(chosen.last == .remove)
    }

    @Test("With no icon the picker starts at the emoji, and tells each choice")
    func picker() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.note-look-picker")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { TestDefaultsSuite.remove(suite) }
        let model = AgentProfileIconPickerModel(
            catalogue: .bundled, recents: AgentProfileIconRecents(defaults: defaults),
            selection: .fallback, hasIcon: false)
        #expect(model.tab == .emoji)
        #expect(!model.hasIcon)
        #expect(model.choice == nil)
        let entry = try #require(AgentProfileIconCatalogue.bundled.emoji.first)
        model.select(entry)
        #expect(model.hasIcon)
        #expect(model.choice?.icon.value == entry.value)
        #expect(model.choice?.isRandom == false)
        // The same icon again is a new choice.
        let first = model.choice
        model.select(entry)
        #expect(model.choice != first)
        model.random()
        #expect(model.choice?.isRandom == true)
    }

    @Test("Each panel is of its own kind, and the menu items open it")
    func panels() async throws {
        let note = try await note()
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: 0, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tools = note.buffer.tools
        tools.theme = RafuThemeCatalog.indigo
        var icons: [CanvasNoteHeaderIcon?] = []
        tools.showIcons(anchor: .zero, over: window, icon: nil) { icons.append($0) }
        #expect(tools.picker == .icons)
        #expect(tools.pickerPanel?.canBecomeKey == true)
        #expect(tools.pickerPanel?.parent === window)
        let first = tools.pickerPanel
        tools.showCovers(anchor: .zero, over: window, cover: nil) { _ in }
        #expect(tools.picker == .covers)
        #expect(first?.parent == nil)
        tools.closePicker()
        #expect(tools.picker == nil)
        #expect(window.childWindows?.isEmpty != false)
        #expect(icons.isEmpty)
    }
}
