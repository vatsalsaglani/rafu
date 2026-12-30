import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the tab Shared files") @MainActor
struct ChatSharedPanelTests {
    private func selection(_ count: Int = 3, index: Int = 0) throws -> ChatSharedSelection {
        ChatSharedSelection(
            shared: ChatSharedFiles(
                callID: "c", caption: nil,
                files: try (0..<count).map { try ChatSharedRowTests.file("/work/\($0).png") }),
            index: index, card: CanvasCardID(),
            row: .event(.init(sessionID: "s", line: 1)), sessionID: "s")
    }

    private func panel() throws -> ChatPanelSelection {
        let panel = ChatPanelSelection()
        // Never the folders of the user.
        let name = "rafu-shared-panel-\(UUID().uuidString)"
        panel.sharedFolders = ChatSharedFolderList(
            defaults: try #require(UserDefaults(suiteName: name)))
        return panel
    }

    @Test("A click opens the one tab, and the next click changes its file")
    func open() throws {
        let panel = try panel()
        panel.openShared(try selection(index: 1))
        #expect(panel.item == .shared && panel.shared?.file?.name == "1.png")
        let keys = panel.sharedKeysRequest
        panel.openShared(try selection(index: 2))
        #expect(panel.shared?.index == 2 && panel.sharedKeysRequest == keys + 1)
        #expect(
            ChatPanelTabs.items(cards: [], terminal: nil, hasShared: true) == [.links, .shared])
        #expect(ChatPanelTabs.items(cards: [], terminal: nil) == [.links])
        #expect(ChatPanelFace.resolve(.shared, card: nil) == .shared)
        // An index that is not there opens nothing.
        let other = try self.panel()
        other.openShared(try selection(index: 3))
        #expect(other.item == nil && other.shared == nil)
    }

    @Test("The files stop at the ends")
    func step() throws {
        let panel = try panel()
        panel.openShared(try selection())
        panel.stepShared(-1)
        #expect(panel.shared?.index == 0)
        for _ in 0..<5 { panel.stepShared(1) }
        #expect(panel.shared?.index == 2)
        panel.showShared(9)
        #expect(panel.shared?.index == 2)
    }

    @Test("Closing the tab opens its neighbour and lets go of the files")
    func close() throws {
        let panel = try panel()
        panel.openShared(try selection())
        panel.closeTabs([.shared], in: [.links, .shared])
        #expect(panel.shared == nil && panel.item == .links && panel.closed.isEmpty)
    }

    @Test("The panel knows when the reply left the conversation")
    func gone() throws {
        let panel = try panel()
        let open = try selection()
        panel.openShared(open)
        let row = ChatRow(
            id: open.row, date: nil, content: .sharedFiles(open.shared))
        panel.checkShared(of: CanvasCardID(), in: [])
        #expect(panel.shared?.isInConversation == true)
        panel.checkShared(of: open.card, in: [])
        #expect(panel.shared?.isInConversation == false)
        panel.checkShared(of: open.card, in: [row])
        #expect(panel.shared?.isInConversation == true)
    }

    @Test("Escape gives the keyboard to the tile, one time")
    func escape() throws {
        let panel = try panel()
        panel.focusSharedTile()
        #expect(panel.sharedFocus == nil)
        panel.openShared(try selection(index: 1))
        panel.isFullSize = true
        panel.focusSharedTile()
        #expect(panel.sharedFocus?.index == 1 && !panel.isFullSize)
        panel.answerSharedFocus()
        #expect(panel.sharedFocus == nil)
    }

    @Test("The stage keeps the shape, and a tall picture opens at its top in full width")
    func plan() {
        let pane = CGSize(width: 420, height: 600)
        let state = ChatFrameSurfaceState()
        state.resized(to: pane)

        let normal = ChatSharedStagePlan(pixels: CGSize(width: 1_600, height: 1_000), form: nil)
        #expect(normal.size == CGSize(width: 1_200, height: 750) && normal.unit == 0.75)
        state.open(picture: normal.size, fitting: normal.fit)
        #expect(abs(state.viewport.scale - 400.0 / 1_200) < 0.001)

        // Before and after in one file: its full width.
        let wide = ChatSharedStagePlan(pixels: CGSize(width: 2_500, height: 550), form: nil)
        state.open(picture: wide.size, fitting: wide.fit)
        #expect(abs(state.viewport.scale - 400.0 / 1_200) < 0.001)

        let tall = ChatSharedStagePlan(pixels: CGSize(width: 780, height: 3_400), form: nil)
        state.open(picture: tall.size, fitting: tall.fit)
        #expect(abs(state.viewport.scale - 400.0 / 780) < 0.001)
        #expect(abs(state.viewport.x - 10) < 0.01 && state.viewport.y == 10)

        let small = ChatSharedStagePlan(pixels: CGSize(width: 40, height: 20), form: nil)
        state.open(picture: small.size, fitting: small.fit)
        #expect(state.viewport.scale == 1)

        // A new size of the pane shows all of it again.
        state.open(picture: wide.size, fitting: wide.fit)
        state.resized(to: CGSize(width: 820, height: 600))
        #expect(abs(state.viewport.scale - 800.0 / 1_200) < 0.001)
        // The user moved it: the next file starts in its full view.
        state.zoom(by: 2)
        state.open(picture: wide.size, fitting: wide.fit)
        #expect(abs(state.viewport.scale - 800.0 / 1_200) < 0.001)
    }

