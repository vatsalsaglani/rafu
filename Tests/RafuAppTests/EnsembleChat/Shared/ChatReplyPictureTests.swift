import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Local pictures that an agent writes in its reply.
@Suite("Ensemble Chat: pictures in a reply") @MainActor
struct ChatReplyPictureTests {
    private static let session = "0a1b2c3d-1111-4222-8333-0123456789ab"
    private static let brain = ".gemini/antigravity-cli/brain"

    private func places(_ folder: ChatSharedTestFolder, conversation: String? = nil)
        -> ChatSharedFilePlaces
    {
        ChatSharedFilePlaces(
            projects: [folder.project.path(percentEncoded: false)], attachments: nil,
            temporaries: [], home: folder.home.path(percentEncoded: false),
            conversation: conversation)
    }

    private func path(_ folder: ChatSharedTestFolder, _ name: String) -> String {
        folder.home.path(percentEncoded: false) + name
    }

    private func reply(
        _ text: String, _ folder: ChatSharedTestFolder, conversation: String? = nil,
        before: ChatReplyFiles? = nil
    ) -> ChatReadReply {
        ChatReadReply(
            source: text, program: .antigravity,
            place: ChatReplyPlace(
                root: folder.project.path(percentEncoded: false),
                places: places(folder, conversation: conversation)), before: before)
    }

    private func sizes(_ reply: ChatReadReply) -> [String] {
        reply.files?.shared.files.map { "\($0.width ?? 0)x\($0.height ?? 0)" } ?? []
    }

