import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The stills of 0.1.42-beta: the real Ensemble tab and the real Voice page, with
/// invented agents, files and sounds. Nothing plays and nothing downloads.
@MainActor
enum WhatsNewReplyStills {
    static let names = [
        "voice-engine", "voice-natural", "quote-select", "quote-comment", "sounds", "video",
        "file-code", "file-table", "view-broken", "view-mended",
    ]

    private typealias Stage = WhatsNewChatStills.Stage
    private static let chat = CGSize(width: 860, height: 430)
    private static let chatAndPanel = CGSize(width: 1_000, height: 500)

    static func draw(_ name: String, _ theme: RafuTheme) async throws -> NSBitmapImageRep {
        switch name {
        case "voice-engine":
            try await voicePage(theme, part: CGRect(x: 175, y: 0, width: 725, height: 360))
        case "voice-natural":
            try await voicePage(theme, part: CGRect(x: 175, y: 990, width: 725, height: 290))
        case "quote-select": try await quote(theme, isComment: false)
        case "quote-comment": try await quote(theme, isComment: true)
        case "sounds": try await sounds(theme)
        case "video": try await video(theme)
        case "file-code": try await file(theme, "Sources/LaunchTimer.swift", line: 42)
        case "file-table": try await file(theme, "data/launch-times.csv", line: nil)
        case "view-broken": try await view(theme, isMended: false)
        default: try await view(theme, isMended: true)
        }
    }

    private static func agents(
        _ title: String,
        _ first: ChatAgentEntry = WhatsNewChatStills.agent("Claude Code", .claudeCode, .claudeCode)
    ) -> [(agent: ChatAgentEntry, title: String?)] {
        [
            (first, title),
            (WhatsNewChatStills.agent("Codex", .codex, .codex), "Review the edge routing"),
        ]
    }

    // MARK: The voice on this Mac

    /// - Parameter part: of the whole page, with the origin at the top left.
    private static func voicePage(
        _ theme: RafuTheme, part: CGRect
    ) async throws -> NSBitmapImageRep {
        let suite = TestDefaultsSuite.name("whats-new-voice")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(VoiceEngineKind.local.rawValue, forKey: VoicePreferences.engineKey)
        defaults.set("supertonic3:F1", forKey: VoicePreferences.localVoiceIDKey)
        defaults.set(true, forKey: VoicePreferences.localBargeInKey)
        let system = await VoiceAndMeetingsPictures.installedOnThisMac()
        let page = SettingsWindowFrame(window: SettingsWindowModel(pane: .voice)) { _ in
            VoiceSettingsPage(system: system)
        }
        .environment(\.readsThemeFolder, false)
        .defaultAppStorage(defaults)
        let picture = try await WhatsNewPictures.draw(
            page, size: CGSize(width: 900, height: 1_400), theme: theme)
        await system.naturalVoice.remove()
        let scale = CGAffineTransform(scaleX: 2, y: 2)
        let image = try #require(picture.cgImage?.cropping(to: part.applying(scale)))
        let result = NSBitmapImageRep(cgImage: image)
        result.size = part.size
        return result
    }

    // MARK: Quotes

    private static func quote(
        _ theme: RafuTheme, isComment: Bool
    ) async throws -> NSBitmapImageRep {
        let change = """
            The loom now reads the **warp plan** first, so a wrong thread count stops the run early.

            ```swift
            let count = reed.dents * reed.perDent
            guard plan.threads == count else { throw LoomError.count }
            ```
            """
        // The buttons open above the selected text, and the card below it.
        let reply =
            isComment
            ? change + "\n\nOld plans have no reed entry.\n\nFor them, the loom uses the last run."
            : "The check is ready.\n\n" + change
        let stage = try await Stage(
            theme, agents: agents("Check the warp plan"),
            events: [.agentReply(text: reply)])
        defer { stage.close() }
        try stage.mount(chat, looksActive: true)
        try await stage.rest(20)
        let text = try #require(ChatReplyTextRig.textViews(in: stage.view).last)
        func select(_ start: String, to end: String) async throws {
            stage.window.makeFirstResponder(text)
            let words = text.string as NSString
            let first = words.range(of: start)
            let last = words.range(of: end)
            try #require(first.length > 0 && last.length > 0)
            text.setSelectedRange(NSUnionRange(first, last))
            try await stage.rest(8)
        }
        if isComment {
            try await select("a wrong thread count", to: "the run early.")
            stage.model.perform(.comment)
            stage.model.putComment("Say which reed is wrong, too.")
            try await stage.rest(8)
            stage.model.openComment(of: 1)
        } else {
            try await select("so a wrong thread", to: "LoomError.count }")
        }
        try await stage.rest()
        return try stage.picture()
    }

    // MARK: Sounds and a video

