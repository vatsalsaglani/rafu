import AppKit
import Foundation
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

    /// As `lateLoad`, for pictures in the text of a reply: Rafu reads their sizes
    /// before the row shows, and a picture with no size has the standard shape.
    @Test("Pictures in replies: no height changes when they come, after Show, or when text comes")
    func inReplies() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let sizes = [(400, 250), (225, 350), (600, 125), (125, 450)]
        let data = sizes.map {
            ChatAttachmentTestFolder.picture(
                width: $0.0, height: $0.1,
                color: NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1))
        }
        func reply(_ row: Int, line: Int) throws -> ChatEvent {
            let pictures = try (0...(row % 4)).map { index in
                let url = try folder.write(
                    "Code/app/r\(row)-\(index).png", data[(row + index) % sizes.count])
                return "![Picture \(index) of row \(row)](\(url.absoluteString))"
            }
            // A heading for each one, a group, and a list. The last form has a file that
            // comes later, and one that Chat shows only after a press.
            let text =
                switch row % 3 {
                case 0: pictures.map { "### Heading\n\n\($0)\n\n- File: [x](file:///x.png)" }
                case 1: pictures
                default:
                    pictures.map { "- Item\n  \($0)" } + [
                        "![Late](\(folder.project.absoluteString)late.png)",
                        "![Outside](/Users/Shared/rafu-test-none/x.png)",
                    ]
                }
            return ChatEvent(
                id: .init(sessionID: "s", line: UInt64(line)), order: UInt64(line),
                timestamp: Date(timeIntervalSince1970: 1_700_000_000 + Double(line) * 60),
                kind: .agentReply(
                    text: "Text.\n\n" + text.joined(separator: "\n\n") + "\n\nEnd."))
        }
        var events: [ChatEvent] = []
        for row in 0..<9 {
            events.append(Fixture.event(row * 2))
            events.append(try reply(row, line: row * 2 + 1))
        }
        let conversation = ChatFixtureConversation(events: events)
        let fixture = Fixture(events: [], conversation: conversation)
        defer { fixture.close() }
        #expect(try await fixture.wait { fixture.height > 1_500 && fixture.fromEnd < 700 })
        let height = fixture.height
        try folder.write("Code/app/late.png", data[3])
        let scroll = try #require(fixture.scroll)
        var places = Array(stride(from: height - 600, through: 0, by: -1_800))
        places += places.reversed()
        for place in places {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: place))
            scroll.reflectScrolledClipView(scroll.contentView)
            var part = 0.0
            for _ in 0..<30 where part < 0.01 {
                try await Task.sleep(for: .milliseconds(40))
                fixture.view.layoutSubtreeIfNeeded()
                part = try magenta(in: fixture.view)
            }
            #expect(part > 0.01, "No picture at \(Int(place))")
            #expect(fixture.height == height)
            #expect(abs(scroll.contentView.bounds.minY - place) < 1)
        }
        // "Show" for each file, while the user reads in the middle.
        let middle = height / 2
        scroll.contentView.scroll(to: CGPoint(x: 0, y: middle))
        scroll.reflectScrolledClipView(scroll.contentView)
        fixture.panel.sharedGrants.add("/Users/Shared/rafu-test-none/x.png", in: "s")
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(30))
            fixture.view.layoutSubtreeIfNeeded()
        }
        #expect(fixture.height == height)
        #expect(abs(scroll.contentView.bounds.minY - middle) < 1)
        // Chat brings a row in the middle into view. Then the last reply gets one more
        // paragraph and one more picture: the rows above stay, and so does the place.
        fixture.screen.show(
            .init(
                id: events[9].id, start: nil,
                content: .subagent(ChatSubagent(callID: "x", name: "x", state: .working))),
            on: CanvasCardID(), now: Date())
        #expect(try await fixture.wait { abs(scroll.contentView.bounds.minY - middle) > 1 })
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(30))
            fixture.view.layoutSubtreeIfNeeded()
        }
        let place = scroll.contentView.bounds.minY
        #expect(place < height - 1_000)
        guard case .agentReply(let last) = events[17].kind else { return }
        let more = try folder.write("Code/app/more.png", data[2])
        events[17] = ChatEvent(
            id: events[17].id, order: events[17].order, timestamp: events[17].timestamp,
            kind: .agentReply(text: last + "\n\nMore.\n\n![More](\(more.absoluteString))"))
        conversation.events = events
        #expect(try await fixture.wait { fixture.height > height + 100 })
        #expect(fixture.height < height + 400)
        #expect(abs(scroll.contentView.bounds.minY - place) < 1)
        #expect(try magenta(in: fixture.view) > 0.01)
    }
}
