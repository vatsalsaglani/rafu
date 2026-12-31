import AVKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A video of a reply: its still picture, and the side panel. No test plays through
/// the speakers, and no video here has a sound track.
@Suite("Ensemble Chat: a video in a reply and in the side panel", .serialized)
@MainActor
struct ChatMediaVideoTests {
    private func file(_ url: URL, _ caption: String? = nil) throws -> ChatSharedFile {
        let path = url.path(percentEncoded: false)
        return try #require(
            ChatSharedFile(
                path: path, kind: ChatAttachmentRef.kind(ofPath: path), caption: caption))
    }

    @Test("Rafu reads the length, the shape and one still picture of a video")
    func poster() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let url = try folder.write("Code/app/a.mp4", try await ChatMediaFixtures.mp4())
        let request = ChatSharedFileRequest(
            file: try file(url), places: folder.places(), isGranted: false)
        let info = try #require(try await ChatMediaInfoCache.shared.info(request)?.get())
        #expect(info.pixelSize == CGSize(width: 320, height: 180) && !info.hasSound)
        #expect(abs(info.length - 2) < 0.1 && info.byteCount > 0)
        let thumbnails = ChatAttachmentThumbnails()
        let tile = try #require(
            try await thumbnails.tile(request, side: ChatMediaPoster.side)?.get())
        #expect(tile.pixelSize == CGSize(width: 320, height: 180))
        #expect(thumbnails.tileBytes > 0)

        // Cut in the middle, as a file that an agent still writes.
        try Data(contentsOf: url).prefix(300).write(to: url)
        #expect(await thumbnails.tile(request, side: 720).map { (try? $0.get()) == nil } == true)
        #expect(thumbnails.tileCount == 0)
        #expect(ChatMediaPoster.moment(ofLength: 4) == 0.4)
        #expect(ChatMediaPoster.moment(ofLength: 600) == 1)
    }

    private struct Rig {
        let stage: WhatsNewChatStills.Stage
        let shared: ChatSharedFiles
        let player: ChatMediaSilentPlayer

        @MainActor func selection(_ index: Int) -> ChatSharedSelection {
            .init(
                shared: shared, index: index, card: stage.agents[0].id,
                row: .event(ChatFixtures.events([.sharedFiles(shared)])[0].id),
                sessionID: "fixture")
        }

        /// Waits for `isDone`, at most 4 s.
        @MainActor func wait(_ isDone: () -> Bool) async throws -> Bool {
            for _ in 0..<100 where !isDone() { try await stage.rest(4) }
            return isDone()
        }
    }

    private func rig(block: VoiceSampleBlock? = nil) async throws -> Rig {
        let video = try await ChatMediaFixtures.mp4()
        var shared: ChatSharedFiles?
        let stage = try await WhatsNewChatStills.Stage(
            RafuThemeCatalog.indigo,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                )
            ],
            events: { folder in
                let files = try ["a.mp4", "b.wav", "c.mp4"].map { name in
                    let url = folder.appending(path: name)
                    try (name.hasSuffix("wav") ? ChatMediaFixtures.wav() : video).write(to: url)
                    return try file(url, "Words")
                }
                let all = ChatSharedFiles(callID: "share", caption: nil, files: files)
                shared = all
                return [.sharedFiles(all)]
            })
        let player = ChatMediaSilentPlayer(block: { block })
        stage.panel.media = player.playback
        try stage.mount(CGSize(width: 1_000, height: 700))
        try await stage.rest(8)
        return Rig(stage: stage, shared: try #require(shared), player: player)
    }

    @Test("A press starts the video. Another file, a tab and an open with no press do not")
    func onlyAPressStarts() async throws {
        let rig = try await rig()
        defer { rig.stage.close() }
        let panel = rig.stage.panel
        panel.openShared(rig.selection(0), plays: true)
        #expect(try await rig.wait { rig.player.playback.current != nil })
        let key = try #require(rig.player.playback.current?.key)
        #expect(key.place == .panel && key.window == panel.windowID && panel.mediaStart == nil)

        // The arrow keys: the first video stops, and nothing starts.
        panel.stepShared(1)
        #expect(rig.player.playback.current == nil && rig.player.engines[0].stopCount == 1)
        panel.stepShared(1)
        try await rig.stage.rest(30)
        panel.showShared(0)
        try await rig.stage.rest(30)
        panel.item = .links
        try await rig.stage.rest(10)
        panel.item = .shared
        panel.openShared(rig.selection(2))
        try await rig.stage.rest(30)
        #expect(rig.player.engines.count == 1)

        // Space in the panel is a press, and pauses the second time.
        panel.startMedia(rig.shared.files[2].path, canPause: true)
        #expect(try await rig.wait { rig.player.playback.current?.isPlaying == true })
        panel.startMedia(rig.shared.files[2].path, canPause: true)
        #expect(try await rig.wait { rig.player.playback.current?.isPlaying == false })
    }

    @Test("A closed panel, a closed tab and a closed window stop the video")
    func releases() async throws {
        let rig = try await rig()
        defer { rig.stage.close() }
        let panel = rig.stage.panel
        let playback = try #require(rig.player.playback)
        for close in [
            { panel.item = nil }, { panel.closeTabs([.shared], in: [.shared]) },
            {
                NotificationCenter.default.post(
                    name: NSWindow.willCloseNotification, object: rig.stage.window)
            },
        ] {
            panel.openShared(rig.selection(0), plays: true)
            #expect(try await rig.wait { playback.current != nil })
            close()
            #expect(playback.current == nil)
        }
        #expect(rig.player.engines.allSatisfy { $0.stopCount == 1 })
        // The panel closes before the file is open: it must not start later.
        panel.openShared(rig.selection(2), plays: true)
        panel.item = nil
        try await rig.stage.rest(40)
        #expect(playback.current == nil && rig.player.engines.count == 3)
    }

    @Test("Rafu Voice or a meeting: the press opens the panel and starts nothing")
    func blocked() async throws {
        let rig = try await rig(block: .meeting)
        defer { rig.stage.close() }
        rig.stage.panel.openShared(rig.selection(0), plays: true)
        try await rig.stage.rest(40)
        #expect(rig.stage.panel.item == .shared && rig.player.engines.isEmpty)
    }

    @Test("A video that the agent writes again drops its place and stops the old one")
    func changedFile() async throws {
        let rig = try await rig()
        defer { rig.stage.close() }
        let playback = try #require(rig.player.playback)
        rig.stage.panel.openShared(rig.selection(0), plays: true)
        #expect(try await rig.wait { playback.current != nil })
        let key = try #require(playback.current?.key)
        playback.seek(1)
        try await ChatMediaFixtures.mp4(seconds: 3).write(
            to: URL(filePath: rig.shared.files[0].path))
        #expect(try await rig.wait { playback.current == nil })
        #expect(playback.position(of: key) == 0)
    }

    /// An empty player: nothing plays.
    @Test("The player of macOS has no floating window, no Now Playing and no full screen")
    func playerView() async throws {
        let player = AVPlayer()
        var hasLeft = false
        let hosting = NSHostingView(
            rootView: ChatMediaPlayerView(player: player, name: "a.mp4") { hasLeft = true }
                .frame(width: 320, height: 180))
        hosting.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ChatMediaPlayerView.Host? {
            (view as? ChatMediaPlayerView.Host) ?? view.subviews.lazy.compactMap(find).first
        }
        let view = try #require(find(hosting))
        #expect(view.player === player && player.rate == 0)
        #expect(!view.updatesNowPlayingInfoCenter && !view.allowsPictureInPicturePlayback)
        #expect(!view.showsFullScreenToggleButton)
        view.keyDown(
            with: try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 53)))
        #expect(hasLeft)
        window.contentView = nil
        window.close()
    }
}
