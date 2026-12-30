import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Pictures of replies with local pictures: before (only the names) at the left and
/// now at the right. Set `RAFU_REPLY_PICTURES` to a folder. Invented content only.
@Suite(
    "Pictures of pictures in replies", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_REPLY_PICTURES"] != nil))
@MainActor
struct ChatReplyPictureShots {
    private static let folder = URL(
        filePath: ProcessInfo.processInfo.environment["RAFU_REPLY_PICTURES"] ?? "/nonexistent")

    struct Shot: Sendable, CustomTestStringConvertible {
        enum Scene: Sendable { case headings, grid, group, pair, words, problems }

        let name: String
        let scene: Scene
        let theme: String
        var isNarrow = false
        var height = 900.0
        /// The open file in the panel.
        var open: Int?
        var testDescription: String { name }
    }

    nonisolated static let shots: [Shot] = [
        .init(name: "headings-indigo", scene: .headings, theme: "indigo", height: 1_640),
        .init(name: "headings-khadi", scene: .headings, theme: "khadi", height: 1_640),
        .init(
            name: "headings-narrow-indigo", scene: .headings, theme: "indigo", isNarrow: true,
            height: 1_250),
        .init(
            name: "headings-narrow-khadi", scene: .headings, theme: "khadi", isNarrow: true,
            height: 1_250),
        .init(name: "grid-and-blocks-indigo", scene: .grid, theme: "indigo"),
        .init(name: "grid-and-blocks-khadi", scene: .grid, theme: "khadi"),
        .init(name: "group-five", scene: .group, theme: "indigo"),
        .init(name: "show-pair", scene: .pair, theme: "khadi", height: 700),
        .init(name: "show-pair-compare", scene: .pair, theme: "indigo", height: 700, open: 0),
        .init(name: "tab-open", scene: .headings, theme: "indigo", open: 1),
        .init(name: "list-table-line", scene: .words, theme: "indigo", height: 1_100),
        .init(name: "problems", scene: .problems, theme: "khadi", height: 1_000),
    ]

    @Test("Each reply before and now", arguments: shots)
    func scenes(_ shot: Shot) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: shot.theme, systemScheme: .dark)
        var reply = ""
        var row: ChatRow.ID?
        let stage = try await WhatsNewChatStills.Stage(
            theme,
            agents: [
                (
                    ChatFixtures.agent(
                        "Antigravity", cli: .antigravity, program: .antigravity, status: .done),
                    nil
                )
            ],
            events: { folder in
                reply = try text(shot.scene, .init(folder: folder))
                let kinds: [ChatEvent.Kind] = [
                    .userMessage(text: "Show me the screenshots.", attachments: []),
                    .agentReply(text: reply),
                ]
                row = .event(ChatFixtures.events(kinds)[1].id)
                return kinds
            })
        defer { stage.close() }
        let name = TestDefaultsSuite.name("reply-pictures")
        defer { TestDefaultsSuite.remove(name) }
        stage.panel.sharedFolders = ChatSharedFolderList(
            defaults: try #require(UserDefaults(suiteName: name)))
        let width = shot.isNarrow ? 418.0 : 900
        try stage.mount(
            CGSize(width: shot.open == nil ? width : 1_100, height: shot.height))
        stage.panel.width = 460
        try await stage.rest(40)
        if let open = shot.open {
            let session = stage.fixture.session
            let read = ChatReadReply(
                source: reply, program: .antigravity,
                place: ChatReplyPlace(
                    root: session.rootURL?.path(percentEncoded: false),
                    places: session.sharedFilePlaces(allowed: [], conversation: nil)))
            stage.panel.openShared(
                .init(
                    shared: try #require(read.files?.shared), index: open,
                    card: stage.agents[0].id, row: try #require(row), sessionID: "fixture"))
            try await stage.rest(40)
        }
        try await stage.rest(80)
        try write(
            before: before(reply, width: width - 60, height: shot.height, theme: theme),
            now: stage.picture(), to: "reply-pictures-\(shot.name).png")
    }

    /// The reply with no pictures, as Chat drew it before. Its parser refused a time in
    /// "ms", and it had no `show` block.
    private func before(_ reply: String, width: CGFloat, height: CGFloat, theme: RafuTheme) throws
        -> NSBitmapImageRep
    {
        let read = ChatReadReply(source: reply, program: .antigravity)
        let parts = read.parts.map { part -> ChatReplyPart in
            guard case .view(let block, let source) = part else { return part }
            return switch block.kind {
            case .tests: .notAView(source: source, reason: .badTestCounts, line: 2)
            case .show: .notAView(source: source, reason: .unknownKind("show"), line: 1)
            default: part
            }
        }
        let rig = ChatViewRig(
            width: width, height: height, theme: theme,
            ChatReplyPartsView(
                parts: parts, views: .agent, agentName: "Antigravity", program: .antigravity,
                choice: { _ in .earlier }
            ).padding(20))
        return try #require(PreviewRig.draw(rig.hosting))
    }

    private func text(_ scene: Shot.Scene, _ sample: ChatSharedSample) throws -> String {
        func address(_ name: String) -> String {
            URL(filePath: sample.path(name)).absoluteString
        }
        func three() throws -> [(title: String, alt: String, name: String)] {
            _ = try sample.picture("start_page.png", 1_440, 900, .window, .blue, variant: 1)
            _ = try sample.picture("new_game.png", 1_440, 900, .window)
            _ = try sample.picture("settings.png", 1_440, 900, .window, .light)
            return [
                ("1. Start page", "Start page", "start_page.png"),
                ("2. New game", "New game dialog", "new_game.png"),
                ("3. Settings", "Settings of the board", "settings.png"),
            ]
        }
        switch scene {
        case .headings:
            return "Here are the screenshots of the browser.\n\n"
                + (try three()).map {
                    "### \($0.title)\n![\($0.alt)](\(address($0.name)))\n- **File**: [\($0.name)](\(address($0.name)))\n"
                }.joined(separator: "\n") + "\nAll three pages load with no error."
        case .grid:
            return
                "Here are the screenshots using plain absolute paths, along with the inline verification summary.\n\n"
                + (try three()).map { "![\($0.alt)](\(sample.path($0.name)))" }
                .joined(separator: "\n\n") + """


                    ```rafu
                    tests: Chess unit tests
                    9 passed | 0 failed | 0 skipped | 66.4 ms
                    ```

                    ```rafu
                    facts: Browser capture findings
                    + Start page | loads with no error
                    + New game | the dialog opens
                    ! Settings | the last line is cut off
                    ```

                    The board, the clock and the list of moves are in the pictures.
                    """
        case .group:
            _ = try three()
            _ = try sample.picture("chart.png", 900, 900, .chart)
            _ = try sample.picture("strip.png", 2_500, 550, .strip)
            return "Five pictures from one run.\n\n"
                + ["start_page.png", "chart.png", "new_game.png", "settings.png", "strip.png"]
                .map { "![Picture of \($0.dropLast(4))](\($0))" }.joined(separator: "\n")
                + "\n\nThe chart is new."
        case .pair:
            _ = try sample.picture("toolbar-before.png", 1_280, 800)
            _ = try sample.picture("toolbar-after.png", 1_280, 800, variant: 1)
            return """
                I made the toolbar smaller.

                ```rafu
                show: The toolbar
                ~ toolbar-before.png | Before
                ~ toolbar-after.png | After
                ```

                The sidebar is wider too.
                """
        case .words:
            _ = try three()
            return """
                1. The start page:
                   ![Start page](start_page.png)
                2. The dialog ![New game](new_game.png) opens from the menu.

                | Page | Picture |
                |---|---|
                | Settings | ![Settings](settings.png) |

                `![code](start_page.png)` is only text. A web picture: ![Logo](https://example.com/logo.png)
                """
        case .problems:
            _ = try sample.picture("start_page.png", 1_440, 900, .window, .blue, variant: 1)
            let home = NSHomeDirectory()
            return """
                These are the pictures.

                ![Start page](start_page.png)
                ![Gone](old.png)

                ![Trip](\(home)/Pictures/Trip/lake.png)

                ![Key card](\(home)/.keys/card.png)

                ![Another conversation](\(home)/.gemini/antigravity-cli/brain/00000000-0000-4000-8000-000000000000/page.png)
                """
        }
    }

    private func write(before: NSBitmapImageRep, now: NSBitmapImageRep, to name: String) throws {
        let gap = 24.0
        let size = CGSize(
            width: before.size.width + gap + now.size.width,
            height: max(before.size.height, now.size.height))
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
        for (image, x) in [(before, 0), (now, before.size.width + gap)] {
            image.draw(
                in: CGRect(
                    x: x, y: size.height - image.size.height, width: image.size.width,
                    height: image.size.height))
        }
        NSGraphicsContext.restoreGraphicsState()
        try FileManager.default.createDirectory(
            at: Self.folder, withIntermediateDirectories: true)
        try #require(result.representation(using: .png, properties: [:])).write(
            to: Self.folder.appending(path: name))
    }
}
