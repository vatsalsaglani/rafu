import AppKit
import RafuCore
import SwiftUI
import Testing
import WebKit

@testable import RafuApp

/// The stills of 0.1.41-beta: the real Ensemble tab with invented agents. No
/// agent program, no key, no microphone and no page from the internet.
@MainActor
enum WhatsNewChatStills {
    static let names = [
        "running-work", "voice", "tags", "panel-link", "panel-zoom", "names", "shared-grid",
        "shared-panel",
    ]

    static func draw(_ name: String, _ theme: RafuTheme) async throws -> NSBitmapImageRep {
        switch name {
        case "running-work": try await runningWork(theme)
        case "voice": try await voice(theme)
        case "tags": try await tags(theme)
        case "panel-link": try await link(theme)
        case "panel-zoom": try await zoom(theme)
        case "shared-grid": try await shared(theme, open: nil)
        case "shared-panel": try await shared(theme, open: 1)
        default: try await agentNames(theme)
        }
    }

    // MARK: The Ensemble tab

    /// The bar, the chat and the side panel, in a window that never shows.
    @MainActor
    final class Stage {
        let fixture: CanvasTerminalStartFixture
        let folder: ChatAttachmentTestFolder
        let model: ChatScreenModel
        let agents: [ChatAgentEntry]
        let services: EnsembleChatServices
        let theme: RafuTheme
        let panel: ChatPanelSelection
        private(set) var window: NSWindow!
        private let suite = TestDefaultsSuite.name("whats-new-chat")

        var board: CanvasBoardState { fixture.board }
        var view: NSView { window.contentView! }

        /// `events` is the conversation of the first agent, which is open. It gets
        /// the folder of the project.
        init(
            _ theme: RafuTheme, agents: [(agent: ChatAgentEntry, title: String?)],
            events makeEvents: (URL) throws -> [ChatEvent.Kind],
            work: [(kind: ChatEvent.Kind, seconds: Double)] = []
        ) async throws {
            self.theme = theme
            fixture = try await CanvasTerminalStartFixture(presented: false)
            try fixture.board.edit { $0.title = "Orb redesign" }
            folder = try ChatAttachmentTestFolder()
            let events = try makeEvents(fixture.scratch.url)
            self.agents = agents.map(\.agent)
            var conversations: [CanvasCardID: ChatFixtureConversation] = [:]
            for (index, (agent, title)) in agents.enumerated() {
                let conversation = ChatFixtureConversation(
                    events: index == 0 ? ChatFixtures.events(events) + Self.events(work) : [],
                    capabilities: .verified(for: .claudeCode),
                    settings: index == 0 && agent.program == .claudeCode
                        ? ChatAgentSettings(
                            program: .claudeCode, model: "claude-opus-5-6", effort: "high") : nil)
                conversation.title = title
                conversation.activities[.init(sessionID: Self.session, callID: "subagent")] =
                    ChatSubagentActivity(steps: [
                        ChatStep(callID: "1", toolName: "Edit", summary: "OrbLayout.swift")
                    ])
                conversations[agent.id] = conversation
            }
            services = .fixture(
                directory: ChatFixtureDirectory(self.agents),
                conversations: ChatFixtureConversations(conversations))
            let state = EnsembleChatViewStates.shared.state(for: fixture.board)
            model = state.screen
            panel = state.panel
            model.open(self.agents[0].id)
        }

        convenience init(
            _ theme: RafuTheme, agents: [(agent: ChatAgentEntry, title: String?)],
            events: [ChatEvent.Kind], work: [(kind: ChatEvent.Kind, seconds: Double)] = []
        ) async throws {
            try await self.init(theme, agents: agents, events: { _ in events }, work: work)
        }

        private static let session = "work"

        /// Work that began `seconds` ago, so that its row shows this time.
        private static func events(_ work: [(kind: ChatEvent.Kind, seconds: Double)])
            -> [ChatEvent]
        {
            work.enumerated().map { index, item in
                ChatEvent(
                    id: .init(sessionID: session, line: UInt64(index)), order: UInt64(100 + index),
                    timestamp: Date(timeIntervalSinceNow: -item.seconds), kind: item.kind)
            }
        }