    @Test("The size comes from the file, and only when Chat may read it at once")
    func sizes() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let png = ChatAttachmentTestFolder.picture(width: 300, height: 200)
        let jpeg = ChatAttachmentTestFolder.picture(width: 120, height: 90, type: .jpeg)
        for name in ["Code/app/a.png", "Pictures/a.png", ".ssh/a.png", "Library/a.png"] {
            try folder.write(name, png)
        }
        try folder.write("Code/app/shots/b c.jpg", jpeg)
        try folder.write("Code/app/text.png", Data("no picture".utf8))
        try FileManager.default.createSymbolicLink(
            at: folder.project.appending(path: "link.png"),
            withDestinationURL: folder.home.appending(path: "Pictures/a.png"))
        let names = [
            "Code/app/a.png", "Pictures/a.png", ".ssh/a.png", "Library/a.png", "Code/app/none.png",
            "Code/app/text.png", "Code/app/link.png",
        ]
        let text =
            names.map { "![x](\(path(folder, $0)))" }.joined(separator: "\n\n")
            + "\n\n![x](shots/b%20c.jpg)"
        #expect(
            sizes(reply(text, folder)) == [
                "300x200", "0x0", "0x0", "0x0", "0x0", "0x0", "0x0", "120x90",
            ])
        // The board shows no pictures, so nothing is read for it.
        let board = ChatReadReply(source: text, program: .antigravity)
        #expect(board.files == nil && board.drawnParts.isEmpty)
    }

    @Test("The size of a large picture comes from its first bytes, and a turned one is turned")
    func header() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        // Noise does not get smaller: more bytes than the first read.
        let side = 700
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: 500, bitsPerSample: 8,
                samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24))
        let bytes = try #require(bitmap.bitmapData)
        var number: UInt32 = 7
        for index in 0..<side * 500 * 3 {
            number = number &* 1_664_525 &+ 1_013_904_223
            bytes[index] = UInt8(truncatingIfNeeded: number >> 16)
        }
        for (name, type) in [
            ("a.png", NSBitmapImageRep.FileType.png), ("b.tiff", .tiff), ("c.jpg", .jpeg),
        ] {
            let data = try #require(bitmap.representation(using: type, properties: [:]))
            #expect(data.count > 256 << 10)
            try folder.write("Code/app/\(name)", data)
            let size = ChatSharedDecoder.pixelSize(
                try folder.request("Code/app/\(name)"))
            #expect(size.map { [$0.width, $0.height] } == [side, 500], Comment(rawValue: name))
        }
        let small = ChatAttachmentTestFolder.picture(width: 60, height: 20, type: .jpeg)
        let source = try #require(CGImageSourceCreateWithData(small as CFData, nil))
        let turned = NSMutableData()
        let target = try #require(
            CGImageDestinationCreateWithData(turned, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImageFromSource(
            target, source, 0, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        try folder.write("Code/app/turned.jpg", turned as Data)
        let size = ChatSharedDecoder.pixelSize(try folder.request("Code/app/turned.jpg"))
        #expect(size.map { [$0.width, $0.height] } == [20, 60])
    }

    @Test("The folder of the conversation opens for pictures of this conversation only")
    func conversation() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let png = ChatAttachmentTestFolder.picture(width: 300, height: 200)
        let other = "0a1b2c3d-1111-4222-8333-0123456789ac"
        try folder.write("\(Self.brain)/\(Self.session)/a.png", png)
        try folder.write("\(Self.brain)/\(other)/a.png", png)
        try folder.write(".ssh/a.png", png)
        let own = folder.home.appending(path: "\(Self.brain)/\(Self.session)")
        try FileManager.default.createSymbolicLink(
            at: own.appending(path: "out"),
            withDestinationURL: folder.home.appending(path: ".ssh"))
        let text = [
            "\(Self.session)/a.png", "\(other)/a.png", "\(Self.session)/../\(other)/a.png",
            "\(Self.session)/out/a.png",
        ].map { "![x](file://\(path(folder, "\(Self.brain)/\($0)")))" }.joined(separator: "\n")
        #expect(
            sizes(reply(text, folder, conversation: Self.session)) == [
                "300x200", "0x0", "0x0", "0x0",
            ])
        #expect(sizes(reply(text, folder, conversation: other))[0...1] == ["0x0", "300x200"])
        #expect(sizes(reply(text, folder)) == ["0x0", "0x0", "0x0", "0x0"])
    }

    @Test("A folder of the conversation that is itself a link opens nothing")
    func conversationIsLink() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write(".ssh/a.png", ChatAttachmentTestFolder.picture())
        let brain = folder.home.appending(path: Self.brain)
        try FileManager.default.createDirectory(at: brain, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: brain.appending(path: Self.session),
            withDestinationURL: folder.home.appending(path: ".ssh"))
        let request = try folder.request(
            "\(Self.brain)/\(Self.session)/a.png",
            places: places(folder, conversation: Self.session))
        #expect(request.place == .conversation)
        do {
            _ = try ChatSharedFileAccess.open(request).byteCount
            Issue.record("The link opened")
        } catch {
            #expect(error == .link)
        }
    }

    @Test("Only Antigravity has such a folder, and the ID is the one of the row")
    func whoHasAFolder() {
        let antigravity = ChatFixtures.agent("A", cli: .antigravity, program: .antigravity)
        #expect(ChatSharedSource.conversation("x", of: antigravity) == "x")
        for cli in [ConductorCLIID.claudeCode, .codex, .grokBuild] {
            let agent = ChatFixtures.agent("A", cli: cli, program: nil)
            #expect(ChatSharedSource.conversation("x", of: agent) == nil)
        }
    }

    @Test("When a reply grows, its first pictures keep the size that they had")
    func grows() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write(
            "Code/app/a.png", ChatAttachmentTestFolder.picture(width: 300, height: 200))
        let first = reply("![x](a.png)\n\n![y](b.png)", folder)
        #expect(sizes(first) == ["300x200", "0x0"])
        // The first file changes and the second one comes.
        try folder.write("Code/app/a.png", ChatAttachmentTestFolder.picture(width: 20, height: 90))
        try folder.write("Code/app/b.png", ChatAttachmentTestFolder.picture(width: 50, height: 90))
        try folder.write("Code/app/c.png", ChatAttachmentTestFolder.picture(width: 70, height: 90))
        let grown = reply(
            "![x](a.png)\n\n![y](b.png)\n\nMore.\n\n![z](c.png)", folder, before: first.files)
        #expect(sizes(grown) == ["300x200", "0x0", "70x90"])
    }

    @Test("The reader reads a reply with a picture one time, and again for another project")
    func reader() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write(
            "Code/app/a.png", ChatAttachmentTestFolder.picture(width: 300, height: 200))
        let events = ChatFixtures.events([
            .agentReply(text: "No picture"), .agentReply(text: "![x](a.png)"),
            .agentReply(text: "![x](https://example.com/a.png)"),
        ])
        let reader = ChatReplyReader()
        let cache = ChatReadReplyCache()
        var root = folder.project.path(percentEncoded: false)
        func place(_ session: String) -> ChatReplyPlace {
            #expect(session == "fixture")
            return ChatReplyPlace(root: root, places: places(folder))
        }
        func read() async -> [ChatEvent.ID: ChatReadReply] {
            await withCheckedContinuation { continuation in
                reader.read(events, program: .codex, cache: cache, place: place) {
                    continuation.resume(returning: $0)
                }
            }
        }
        let replies = await read()
        let reply = try #require(replies[events[1].id])
        #expect(sizes(reply) == ["300x200"])
        #expect(reply.drawnParts == [.text("![Picture](rafu-shared:0-0)")])
        // A web address stays text, as before.
        #expect(replies[events[2].id]?.files == nil)
        #expect(replies[events[2].id]?.drawnParts.isEmpty == true)
        #expect(reader.unread(in: events, program: .codex, cache: cache, place: place).isEmpty)
        #expect(
            ChatReplyReader().unread(in: events, program: .codex, cache: cache, place: place)
                .isEmpty)
        root = "/other"
        #expect(
            reader.unread(in: events, program: .codex, cache: cache, place: place).map(\.id)
                == [events[1].id, events[2].id])
    }

    @Test("Files that a tool gave in the same turn show one time")
    func shownAbove() throws {
        let block = "```rafu\nshow: Shots\n/work/a.png\n/work/b.png\n```"
        func shared(_ names: String...) throws -> ChatEvent.Kind {
            .sharedFiles(
                ChatSharedFiles(
                    callID: names.joined(), caption: nil,
                    files: try names.map { try ChatSharedRowTests.file("/work/\($0).png") }))
        }
        func shownAbove(_ kinds: [ChatEvent.Kind]) -> Set<Int>? {
            let events = ChatFixtures.events(kinds)
            var replies: [ChatEvent.ID: ChatReadReply] = [:]
            for event in events {
                guard case .agentReply(let text) = event.kind else { continue }
                replies[event.id] = ChatReadReply(
                    source: text, program: .claudeCode,
                    place: ChatReplyPlace(
                        root: "/work",
                        places: ChatSharedFilePlaces(
                            projects: ["/work"], attachments: nil, temporaries: [],
                            home: "/Users/ann")))
            }
            return ChatRowMapper(events: events).content(replies: replies).rows.last?.shownAbove
        }
        let reply = ChatEvent.Kind.agentReply(text: "Look.\n\n" + block)
        #expect(shownAbove([try shared("a", "b", "c"), reply]) == [1])
        #expect(shownAbove([try shared("a"), try shared("b"), reply]) == [1])
        #expect(shownAbove([try shared("a"), reply]) == [])
        #expect(shownAbove([reply]) == [])
        // Another turn.
        #expect(
            shownAbove([
                try shared("a", "b"), .userMessage(text: "Again", attachments: []), reply,
            ]) == [])
    }

    // MARK: The tab

    private func source(_ files: [ChatSharedFile], pairs: [ChatSharedFiles.Pair] = []) throws
        -> ChatSharedSource
    {
        let panel = ChatPanelSelection()
        panel.sharedFolders = ChatSharedFolderList(
            defaults: try #require(
                UserDefaults(suiteName: TestDefaultsSuite.name("reply-pictures"))))
        return ChatSharedSource(
            shared: ChatSharedFiles(callID: nil, caption: nil, files: files, pairs: pairs),
            row: .event(.init(sessionID: Self.session, line: 3)),
            agent: ChatFixtures.agent("Agy", cli: .antigravity, program: .antigravity),
            panel: panel, session: WorkspaceSession(), actions: ChatReplyActions())
    }

    @Test("A link to a picture opens the one of the reply, or that picture alone")
    func links() throws {
        let files = try ["a", "b c"].map { try ChatSharedRowTests.file("/work/\($0).png") }
        let source = try source(files)
        func open(_ address: String, isOutside: Bool = false) throws -> Bool {
            source.openPicture(
                try #require(URL(string: address)), root: "/work", home: "/Users/ann",
                isOutside: isOutside)
        }
        #expect(try open("file:///work/b%20c.png"))
        #expect(source.panel.item == .shared && source.panel.shared?.index == 1)
        #expect(source.panel.shared?.shared.files.count == 2)
        #expect(source.panel.shared?.conversation == Self.session)
        #expect(try open("a.png") && source.panel.shared?.index == 0)
        #expect(try open("rafu-shared:1") && source.panel.shared?.index == 1)
        #expect(try open("/elsewhere/x.png"))
        #expect(source.panel.shared?.shared.files.map(\.path) == ["/elsewhere/x.png"])
        for other in [
            "https://example.com/a.png", "file:///work/notes.md", "rafu-shared:7", "mailto:a@b.c",
        ] {
            #expect(try !open(other), Comment(rawValue: other))
        }
        #expect(try !open("file:///work/a.png", isOutside: true))
    }

    @Test("A press on a marked pair opens it to compare, and on another file it does not")
    func pair() throws {
        let files = try [(10, 5), (10, 5), (10, 5)].enumerated().map {
            try ChatSharedRowTests.file("/work/\($0.offset).png", $0.element.0, $0.element.1)
        }
        let source = try source(files, pairs: [.init(first: 1, second: 2)])
        source.open(2)
        #expect(source.panel.sharedStage.isComparing && source.panel.shared?.index == 2)
        source.open(0)
        #expect(!source.panel.sharedStage.isComparing)
        source.open(1)
        #expect(source.panel.sharedStage.isComparing)
        // Without a mark, the user starts it.
        let free = try self.source(Array(files.prefix(2)))
        free.open(0)
        #expect(!free.panel.sharedStage.isComparing && free.shared.pair(at: 0)?.second == 1)
    }
}
