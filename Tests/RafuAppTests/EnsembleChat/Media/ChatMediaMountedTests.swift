import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A reply with pictures, sounds, videos and other files together: the height that
/// the layout says is the height that shows, before and after each file comes.
@Suite("Ensemble Chat: the height of a reply with all kinds of files", .serialized)
@MainActor
struct ChatMediaMountedTests {
    private static let rows = """
        Here it is.

        ```rafu
        show: All kinds
        shot.png | The page
        a.wav | Amber, warm
        tour.mp4 | The tour
        gone.wav | Birch, light
        plain.mp4
        notes.pdf
        ```

        The end.
        """

    private func write(in folder: ChatSharedTestFolder) async throws {
        try folder.write(
            "Code/app/shot.png",
            ChatAttachmentTestFolder.picture(width: 400, height: 250, color: .magenta))
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        try folder.write("Code/app/tour.mp4", try await ChatMediaFixtures.mp4())
        try folder.write("Code/app/plain.mp4", Data("no video".utf8))
        try folder.write("Code/app/notes.pdf", Data("x".utf8))
    }

    private struct Page: View {
        let source: ChatSharedSource
        let width: Double
        let scale: Double
        let height: (Double) -> Void

        var body: some View {
            VStack(spacing: 0) {
                ChatSharedFileRows(source: source, range: source.shared.files.indices)
                    .onGeometryChange(for: Double.self) {
                        $0.size.height
                    } action: {
                        height($0)
                    }
                Spacer(minLength: 0)
            }
            .frame(width: width, height: 1_200, alignment: .top)
            .background(.black)
            .environment(\.rafuTypeScale, scale)
            .rafuTheme(RafuThemeCatalog.indigo)
            .environment(\.colorScheme, .dark)
        }
    }

    @Test(
        "The drawn height is the height of the layout",
        arguments: [(660.0, 1.0), (380, 1), (660, 1.31), (380, 1.31)])
    func drawnHeight(_ width: Double, _ scale: Double) async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        // Files of another account's folder need a press, so nothing is read here.
        let files = try [
            "shot.png", "a.wav", "b.wav", "tour.mp4", "plain.mp4", "notes.pdf",
        ].map { name in
            let path = folder.project.path(percentEncoded: false) + name
            return try #require(
                ChatSharedFile(
                    path: path, kind: ChatAttachmentRef.kind(ofPath: path),
                    caption: name == "tour.mp4" ? "The tour" : nil))
        }
        var height = 0.0
        let hosting = NSHostingView(
            rootView: Page(
                source: ChatSharedSource(
                    shared: ChatSharedFiles(callID: nil, caption: nil, files: files),
                    row: .event(.init(sessionID: "s", line: 1)),
                    agent: ChatFixtures.agent("Claude", cli: .claudeCode, program: .claudeCode),
                    panel: ChatPanelSelection(), session: WorkspaceSession(),
                    actions: ChatReplyActions()),
                width: width, scale: scale, height: { height = $0 }))
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: 1_200)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(PreviewRig.draw(hosting))
        // The file card is the last thing: its lower border is the end of the rows.
        let pixels = Double(bitmap.pixelsHigh) / 1_200
        let last = try #require(
            (0..<bitmap.pixelsHigh).last { row in
                stride(from: 0, to: bitmap.pixelsWide, by: 7).contains { column in
                    guard let color = bitmap.colorAt(x: column, y: row) else { return false }
                    return color.redComponent + color.greenComponent + color.blueComponent > 0.06
                }
            })
        #expect(height > 400)
        #expect(abs(Double(last + 1) / pixels - height) <= 1)
    }

    @Test("A sound whose row is scrolled away has the small player, which brings the row back")
    func smallPlayer() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try await write(in: folder)
        let root = folder.project.path(percentEncoded: false)
        let text = Self.rows.replacing(/\n([a-z]+\.)/) { "\n\(root)\($0.output.1)" }
        var events = (1..<30).map { ChatColumnScrollTests.Fixture.event($0 * 2) }
        let id = ChatEvent.ID(sessionID: "s", line: 100)
        events.append(
            ChatEvent(
                id: id, order: 100, timestamp: Date(timeIntervalSince1970: 1_700_000_100),
                kind: .agentReply(text: text)))
        let fixture = ChatColumnScrollTests.Fixture(events: events)
        defer { fixture.close() }
        let media = try #require(ChatMediaSilentPlayer().playback)
        fixture.panel.media = media
        #expect(
            try await fixture.wait { fixture.height > 1_500 && fixture.fromEnd < 700 },
            "\(fixture.height), \(fixture.fromEnd)")
        let path = root + "a.wav"
        let key = ChatMediaKey(
            window: fixture.panel.windowID, sessionID: "s", place: .row(.event(id)), path: path)
        let request = ChatSharedFileRequest(
            file: try #require(ChatSharedFile(path: path, kind: .file, caption: nil)),
            places: folder.places(), isGranted: false)
        ChatMediaRowAction.toggle(request, key: key, playback: media)
        #expect(try await fixture.wait { media.current?.key == key })
        let scroll = try #require(fixture.scroll)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(try await fixture.wait { media.away != nil })
        #expect(media.isPlaying(key), "a sound goes on when its row is scrolled away")
        #expect(media.away?.name == "1 · Amber")
        media.away?.anchor.show()
        #expect(try await fixture.wait { media.away == nil })
        #expect(media.isPlaying(key))
    }

    @Test("No height changes when the files come, and a row out of view reads nothing")
    func lateFiles() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try await write(in: folder)
        let root = folder.project.path(percentEncoded: false)
        let text = Self.rows.replacing(/\n([a-z]+\.)/) { "\n\(root)\($0.output.1)" }
        var events = [
            ChatEvent(
                id: .init(sessionID: "s", line: 1), order: 1,
                timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                kind: .agentReply(text: text))
        ]
        // Much text below, so that the reply is above the page at first.
        events += (1..<30).map { ChatColumnScrollTests.Fixture.event($0 * 2) }
        let fixture = ChatColumnScrollTests.Fixture(events: events)
        defer { fixture.close() }
        fixture.panel.media = ChatMediaSilentPlayer().playback
        #expect(try await fixture.wait { fixture.height > 1_500 && fixture.fromEnd < 700 })
        let height = fixture.height
        #expect(ChatMediaInfoCache.shared.stamp(root + "a.wav") == nil)
        let scroll = try #require(fixture.scroll)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(
            try await fixture.wait {
                ChatMediaInfoCache.shared.stamp(root + "a.wav") != nil
                    && ChatMediaWaveformCache.shared.cachedPeaks(root + "a.wav") != nil
                    && ChatMediaInfoCache.shared.stamp(root + "tour.mp4") != nil
            })
        _ = try await fixture.wait { false }
        #expect(fixture.height == height)
        #expect(scroll.contentView.bounds.minY == 0)
    }
}