    private static func sounds(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let takes = [
            ("bell", "Glass bell", 4.0), ("knock", "Wooden knock", 3), ("chime", "Soft chime", 6),
            ("tap", "Thimble tap", 2),
        ]
        var root = ""
        let stage = try await Stage(
            theme, agents: agents("A sound for a finished task"),
            events: { folder in
                root = folder.path(percentEncoded: false)
                if !root.hasSuffix("/") { root += "/" }
                var rows: [String] = []
                for (index, (name, caption, seconds)) in takes.enumerated() {
                    try ChatMediaFixtures.wav(seconds: seconds) { part in
                        let fade = pow(1 - part, 1.2)
                        let beat = abs(sin(part * seconds * (2.4 + Double(index))))
                        return fade * (0.25 + 0.75 * beat)
                    }.write(to: URL(filePath: root + name + ".wav"))
                    rows.append("\(root)\(name).wav | \(caption)")
                }
                return [
                    .agentReply(
                        text:
                            "Here are four. Tell me the number that you want.\n\n```rafu\nshow: A sound for a finished task\n\(rows.joined(separator: "\n"))\n```"
                    )
                ]
            })
        defer { stage.close() }
        let player = ChatMediaSilentPlayer()
        stage.panel.media = player.playback
        try stage.mount(chat)
        try await stage.rest()
        let row = try #require(stage.model.conversations[stage.agents[0].id]?.events.first)
        let key = ChatMediaKey(
            window: stage.panel.windowID, sessionID: "fixture", place: .row(.event(row.id)),
            path: root + "chime.wav")
        let request = ChatSharedFileRequest(
            file: try #require(ChatSharedFile(path: key.path, kind: .file, caption: nil)),
            places: stage.fixture.session.sharedFilePlaces(allowed: []), isGranted: true)
        ChatMediaRowAction.toggle(request, key: key, playback: player.playback)
        try await until("the sound") { player.playback.current != nil }
        player.playback.seek(2.4)
        try await stage.rest(80)
        return try stage.picture()
    }

    private static func video(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let tour = try await ChatMediaFixtures.mp4(
            width: 1_280, height: 720, seconds: 24, frames: 12, draw: ChatMediaListPictures.tour)
        var file: ChatSharedFile?
        let stage = try await Stage(
            theme, agents: agents("The new layout"),
            events: { folder in
                let url = folder.appending(path: "board-tour.mp4")
                try tour.write(to: url)
                let path = url.path(percentEncoded: false)
                file = ChatSharedFile(path: path, kind: .file, caption: "The tour of the board")
                return [
                    .userMessage(text: "Show me the new layout in motion.", attachments: []),
                    .agentReply(
                        text:
                            "I recorded the board with six agents.\n\n```rafu\nshow: The new layout\n\(path) | The tour of the board\n```"
                    ),
                ]
            })
        defer { stage.close() }
        stage.panel.media = ChatMediaSilentPlayer().playback
        try stage.mount(chatAndPanel)
        stage.panel.width = 520
        try await stage.rest(20)
        let row = try #require(stage.model.conversations[stage.agents[0].id]?.events.last)
        stage.panel.openShared(
            .init(
                shared: ChatSharedFiles(
                    callID: nil, caption: nil, files: [try #require(file)]),
                index: 0, card: stage.agents[0].id, row: .event(row.id), sessionID: "fixture"))
        try await stage.rest(100)
        return try stage.picture()
    }

    // MARK: Files

    private static func file(
        _ theme: RafuTheme, _ name: String, line: Int?
    ) async throws -> NSBitmapImageRep {
        var root = URL(filePath: "/")
        let stage = try await Stage(
            theme, agents: agents("Launch time"),
            events: { folder in
                root = folder
                try ChatFilePreviewPictures.write(to: folder)
                return [
                    .userMessage(text: "How do you measure the launch?", attachments: []),
                    .agentReply(
                        text:
                            "The time of a run is at [LaunchTimer.swift:42](Sources/LaunchTimer.swift:42).\n\nAll runs are in [launch-times.csv](data/launch-times.csv)."
                    ),
                ]
            })
        defer { stage.close() }
        try stage.mount(chatAndPanel)
        try await stage.rest(20)
        stage.panel.openFile(
            try #require(
                ChatOpenFile(
                    path: root.appending(path: name).path(percentEncoded: false), line: line,
                    sessionID: "s")))
        // The panel takes the kept width when it opens.
        try await stage.rest(10)
        stage.panel.width = 540
        try await stage.rest(120)
        return try stage.picture()
    }

    // MARK: A view that an agent corrects

    private static func view(_ theme: RafuTheme, isMended: Bool) async throws -> NSBitmapImageRep {
        let good = """
            ```rafu
            steps: Plan of a small garden
            + Dig the ground | 2 h
            > Plant the seeds | 1 h
            - Water the bed
            ```
            """
        let broken = ChatEvent.Kind.agentReply(
            text: "The garden needs three steps.\n\n" + good.replacing("steps:", with: "todo:"))
        let events = ChatFixtures.events(
            [broken] + (isMended ? [.viewCheck(blocks: [1]), .agentReply(text: good)] : []))
        let stage = try await Stage(
            theme,
            agents: agents(
                "Plan my garden",
                WhatsNewChatStills.agent("Antigravity", .antigravity, .antigravity)),
            events: ChatViewCorrection.applied(to: events).map(\.kind))
        defer { stage.close() }
        try stage.mount(chat)
        try await stage.rest(60)
        return try stage.picture()
    }
}
