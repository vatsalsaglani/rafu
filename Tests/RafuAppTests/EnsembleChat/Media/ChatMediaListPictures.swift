import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Draws the sounds and the video of a reply beside the design. It runs only with
/// `RAFU_PREVIEW_PICTURES`, the folder for the pictures; the pictures of the design are
/// in the same folder. Nothing plays: the engine is a double, so the side panel shows
/// the still picture of the video and not the player of macOS.
@Suite("Pictures of the sounds and the video, beside the design", .serialized)
@MainActor
struct ChatMediaListPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_PREVIEW_PICTURES"]

    private enum Scene: String, CaseIterable {
        case list, states, video, mini
    }

    private static let voices = [
        ("amber", "Amber, warm and slow", 10.0), ("birch", "Birch, light", 8),
        ("cedar", "Cedar, low", 11), ("dune", "Dune, bright", 7), ("ember", "Ember, fast", 5),
    ]

    @Test("Draws each picture", .enabled(if: folder != nil, "only with RAFU_PREVIEW_PICTURES"))
    func draw() async throws {
        let target = URL(filePath: try #require(Self.folder))
        let tour = try await ChatMediaFixtures.mp4(
            width: 1_280, height: 720, seconds: 24, frames: 12, draw: Self.tour)
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for scene in Scene.allCases {
                for isWide in [true, false] {
                    let app = try await picture(scene, theme, isWide: isWide, tour: tour)
                    let lowered = theme.name.lowercased()
                    let design =
                        switch (scene, isWide) {
                        case (.list, true): "playing-\(lowered)"
                        case (.list, false): "420-\(lowered)"
                        case (.states, true): "states-\(lowered)"
                        case (.states, false): "420-states-\(lowered)"
                        case (.video, true): "video-panel-\(lowered)"
                        case (.video, false): "420-video-\(lowered)"
                        case (.mini, true): "mini-\(lowered)"
                        case (.mini, false): "420-mini-\(lowered)"
                        }
                    try Self.write(
                        design: target.appending(path: "media-proto-b-\(design).png"), app: app,
                        isWide: isWide,
                        to: target.appending(
                            path:
                                "media-\(scene.rawValue)-\(isWide ? "wide" : "420")-\(lowered).png")
                    )
                }
            }
        }
    }

    private func picture(_ scene: Scene, _ theme: RafuTheme, isWide: Bool, tour: Data)
        async throws -> NSBitmapImageRep
    {
        var root = ""
        let isStates = scene == .states
        let stage = try await WhatsNewChatStills.Stage(
            theme,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done),
                    "Voice trial"
                )
            ],
            events: { folder in
                root = folder.path(percentEncoded: false)
                if !root.hasSuffix("/") { root += "/" }
                var rows: [String] = []
                for (index, (name, caption, seconds)) in Self.voices.enumerated() {
                    let isGone = isStates && name == "birch"
                    let isOutside = isStates && name == "dune"
                    // Rafu does not read the file outside: it needs a click.
                    let path =
                        isOutside
                        ? NSHomeDirectory() + "/Music/takes/dune.wav" : root + name + ".wav"
                    if !isGone, !isOutside {
                        try ChatMediaFixtures.wav(seconds: seconds) { fraction in
                            let time = fraction * seconds
                            let word = abs(sin(time * (2.1 + Double(index) * 0.3)))
                            return word < 0.18
                                ? 0.02 : word * (0.55 + 0.45 * sin(time * 17 + Double(index)))
                        }.write(to: URL(filePath: path))
                    }
                    rows.append("\(path) | \(caption)")
                }
                try (isStates ? tour.prefix(400) : tour).write(
                    to: folder.appending(path: "board-tour.mp4"))
                try ChatMediaFixtures.wav(seconds: 3) { abs(sin($0 * 16)) }
                    .write(to: folder.appending(path: "finish-bell.wav"))
                return [
                    .userMessage(
                        text: "Make five voices for the trial and let me hear them.",
                        attachments: []),
                    .agentReply(
                        text: """
                            Here are the five voices, each with the same sentence. Tell me the number that you want.

                            ```rafu
                            show: Five voices for the trial
                            \(rows.joined(separator: "\n"))
                            ```
                            """),
                    .userMessage(text: "And the tour of the board?", attachments: []),
                    .agentReply(
                        text: """
                            I recorded it with the new layout. It has no sound track.

                            ```rafu
                            show: The new layout
                            \(root)board-tour.mp4 | The tour of the board, 24 seconds
                            ```

                            ```rafu
                            show: The sound for a finished task
                            \(root)finish-bell.wav
                            ```

                            I changed no source file. The next step is the trial with the microphone; say when you want it.

                            The build took 41 seconds, and all tests passed. The list of the changed settings is in the plan. I can also make the voices again with a second sentence, when you want to hear how they read a number or a date.
                            """),
                ]
            })
        defer { stage.close() }
        let player = ChatMediaSilentPlayer()
        stage.panel.media = player.playback
        try stage.mount(CGSize(width: isWide ? 1_210 : 420, height: isWide ? 795 : 800))
        if isWide { stage.panel.width = 459 } else { stage.panel.isFullSize = scene == .video }
        try await stage.rest()
        let model = try #require(stage.model.conversations[stage.agents[0].id])
        let rows = model.events.map { ChatRow.ID.event($0.id) }

        if scene == .list || scene == .mini {
            let key = ChatMediaKey(
                window: stage.panel.windowID, sessionID: "fixture", place: .row(rows[1]),
                path: root + "cedar.wav")
            let request = ChatSharedFileRequest(
                file: try #require(ChatSharedFile(path: key.path, kind: .file, caption: nil)),
                places: stage.fixture.session.sharedFilePlaces(allowed: []), isGranted: true)
            ChatMediaRowAction.toggle(request, key: key, playback: player.playback)
            for _ in 0..<50 where player.playback.current == nil { try await stage.rest(4) }
            player.playback.seek(4.2)
        }
        if scene == .video || (isStates && isWide) {
            let file = try #require(
                ChatSharedFile(
                    path: root + "board-tour.mp4", kind: .file,
                    caption: "The tour of the board, 24 seconds"))
            stage.panel.openShared(
                .init(
                    shared: ChatSharedFiles(callID: nil, caption: nil, files: [file]), index: 0,
                    card: stage.agents[0].id, row: rows[3], sessionID: "fixture"))
        }
        try await stage.rest(20)
        let scroll = stage.view.allScrollViews.max {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        }
        if scene != .mini, let scroll {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        try await stage.rest(80)
        return try stage.picture()
    }

    /// A small board with six agents, as in the design.
    private nonisolated static func tour(_ context: CGContext, _ size: CGSize, _ time: Double) {
        func fill(_ hex: Int, _ rect: CGRect) {
            context.setFillColor(
                red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: 1)
            context.fill(rect)
        }
        fill(0x10141B, CGRect(origin: .zero, size: size))
        fill(0x1A1F2E, CGRect(x: 0, y: 0, width: size.width, height: 44))
        fill(0x1C2233, CGRect(x: 0, y: 44, width: 64, height: size.height))
        for (index, hex) in [0xE08A5F, 0x5FC9A8, 0x7FA2E8, 0xA892E0, 0xDFA550, 0x7DC088]
            .enumerated()
        {
            let x = 110.0 + Double(index % 3) * 390
            let y = 100.0 + Double(index / 3) * 310
            fill(
                Double(index) * 4 <= time ? hex : 0x2A3143,
                CGRect(x: x, y: y, width: 320, height: 220))
            fill(0x1F2532, CGRect(x: x + 3, y: y + 3, width: 314, height: 214))
            fill(hex, CGRect(x: x + 18, y: y + 20, width: 14, height: 14))
            fill(0x57617C, CGRect(x: x + 44, y: y + 20, width: 150, height: 13))
        }
    }

    /// The design at the left, with no controls of the page around it, and the app at the
    /// right. Only the app when the design has no such picture.
    private static func write(design url: URL, app: NSBitmapImageRep, isWide: Bool, to target: URL)
        throws
    {
        var images = [app.cgImage].compactMap(\.self)
        if let design = NSImage(contentsOf: url)?.cgImage(
            forProposedRect: nil, context: nil, hints: nil),
            let part = design.cropping(
                to: isWide
                    ? CGRect(x: 68, y: 168, width: 2_424, height: 1_632)
                    : CGRect(x: 280, y: 230, width: 840, height: 1_570))
        {
            images.insert(part, at: 0)
        }
        // Small enough for one file below 1.5 MB.
        let scale = isWide ? 0.6 : 1.0
        let sizes = images.map {
            CGSize(width: Double($0.width) * scale, height: Double($0.height) * scale)
        }
        let width = Int(sizes.map(\.width).reduce(0, +)) + 24 * (images.count - 1)
        let height = Int(sizes.map(\.height).max() ?? 0)
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.interpolationQuality = .high
        var x = 0.0
        for (image, size) in zip(images, sizes) {
            context.draw(
                image,
                in: CGRect(origin: CGPoint(x: x, y: Double(height) - size.height), size: size))
            x += size.width + 24
        }
        let image = try #require(context.makeImage())
        let data = try #require(
            NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: target)
    }
}

extension NSView {
    fileprivate var allScrollViews: [NSScrollView] {
        subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? [] + $0.allScrollViews }
    }
}
