import AppKit
import RafuCore
import Testing

@testable import RafuApp

/// The page went empty before when a row changed its height. A picture that
/// comes late must not change one.
@Suite("Ensemble Chat: pictures that come late", .serialized) @MainActor
struct ChatSharedScrollTests {
    private typealias Fixture = ChatColumnScrollTests.Fixture

    /// The part of the visible page that is magenta, the colour of the pictures. A
    /// quarter of the size: this holds the main thread.
    private func magenta(in view: NSView) throws -> Double {
        let (width, height) = (Int(view.bounds.width) / 4, Int(view.bounds.height) / 4)
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: width * 4, bitsPerPixel: 32))
        bitmap.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let bytes = try #require(bitmap.bitmapData)
        let hits = (0..<width * height).count { pixel in
            bytes[pixel * 4] > 180 && bytes[pixel * 4 + 1] < 130 && bytes[pixel * 4 + 2] > 180
        }
        return Double(hits) / Double(width * height)
    }

    @Test("The heights are final before a picture comes, and the page always has its rows")
    func lateLoad() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let sizes = [(400, 250), (225, 350), (600, 125), (125, 450)]
        let data = sizes.map {
            ChatAttachmentTestFolder.picture(
                width: $0.0, height: $0.1,
                color: NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        }
        var events: [ChatEvent] = []
        for row in 0..<12 {
            events.append(Fixture.event(row * 2))
            // The first row has one file, the next two files, up to four.
            let files = try (0...(row % 4)).map { index in
                let (width, height) = sizes[(row + index) % sizes.count]
                let url = try folder.write(
                    "Code/app/\(row)-\(index).png",
                    data[(row + index) % sizes.count])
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
        // To the top and back, page after page, with new pictures each time.
        let scroll = try #require(fixture.scroll)
        var places = Array(stride(from: height - 600, through: 0, by: -1_100))
        places += places.reversed()
        for place in places {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: place))
            scroll.reflectScrolledClipView(scroll.contentView)
            // A picture of the window takes much more time than the other steps.
            var part = 0.0
            for _ in 0..<30 where part < 0.02 {
                try await Task.sleep(for: .milliseconds(40))
                fixture.view.layoutSubtreeIfNeeded()
                part = try magenta(in: fixture.view)
            }
            #expect(part > 0.02, "No picture at \(Int(place))")
            #expect(fixture.height == height)
            #expect(abs(scroll.contentView.bounds.minY - place) < 1)
        }
        #expect(
            ChatAttachmentThumbnails.shared.tileBytes <= ChatAttachmentThumbnails.tileByteLimit)
    }
}