    @Test("Two pictures: one over the other for the line, or both in view")
    func compare() {
        let pixels = CGSize(width: 1_200, height: 600)
        let line = ChatSharedStagePlan(pixels: pixels, form: .slider)
        #expect(line.size == pixels && line.origins == [.zero, .zero])
        let both = ChatSharedStagePlan(pixels: pixels, form: .both)
        #expect(both.origins[1] == CGPoint(x: 0, y: 612) && both.size.height == 1_212)
        let portrait = ChatSharedStagePlan(
            pixels: CGSize(width: 600, height: 1_200), form: .both)
        #expect(portrait.origins[1] == CGPoint(x: 612, y: 0) && portrait.size.width == 1_212)
    }

    @Test("A long picture keeps its text readable, with the same limit for the memory")
    func viewerSide() {
        #expect(ChatSharedDecoder.viewerSide(width: 1_000, height: 1_000) == 2_560)
        let side = ChatSharedDecoder.viewerSide(width: 780, height: 17_000)
        #expect(side > 11_000)
        #expect(Double(side) * Double(side) * 780 / 17_000 <= 2_560 * 2_560 * 1.01)
    }

    @Test("The loader keeps only the shown pictures, and sees a changed file")
    func loader() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let data = ChatAttachmentTestFolder.picture(width: 60, height: 30)
        for name in ["a", "b"] { try folder.write("Code/app/\(name).png", data) }
        let places = folder.places()
        func request(_ name: String, checksum: String?) throws -> ChatSharedFileRequest {
            ChatSharedFileRequest(
                file: try #require(
                    ChatSharedFile(
                        path: folder.project.path(percentEncoded: false) + name, kind: .image,
                        byteCount: Int64(data.count), checksum: checksum)),
                places: places, isGranted: false)
        }
        let same = try request("a.png", checksum: ChatSharedDecoder.checksum(data))
        // The same number of bytes, but another content.
        let changed = try request("b.png", checksum: String(repeating: "0", count: 64))
        let loader = ChatSharedPictureLoader()
        await loader.show([same])
        #expect(try loader.answers[same.file]?.get().isChanged == false)
        #expect(try loader.answers[same.file]?.get().pixelSize == CGSize(width: 60, height: 30))
        await loader.show([changed])
        #expect(loader.answers.count == 1)
        #expect(try loader.answers[changed.file]?.get().isChanged == true)
        try FileManager.default.removeItem(at: folder.project.appending(path: "b.png"))
        await loader.show([changed])
        guard case .failure(.gone)? = loader.answers[changed.file] else {
            Issue.record("Not gone")
            return
        }
    }

    @Test("Ask puts the file in the message, or the words for a file that is gone")
    func ask() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let state = EnsembleChatViewState()
        state.panel.isFullSize = true
        let request = state.screen.focusRequest
        let url = folder.url.appending(path: "chart.png")
        try ChatAttachmentTestFolder.picture().write(to: url)
        await state.ask(aboutFile: .about(paths: [url.path(percentEncoded: false)]))?.value
        #expect(state.screen.attachments.count == 1 && !state.panel.isFullSize)
        #expect(state.screen.focusRequest == request + 1)
        state.ask(aboutFile: .makeAgain(name: "chart.png"))
        #expect(state.screen.draft.contains("Please make chart.png again."))
    }

    @Test("Copy puts the file and the picture on the pasteboard; a refused file gives a sentence")
    func copy() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let data = ChatAttachmentTestFolder.picture()
        try folder.write("Code/app/a.png", data)
        let pasteboard = ChatAttachmentTestFolder.pasteboard { _ in }
        defer { pasteboard.releaseGlobally() }
        var notices: [String] = []
        let request = try folder.request("Code/app/a.png")
        await ChatSharedFileActions.copyPicture(request, to: pasteboard) { notices.append($0) }
            .value
        #expect(pasteboard.data(forType: .png) == data)
        #expect(pasteboard.string(forType: .fileURL)?.hasSuffix("a.png") == true)
        await ChatSharedFileActions.copyPicture(
            try folder.request("Pictures/a.png"), to: pasteboard
        ) { notices.append($0) }.value
        #expect(notices == ["Show the picture first."])

        var shown: [URL] = []
        await ChatSharedFileActions.showInFinder(
            request, notify: { notices.append($0) }, reveal: { shown.append($0) })?.value
        #expect(shown.map(\.lastPathComponent) == ["a.png"])
        await ChatSharedFileActions.showInFinder(
            try folder.request("Code/app/none.png"), notify: { notices.append($0) },
            reveal: { shown.append($0) })?.value
        #expect(shown.count == 1 && notices.last == "This file is not there now.")
    }

    @Test("The line below the name")
    func line() throws {
        let places = ChatSharedFilePlaces(
            projects: ["/Users/ann/app"], attachments: nil, temporaries: [], allowed: [],
            home: "/Users/ann")
        func text(_ path: String, kind: ChatAttachmentRef.Kind = .image) throws -> String {
            ChatSharedFileText.line(
                ChatSharedFileRequest(
                    file: try ChatSharedRowTests.file(path, 900, 700, bytes: 2_000, kind: kind),
                    places: places, isGranted: false))
        }
        let size = ChatSharedRefusal.size(2_000)
        #expect(try text("/Users/ann/app/a.png") == "900 × 700 · \(size) · In the project")
        #expect(try text("/Users/ann/Documents/a.png").hasSuffix("In Documents"))
        #expect(try text("/Users/ann/app/a.pdf", kind: .file) == "PDF · \(size) · In the project")
    }
}