        /// - Parameter looksActive: for a selection (`ScriptedWindow`).
        func mount(_ size: CGSize, looksActive: Bool = false) throws {
            let modes = CanvasViewModeStore(
                defaults: try #require(UserDefaults(suiteName: suite)))
            modes.set(.chat, for: board.id)
            let hosting = NSHostingView(
                rootView: EnsembleTabHost(
                    board: board, session: fixture.session, store: modes, services: services
                )
                .frame(width: size.width, height: size.height)
                .rafuTheme(theme)
                .rafuTypeScope()
                .environment(\.rafuMotionAllowed, false)
                .environment(\.colorScheme, theme.colorScheme)
                // Plain yarn, whatever this Mac has in its settings.
                .environment(\.rafuMascotYarnLook, .theme))
            hosting.frame = CGRect(origin: .zero, size: size)
            if looksActive {
                let active = ScriptedWindow(hosting)
                active.looksActive = true
                window = active
            } else {
                window = NSWindow(
                    contentRect: hosting.frame, styleMask: [.titled], backing: .buffered,
                    defer: true)
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                window.contentView = hosting
            }
            window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        }

        func rest(_ turns: Int = 40) async throws {
            for _ in 0..<turns {
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        /// Puts the caret in the message field, at the end of its text.
        func focusField() throws {
            func find(_ view: NSView) -> ChatMessageTextField? {
                (view as? ChatMessageTextField) ?? view.subviews.lazy.compactMap(find).first
            }
            let field = try #require(find(view))
            window.makeFirstResponder(field)
            let end = (field.stringValue as NSString).length
            field.editor?.setSelectedRange(NSRange(location: end, length: 0))
        }

        func picture() throws -> NSBitmapImageRep {
            try WhatsNewPictures.picture(of: view, over: theme.palette.editorBackground)
        }

        func close() {
            window?.close()
            window?.contentView = nil
            fixture.session.teardownTerminalGroups()
            folder.remove()
            TestDefaultsSuite.remove(suite)
        }
    }

    static func agent(
        _ name: String, _ cli: ConductorCLIID, _ program: ChatProgram,
        _ status: AgentCardStatus? = .done
    ) -> ChatAgentEntry {
        ChatFixtures.agent(name, cli: cli, program: program, status: status)
    }

    // MARK: The pages

    /// The turn is over, and three things still run.
    private static func runningWork(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await Stage(
            theme,
            agents: [
                (
                    agent("Claude Code", .claudeCode, .claudeCode, .background(3)),
                    "Redesign the orb"
                ),
                (agent("Codex", .codex, .codex), "Review the edge routing"),
            ],
            events: [
                .userMessage(text: "Make the ring thicker, and test it.", attachments: [])
            ],
            work: [
                (
                    .subagent(
                        ChatSubagent(
                            callID: "subagent", agentID: "a1", name: "Make the ring thicker",
                            type: "implementor", state: .working)), 252
                ),
                (
                    .backgroundTask(
                        ChatBackgroundTask(
                            callID: "command", taskID: "b1", kind: .command, name: "Run the tests",
                            command: "swift test --filter Orb")), 96
                ),
                (
                    .backgroundTask(
                        ChatBackgroundTask(
                            callID: "monitor", taskID: "b2", kind: .monitor, name: "Watch the log",
                            command: "tail -f build.log")), 48
                ),
            ])
        defer { stage.close() }
        try stage.mount(CGSize(width: 860, height: 430))
        try await stage.rest()
        return try stage.picture()
    }

    /// Rafu wrote a message, and it waits.
    private static func voice(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await Stage(
            theme,
            agents: [
                (agent("Claude Code", .claudeCode, .claudeCode), "Fix the parser test"),
                (agent("Codex", .codex, .codex), "Review the edge routing"),
            ],
            events: [
                .userMessage(text: "Why does the parser test fail?", attachments: []),
                .agentReply(
                    text: "It fails on an empty input. I can correct it when you tell me to."),
            ])
        defer { stage.close() }
        let rig = VoiceFieldRig()
        stage.services.voice = rig.voice
        try stage.mount(CGSize(width: 860, height: 430))
        try await stage.rest(10)
        rig.voice.talk(on: stage.board, in: stage.fixture.session)
        try await until("open") { rig.voice.blobState == .listeningLatched }
        _ = stage.model.write(
            .init(
                text:
                    "Fix the failing parser test. Then run the full suite again and tell me which tests still fail.",
                mode: .replace, position: 1, card: stage.agents[0].id, choices: [], turn: 1,
                isVisible: true))
        try await rig.say("It is in the field. Say send it.")
        try await stage.rest()
        let picture = try stage.picture()
        await rig.voice.close()
        return picture
    }

    private static func tags(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await Stage(
            theme,
            agents: [
                (agent("Claude Code", .claudeCode, .claudeCode), "Redesign the orb"),
                (agent("Codex", .codex, .codex), "Review the edge routing"),
            ],
            events: [
                .agentReply(text: "The three states are ready. Which badge do you want to keep?")
            ])
        defer { stage.close() }
        try stage.mount(CGSize(width: 860, height: 430))
        try await stage.rest(10)
        let urls = try ChatTagPictures().pictures(in: stage.folder)
        await stage.model.addFiles(urls).value
        stage.model.draft =
            "The badge in [Image 3] is not clear. Make it like [Image 1], and keep the row of [Image 2]."
        try stage.focusField()
        try await stage.rest()
        return try stage.picture()
    }

    private static func agentNames(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await Stage(
            theme,
            agents: [
                (agent("Claude Code", .claudeCode, .claudeCode, .working), "Redesign the orb"),
                (agent("Claude Code", .claudeCode, .claudeCode, .doneUnread), "Release notes"),
                (agent("Codex", .codex, .codex), "Fix the drag of a frame"),
                (agent("Reviewer", .codex, .codex), "Read the edge routing"),
                (agent("Antigravity", .antigravity, .antigravity), "Sketch the empty state"),
            ],
            events: [
                .userMessage(text: "Keep the orb calm in all three states.", attachments: []),
                .agentReply(text: "The ring is now 1.5 pt wide, and the label does not move."),
            ])
        defer { stage.close() }
        try stage.mount(CGSize(width: 860, height: 430))
        try await stage.rest(10)
        stage.model.draft = "@"
        try stage.focusField()
        try await stage.rest()
        return try stage.picture()
    }

    private static func zoom(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await panelStage(
            theme, question: "How does a hook event get to the orb?",
            reply:
                "It goes through the event helper to agent tracking. The diagram beside the chat shows the three places that read it."
        )
        defer { stage.close() }
        let source = """
            flowchart LR
              A[Agent program] --> B[Event helper]
              B --> C[Agent tracking]
              C --> D[Status bar orb]
              C --> E[Live Activity]
              C --> F[Card on the board]
            """
        let id = try stage.board.add(title: "Path of an event", content: .mermaid(source: source))
        stage.panel.item = .card(id)
        try stage.mount(CGSize(width: 1_000, height: 500))
        stage.panel.width = 560
        let state = EnsembleChatViewStates.shared.state(for: stage.board).frames.state(for: id)
        try await until("the diagram") {
            stage.view.layoutSubtreeIfNeeded()
            return state.extent != nil && state.visibleSize.width > 0
        }
        try await stage.rest()
        // As a pinch near the right edge.
        state.zoom(
            toScale: 1.1, from: state.viewport,
            anchor: CGPoint(x: state.visibleSize.width - 8, y: state.visibleSize.height / 2))
        // The part in view is drawn again when the view rests.
        try await stage.rest(80)
        return try stage.picture()
    }

    /// Three pictures that an agent shared, and one of them beside the chat.
    private static func shared(_ theme: RafuTheme, open: Int?) async throws -> NSBitmapImageRep {
        var files: ChatSharedFiles?
        var row: ChatRow.ID?
        let stage = try await Stage(
            theme,
            agents: [
                (agent("Claude Code", .claudeCode, .claudeCode), "Redesign the orb"),
                (agent("Codex", .codex, .codex), "Review the edge routing"),
            ],
            events: { folder in
                let sample = ChatSharedSample(folder: folder)
                let shared = ChatSharedFiles(
                    callID: "share", caption: nil,
                    files: [
                        try sample.picture("start.png", 1_440, 900, .window, .blue, variant: 1),
                        try sample.picture("speed.png", 900, 900, .chart),
                        try sample.picture("light.png", 1_440, 900, .window, .light),
                    ])
                files = shared
                let kinds: [ChatEvent.Kind] = [
                    .userMessage(text: "Show me what changed.", attachments: []),
                    .sharedFiles(shared),
                ]
                row = .event(ChatFixtures.events(kinds)[1].id)
                return kinds
            })
        defer { stage.close() }
        try stage.mount(
            open == nil ? CGSize(width: 860, height: 430) : CGSize(width: 1_000, height: 500))
        stage.panel.width = 440
        try await stage.rest(20)
        if let open {
            stage.panel.openShared(
                .init(
                    shared: try #require(files), index: open, card: stage.agents[0].id,
                    row: try #require(row), sessionID: "fixture"))
        }
        try await stage.rest(60)
        return try stage.picture()
    }

    private static func link(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let stage = try await panelStage(
            theme, question: "How long can the orb move?",
            reply:
                "Keep it under 200 ms. The [motion guide](https://docs.example.com/motion) says why, and it has the three curves."
        )
        defer { stage.close() }
        let destination = try CanvasWebDestination(typed: "https://docs.example.com/motion")
        let id = try stage.board.add(
            title: destination.siteLabel, content: .web(destination: destination))
        stage.panel.item = .card(id)
        try stage.mount(CGSize(width: 1_000, height: 500))
        stage.panel.width = 520
        try await stage.rest(20)
        let card = try #require(stage.board.cards.first { $0.id == id })
        let web = try #require(
            stage.fixture.session.canvasResources[stage.board.id]?.web(for: card))
        web.open(destination)
        // The page is a text of this file: the request for the address stops.
        let page = try #require(web.webView)
        page.stopLoading()
        page.loadHTMLString(guide(theme), baseURL: destination.url)
        try await until("the page") { !web.isLoading && web.pageTitle != nil }
        try await stage.rest()
        let look = try await page.takeSnapshot(configuration: nil)
        // `cacheDisplay` leaves a web view empty.
        let picture = try stage.picture()
        let place = page.convert(page.bounds, to: stage.view)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        look.draw(
            in: CGRect(
                x: place.minX,
                y: stage.view.isFlipped ? stage.view.bounds.height - place.maxY : place.minY,
                width: place.width, height: place.height))
        return picture
    }

    private static func panelStage(
        _ theme: RafuTheme, question: String, reply: String
    ) async throws -> Stage {
        try await Stage(
            theme,
            agents: [
                (agent("Claude Code", .claudeCode, .claudeCode), "Redesign the orb"),
                (agent("Codex", .codex, .codex), "Review the edge routing"),
            ],
            events: [
                .userMessage(text: question, attachments: []),
                .agentReply(text: reply),
            ])
    }

    /// An invented page.
    private static func guide(_ theme: RafuTheme) -> String {
        let dark = theme.isDark
        return """
            <!doctype html><title>Motion guide</title><style>
            body{margin:0;padding:26px 30px;font:14px/1.55 -apple-system;
            background:\(dark ? "#14161c" : "#ffffff");color:\(dark ? "#c9cedb" : "#3c4048")}
            h1{font:600 25px/1.2 ui-serif,Georgia;margin:0 0 8px;color:\(dark ? "#f2f4f9" : "#16181d")}
            .row{display:flex;gap:12px;margin:18px 0}.row div{flex:1;border-radius:10px;padding:12px;
            background:\(dark ? "#1f2330" : "#f1f3f7");font-size:12px}
            svg{display:block;width:100%;margin-bottom:8px}
            </style><h1>Motion guide</h1><p>Short motion helps you see what changed. Long motion makes
            you wait. Stay under 200 ms, and let each thing come to rest.</p><div class=row>
            \([("Enter", "M2 38 C 8 6 20 2 58 2"), ("Move", "M2 38 C 24 38 20 2 58 2"),
               ("Leave", "M2 38 C 40 36 52 20 58 2")].map {
                "<div><svg viewBox='0 0 60 40'><path d='\($0.1)' fill=none stroke='#6f8cf0' stroke-width=2.5 stroke-linecap=round /></svg>\($0.0)</div>"
            }.joined())</div><p>With Reduce Motion, show the end at once.</p>
            """
    }
}
