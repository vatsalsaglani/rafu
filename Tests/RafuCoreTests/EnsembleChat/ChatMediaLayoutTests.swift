import Testing

@testable import RafuCore

@Suite("Ensemble Chat: the height of the sound list and the shape of a video tile")
struct ChatMediaLayoutTests {
    @Test("A row is 40 pt wide, 64 pt when the chat is narrow")
    func rowHeight() {
        #expect(ChatMediaLayout.soundRowHeight(width: 660) == 40)
        #expect(ChatMediaLayout.soundRowHeight(width: 479) == 64)
        #expect(ChatMediaLayout.soundRowHeight(width: 480) == 40)
    }

    @Test("The height of the list grows with the row height and the gap between rows")
    func listHeight() {
        #expect(ChatMediaLayout.soundListHeight(count: 0, width: 660) == 0)
        let one = ChatMediaLayout.soundListHeight(count: 1, width: 660)
        let five = ChatMediaLayout.soundListHeight(count: 5, width: 660)
        #expect(one == ChatMediaLayout.soundRowHeight(width: 660) + ChatMediaLayout.listPadding * 2)
        #expect(five > one * 4)
    }

    @Test("The waveform width is never under 38% of the space, even for a very short sound")
    func waveWidth() {
        #expect(ChatMediaLayout.waveWidth(length: 1, longest: 100, available: 200) == 76)
        #expect(ChatMediaLayout.waveWidth(length: 100, longest: 100, available: 200) == 200)
        #expect(ChatMediaLayout.waveWidth(length: 0, longest: 0, available: 200) == 76)
    }

    @Test("A video tile is 16∶9 and at most 360 pt wide")
    func videoTile() {
        let wide = ChatMediaLayout.videoTile(width: 660)
        #expect(wide.width == 360)
        #expect(wide.height == 203)
        let narrow = ChatMediaLayout.videoTile(width: 200)
        #expect(narrow.width == 200)
        #expect(narrow.height == 113)
    }

    @Test("The height of n video tiles grows with the gap between them, never the caption")
    func videoListHeight() {
        #expect(ChatMediaLayout.videoListHeight(count: 0, width: 660) == 0)
        let one = ChatMediaLayout.videoListHeight(count: 1, width: 660)
        let three = ChatMediaLayout.videoListHeight(count: 3, width: 660)
        #expect(one == ChatMediaLayout.videoRowHeight(width: 660))
        #expect(three == one * 3 + ChatSharedFileLayout.gap * 2)
    }

    @Test("Numbers skip pictures, videos and other files, and keep the order of sounds")
    func numbers() throws {
        let files = try [
            ChatSharedFile(path: "/t/a.png", kind: .image),
            ChatSharedFile(path: "/t/b.wav", kind: .file),
            ChatSharedFile(path: "/t/c.mp4", kind: .file),
            ChatSharedFile(path: "/t/d.mp3", kind: .file),
            ChatSharedFile(path: "/t/e.pdf", kind: .file),
        ].map { try #require($0) }
        #expect(ChatMediaLayout.numbers(of: files) == [nil, 1, nil, 2, nil])
    }
}
