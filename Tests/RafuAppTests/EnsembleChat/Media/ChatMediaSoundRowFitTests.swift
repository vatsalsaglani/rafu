import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The row's own content must never be taller than `ChatMediaLayout`
/// reserves for it, at the widths and at the text sizes the interface text
/// size setting allows, or a row would push into its neighbours.
@Suite("Ensemble Chat: a sound row fits the height its layout reserves")
@MainActor
struct ChatMediaSoundRowFitTests {
    private func row(width: Double, isNarrow: Bool, scale: Double, path: String = "Code/app/a.wav")
        throws -> NSBitmapImageRep
    {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let file = try #require(
            ChatSharedFile(
                path: folder.home.path(percentEncoded: false) + path, kind: .file,
                caption: "Amber, warm and slow"))
        let panel = ChatPanelSelection()
        let source = ChatSharedSource(
            shared: ChatSharedFiles(callID: nil, caption: nil, files: [file], pairs: []),
            row: .event(.init(sessionID: "s", line: 1)),
            agent: ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode),
            panel: panel, session: WorkspaceSession(), actions: ChatReplyActions())
        let height = ChatMediaLayout.soundRowHeight(width: width)
        let row = ChatMediaSoundRow(
            source: source, file: file, places: folder.places(), isGranted: false, number: 1,
            longest: 10, height: height, nameWidth: 200, isNarrow: isNarrow, isMarked: false,
            show: {})
        // The row's own content, with no outer fixed frame: its natural size
        // is what must fit inside the layout's reserved row height.
        let view =
            row.content
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.rafuTypeScale, scale)
            .environment(\.chatAskAboutFile) { _ in }
            .rafuTheme(RafuThemeCatalog.indigo)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: 200)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: fit)
        window.setContentSize(fit)
        hosting.layoutSubtreeIfNeeded()
        return try #require(PreviewRig.draw(hosting))
    }

    @Test("Standard interface text: wide and narrow content fits its row")
    func standard() throws {
        #expect(try row(width: 660, isNarrow: false, scale: 1).pixelsHigh <= 40 * 2)
        #expect(try row(width: 380, isNarrow: true, scale: 1).pixelsHigh <= 50 * 2)
    }

    @Test("Larger interface text: wide and narrow content still fits its row")
    func larger() throws {
        #expect(try row(width: 660, isNarrow: false, scale: 1.31).pixelsHigh <= 40 * 2)
        #expect(try row(width: 380, isNarrow: true, scale: 1.31).pixelsHigh <= 50 * 2)
    }

    @Test("A row with the button Show has the same height")
    func outside() throws {
        for scale in [1, 1.31] {
            let path = "Music/takes/a.wav"
            #expect(try row(width: 660, isNarrow: false, scale: scale, path: path).pixelsHigh <= 80)
            #expect(try row(width: 380, isNarrow: true, scale: scale, path: path).pixelsHigh <= 100)
        }
    }
}
