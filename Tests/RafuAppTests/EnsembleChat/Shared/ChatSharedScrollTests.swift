import AppKit
import RafuCore
import Testing

@testable import RafuApp

/// The page went empty before when a row changed its height. A picture that
/// comes late must not change one.
@Suite("Ensemble Chat: pictures that come late", .serialized) @MainActor
struct ChatSharedScrollTests {
    private typealias Fixture = ChatColumnScrollTests.Fixture

    /// The part of the visible page that has this colour.
    private func share(
        of view: NSView, _ matches: (_ red: Int, _ green: Int, _ blue: Int) -> Bool
    ) throws -> Double {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var hits = 0
        var all = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    continue
                }
                all += 1
                if matches(
                    Int(color.redComponent * 255), Int(color.greenComponent * 255),
                    Int(color.blueComponent * 255))
                {
                    hits += 1
                }
            }
        }
        return Double(hits) / Double(max(all, 1))
    }

    @Test("The heights are final before a picture comes, and the page always has its rows")
    func lateLoad() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let sizes = [(1_600, 1_000), (900, 1_400), (2_400, 500), (500, 1_800)]
        var events: [ChatEvent] = []
        var paths: [String] = []
        for row in 0..<16 {
            events.append(Fixture.event(row * 2))
            // The first row has one file, the next two files, up to four.
            let files = try (0...(row % 4)).map { index in
                let (width, height) = sizes[(row + index) % sizes.count]
                let url = try folder.write(
                    "Code/app/\(row)-\(index).png",
                    ChatAttachmentTestFolder.picture(
                        width: width, height: height,
                        color: NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)))
                paths.append(url.path(percentEncoded: false))
                // The size of the last file of a row is not in the record.
                return try ChatSharedRowTests.file(
                    url.path(percentEncoded: false), index == 3 ? nil : width,
                    index == 3 ? nil : height)
            }
            let line = UInt64(row * 2 + 1)
            events.append(
                ChatEvent(
                    id: .init(sessionID: "s", line: line), order: line,
                    timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(line) * 60),
                    kind: .sharedFiles(
                        ChatSharedFiles(callID: "c\(row)", caption: "Look", files: files))))
        }
        let fixture = Fixture(events: events)
        defer { fixture.close() }
        #expect(try await fixture.wait { fixture.height > 1_500 && fixture.fromEnd < 700 })
        // All rows are there now, and most pictures are not.
        let height = fixture.height
        let isMagenta = { (red: Int, green: Int, blue: Int) in
            red > 180 && green < 130 && blue > 180
        }

        // To the top and back, page after page, with new pictures each time.
        let scroll = try #require(fixture.scroll)
        var places = Array(stride(from: height - 600, through: 0, by: -900))
        places += places.reversed()
        for place in places {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: place))
            scroll.reflectScrolledClipView(scroll.contentView)
            // A picture of the window takes much more time than the other steps.
            var part = 0.0
            for _ in 0..<30 where part < 0.02 {
                try await Task.sleep(for: .milliseconds(40))
                fixture.view.layoutSubtreeIfNeeded()
                part = try share(of: fixture.view, isMagenta)
            }
            #expect(part > 0.02, "No picture at \(Int(place))")
            #expect(fixture.height == height)
            #expect(abs(scroll.contentView.bounds.minY - place) < 1)
        }
        #expect(
            ChatAttachmentThumbnails.shared.tileBytes <= ChatAttachmentThumbnails.tileByteLimit)
    }
}
