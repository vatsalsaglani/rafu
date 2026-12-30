import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of shared files at the right of the prototype. Set
/// `RAFU_SHARED_PICTURES` to a folder, and `RAFU_SHARED_PROTOTYPE` to the folder
/// with the screenshots of the prototype. Invented files only.
@Suite(
    "Pictures of shared files", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_SHARED_PICTURES"] != nil))
@MainActor
struct ChatSharedPictures {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private static let folder = URL(
        filePath: environment["RAFU_SHARED_PICTURES"] ?? "/nonexistent")
    private static let prototype = URL(
        filePath: environment["RAFU_SHARED_PROTOTYPE"] ?? "/nonexistent")

    struct Shot: Sendable, CustomTestStringConvertible {
        enum Scene: Sendable { case one, pair, three, four, twelve, wide, tall, mixed, problems }

        let name: String
        let scene: Scene
        let theme: String
        var isNarrow = false
        /// The open file in the panel.
        var open: Int?
        var compare: ChatSharedCompareForm?
        var zoom = 1.0
        var testDescription: String { name }
    }

    nonisolated static let shots: [Shot] = [
        .init(name: "01-one-picture-indigo", scene: .one, theme: "indigo"),
        .init(name: "02-one-picture-khadi-narrow", scene: .one, theme: "khadi", isNarrow: true),
        .init(name: "05-pair-two-tiles-narrow", scene: .pair, theme: "indigo", isNarrow: true),
        .init(
            name: "06-pair-panel-slider-zoom", scene: .pair, theme: "indigo", open: 0,
            compare: .slider, zoom: 1.25),
        .init(
            name: "07-pair-panel-two-tiles-khadi", scene: .pair, theme: "khadi", open: 0,
            compare: .both),
        .init(name: "08-three-indigo", scene: .three, theme: "indigo"),
        .init(name: "09-three-narrow-khadi", scene: .three, theme: "khadi", isNarrow: true),
        .init(name: "10-four-panel-open-indigo", scene: .four, theme: "indigo", open: 1),
        .init(name: "13-twelve-rows-indigo", scene: .twelve, theme: "indigo"),
        .init(name: "14-twelve-narrow-khadi", scene: .twelve, theme: "khadi", isNarrow: true),
        .init(name: "18-wide-rows-indigo", scene: .wide, theme: "indigo"),
        .init(name: "21-wide-narrow", scene: .wide, theme: "indigo", isNarrow: true),
        .init(name: "22-wide-panel-zoom", scene: .wide, theme: "indigo", open: 0, zoom: 2.4),
        .init(name: "23-tall-indigo", scene: .tall, theme: "indigo"),
        .init(name: "24-tall-panel-khadi", scene: .tall, theme: "khadi", open: 0),
        .init(name: "25-mixed-indigo", scene: .mixed, theme: "indigo"),
        .init(name: "26-mixed-narrow-khadi", scene: .mixed, theme: "khadi", isNarrow: true),
        .init(name: "27-mixed-panel-pdf", scene: .mixed, theme: "indigo", open: 2),
        .init(name: "34-problems-indigo", scene: .problems, theme: "indigo"),
        .init(name: "35-problems-khadi", scene: .problems, theme: "khadi"),
        .init(name: "36-problems-narrow", scene: .problems, theme: "indigo", isNarrow: true),
        .init(
            name: "37-problems-panel-outside-project", scene: .problems, theme: "indigo", open: 4),
        .init(name: "39-problems-panel-gone", scene: .problems, theme: "indigo", open: 0),
        .init(name: "40-problems-panel-changed", scene: .problems, theme: "indigo", open: 1),
    ]

    @Test("Each scene beside the prototype", arguments: shots)
    func scenes(_ shot: Shot) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: shot.theme, systemScheme: .dark)
        let image = try await draw(shot, theme: theme)
        let old = NSImage(
            contentsOf: Self.prototype.appending(path: "shared-files-\(shot.name).png"))
        try write(image, beside: old, to: "shared-files-\(shot.name).png", theme: theme)
    }

    /// The problem tiles and the panel, for each theme.
    @Test("All themes")
    func themes() async throws {
        let shot = Shot(name: "", scene: .problems, theme: "", open: 1)
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let image = try await draw(shot, theme: theme)
            try write(
                image, beside: nil, to: "shared-files-theme-\(choice.rawValue).png", theme: theme)
        }
    }

    private func draw(_ shot: Shot, theme: RafuTheme) async throws -> NSBitmapImageRep {
        let name = TestDefaultsSuite.name("shared-pictures")
        defer { TestDefaultsSuite.remove(name) }
        let words = words(shot.scene)
        var shared: ChatSharedFiles?
        var row: ChatRow.ID?
        let stage = try await WhatsNewChatStills.Stage(
            theme,
            agents: [
                (
                    ChatFixtures.agent(
                        "Claude Code", cli: .claudeCode, program: .claudeCode, status: .done), nil
                ),
                (
                    ChatFixtures.agent("Codex", cli: .codex, program: .codex, status: .done), nil
                ),
            ],
            events: { folder in
                let files = ChatSharedFiles(
                    callID: "share", caption: words.caption,
                    files: try files(shot.scene, .init(folder: folder)))
                shared = files
                let kinds: [ChatEvent.Kind] = [
                    .userMessage(text: words.question, attachments: []),
                    .agentReply(text: words.reply), .sharedFiles(files),
                    .agentReply(text: words.after),
                ]
                row = .event(ChatFixtures.events(kinds)[2].id)
                return kinds
            })
        defer { stage.close() }
        stage.panel.sharedFolders = ChatSharedFolderList(
            defaults: try #require(UserDefaults(suiteName: name)))
        let size = CGSize(width: shot.isNarrow ? 418 : 1_045, height: 804)
        try stage.mount(size)
        stage.panel.width = 420
        try await stage.rest(20)
        if let open = shot.open {
            stage.panel.openShared(
                .init(
                    shared: try #require(shared), index: open, card: stage.agents[0].id,
                    row: try #require(row), sessionID: "s"))
            try await stage.rest(40)
            if let compare = shot.compare {
                stage.panel.sharedStage.compare(true)
                stage.panel.sharedStage.form = compare
                stage.panel.sharedStage.split = 0.62
                try await stage.rest(20)
            }
            if shot.zoom != 1 { stage.panel.sharedStage.surface.zoom(by: shot.zoom) }
        }
        try await stage.rest(60)
        return try stage.picture()
    }

    private func words(_ scene: Shot.Scene) -> (
        question: String, reply: String, caption: String, after: String
    ) {
        switch scene {
        case .one:
            (
                "Show me the new sidebar.", "This is the sidebar after the change.",
                "The sidebar with the new row height.", "Tell me if a row is too low."
            )
        case .pair:
            (
                "How does the toolbar look after your change?",
                "I made the toolbar smaller. Here are the two states.",
                "The toolbar, before and after.",
                "The sidebar is wider, and the main button has the accent colour."
            )
        case .three:
            (
                "Show me the three themes.", "The three looks of the settings window.",
                "Indigo, Khadi and the high-contrast look.",
                "Tell me which one you want as the standard."
            )
        case .four:
            (
                "What did the test run make?", "The run made four pictures.",
                "Screenshots of the test run.", "All four are in the folder .rafu/shots."
            )
        case .twelve:
            (
                "Make screenshots of each settings page.",
                "I made a screenshot of each of the 12 pages.", "All pages of Settings.",
                "Page 7 has a text that is cut off. I can repair it."
            )
        case .wide:
            (
                "Compare the three message fields.", "Here are the comparison pictures.",
                "Five variants of the message field, and five of the header. 2,500 x 550 pixels each.",
                "Variant 3 is the one that I recommend."
            )
        case .tall:
            (
                "Show me the full page.", "This is the whole page from top to bottom.",
                "The start page, 780 x 3,400 pixels, and two details.",
                "The footer is too far down on a small screen."
            )
        case .mixed:
            (
                "Give me everything from the release check.", "The release check made these files.",
                "The report, the numbers and the pictures of the release check.",
                "The report says that launch is 12 % faster."
            )
        case .problems:
            (
                "Where are the pictures from yesterday?", "These are the files that I shared.",
                "Each tile says what is wrong, in words and with an icon.",
                "I can make the missing picture again."
            )
        }
    }

    private func files(_ scene: Shot.Scene, _ sample: ChatSharedSample) throws -> [ChatSharedFile] {
        switch scene {
        case .one: return [try sample.picture("sidebar-after.png", 1_440, 900, variant: 1)]
        case .pair:
            return [
                try sample.picture("toolbar-before.png", 1_280, 800),
                try sample.picture("toolbar-after.png", 1_280, 800, variant: 1),
            ]
        case .three:
            return [
                try sample.picture("settings-indigo.png", 1_440, 900),
                try sample.picture("settings-khadi.png", 1_440, 900, .window, .light),
                try sample.picture("settings-contrast.png", 1_440, 900, .window, .blue, variant: 1),
            ]
        case .four:
            return [
                try sample.picture("board-zoomed.png", 1_600, 900, .window, .blue),
                try sample.picture("usage-chart.png", 900, 900, .chart),
                try sample.picture("terminal-output.png", 1_200, 760, .lines),
                try sample.picture("note-editor.png", 1_280, 960, .window, .light, variant: 1),
            ]
        case .twelve:
            return try (0..<12).map { index in
                let width = index % 5 == 3 ? 1_100 : 1_440
                return try sample.picture(
                    "settings-\(index + 1).png", width, index % 5 == 3 ? 1_100 : 900,
                    index % 7 == 5 ? .chart : .window,
                    [.dark, .light, .blue, .dark, .light][index % 5], variant: index % 2)
            }
        case .wide:
            return [
                try sample.picture("compare-message-field.png", 2_500, 550, .strip),
                try sample.picture("compare-header.png", 2_500, 550, .strip, .light, variant: 1),
                try sample.picture("detail.png", 1_200, 800, .window, .blue, variant: 1),
            ]
        case .tall:
            return [
                try sample.picture("full-page.png", 780, 3_400, .page, .light),
                try sample.picture("detail-top.png", 1_200, 800, .window, .light),
                try sample.picture("detail-footer.png", 1_200, 800, .window, .light, variant: 1),
            ]
        case .mixed:
            let pictures = [
                try sample.picture("launch-time.png", 1_300, 800, .chart, .blue),
                try sample.picture("window.png", 1_440, 900, variant: 1),
            ]
            return try pictures
                + [
                    ("release-report.pdf", 1_400_000), ("launch-times.csv", 18_000),
                    ("NOTES.md", 6_000), ("LaunchTimer.swift", 4_000), ("startup.mov", 8_200_000),
                    ("typing.gif", 2_100_000), ("coverage.html", 210_000), ("logs", 0),
                ].map { try sample.file($0.0, kind: .file, bytes: $0.1) }
        case .problems:
            let size = (width: 1_200, height: 900)
            func file(_ name: String, at path: String? = nil, bytes: Int = 208_000) throws
                -> ChatSharedFile
            {
                try sample.file(
                    name, at: path, width: size.width, height: size.height, bytes: bytes)
            }
            _ = try sample.picture("toolbar.png", size.width, size.height, variant: 1)
            FileManager.default.createFile(atPath: sample.path("scan-8k.png"), contents: Data())
            let large = try FileHandle(forWritingTo: URL(filePath: sample.path("scan-8k.png")))
            try large.truncate(atOffset: 48_000_000)
            try large.close()
            _ = try sample.picture("locked.png", 10, 10)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0], ofItemAtPath: sample.path("locked.png"))
            try FileManager.default.createSymbolicLink(
                atPath: sample.path("shot-link.png"),
                withDestinationPath: sample.path("toolbar.png"))
            // Rafu answers for these three from the path alone.
            let home = NSHomeDirectory()
            return [
                try file("sketch-old.png"), try file("toolbar.png", bytes: 1),
                try file("scan-8k.png", bytes: 48_000_000), try file("locked.png"),
                try file("", at: "\(home)/Documents/Trip/holiday.png"), try file("shot-link.png"),
                try file("", at: "\(home)/.keys/card.png"),
                try file("", at: "\(home)/Library/Pictures/a.png"),
            ]
        }
    }

    private func write(
        _ image: NSBitmapImageRep, beside old: NSImage?, to name: String, theme: RafuTheme
    ) throws {
        let gap = 24.0
        let oldSize = old?.size ?? .zero
        let left = old == nil ? 0 : oldSize.width + gap
        let size = CGSize(
            width: left + image.size.width, height: max(oldSize.height, image.size.height))
        let result = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 1.5),
                pixelsHigh: Int(size.height * 1.5), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        result.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: result)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.gray.setFill()
        CGRect(origin: .zero, size: size).fill()
        old?.draw(
            in: CGRect(
                x: 0, y: size.height - oldSize.height, width: oldSize.width, height: oldSize.height)
        )
        image.draw(
            in: CGRect(
                x: left, y: size.height - image.size.height, width: image.size.width,
                height: image.size.height))
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(
            at: Self.folder, withIntermediateDirectories: true)
        try #require(result.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: name))
    }
}
