import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the name that an agent shows")
@MainActor
struct ChatShownNameTests {
    private static let long = "Show the name of the conversation in the chat"

    private static func agent(
        _ name: String, _ title: String?, cli: ConductorCLIID = .claudeCode,
        status: AgentCardStatus? = .working
    ) -> ChatAgentEntry {
        var agent = ChatFixtures.agent(
            name, cli: cli, program: AgentHookProvider(cli: cli).map(ChatProgram.init),
            status: status)
        agent.conversationTitle = title
        return agent
    }

    @Test(
        "The own name of the card wins, then the title, then the program",
        arguments: [
            ("Claude Code", "Release work", "Release work", nil),
            ("Claude Code", nil, "Claude Code", nil),
            // The card was made for another program, or it is a group of terminals.
            ("Codex", "Release work", "Release work", nil),
            ("Terminal Group 2", "Release work", "Release work", nil),
            ("Reviewer", "Release work", "Reviewer", "Release work"),
            ("Reviewer", nil, "Reviewer", nil),
            ("Release work", "Release work", "Release work", nil),
        ] as [(String, String?, String, String?)])
    func rule(name: String, title: String?, shown: String, second: String?) {
        let agent = Self.agent(name, title)
        #expect(ChatAgentText.shownName(agent) == shown)
        #expect(ChatAgentText.secondTitle(agent) == second)
        // Only the user sees the title.
        #expect(agent.name == name)
    }

    @Test("The second line starts with the program and has the title of a renamed card")
    func subtitle() {
        #expect(
            ChatAgentText.subtitle(Self.agent("Claude Code", "Release work"), settings: "Opus 5.6")
                == "Claude Code · Opus 5.6 · started by you")
        let own = Self.agent("Reviewer", Self.long)
        #expect(
            ChatAgentText.subtitle(own, settings: "Opus 5.6")
                == "Claude Code · Show the name of the conversation in th… · Opus 5.6 · started by you"
        )
        #expect(ChatAgentText.spokenName(own) == "Reviewer, \(Self.long), Claude Code")
        #expect(
            ChatAgentText.spokenName(Self.agent("Claude Code", "Release work"))
                == "Release work, Claude Code")
        #expect(ChatAgentText.spokenName(Self.agent("Codex", nil, cli: .codex)) == "Codex")
    }

    @Test("Two agents of one program are not the same, also with one title")
    func shortNames() {
        let agents = [
            Self.agent("Claude Code", Self.long), Self.agent("Claude Code", "Release work"),
            Self.agent("Claude Code", "Release work"),
            Self.agent("Codex", "Release work", cli: .codex),
            Self.agent("Antigravity", nil, cli: .antigravity),
        ]
        let names = ChatAgentText.shortNames(agents)
        #expect(
            agents.map { names[$0.id] } == [
                "Show the name of the co…", "Release work (2)", "Release work (3)",
                "Release work", "Antigravity",
            ])
    }

    @Test("With no title, each name is as before")
    func noTitles() {
        let agents = [Self.agent("Claude Code", nil), Self.agent("Claude Code", nil)]
        let names = ChatAgentText.shortNames(agents)
        #expect(agents.map { names[$0.id] } == ["Claude Code", "Claude Code"])
    }

    @Test("The title is for the screen: a message goes by the name of the card")
    func routing() {
        let first = Self.agent("Claude Code", "Release work")
        let second = Self.agent("Codex", "Fix the rail", cli: .codex)
        let agents = [first, second]
        #expect(ChatRouting.suggestions(for: "fix", agents: agents) == [second])
        #expect(ChatRouting.completing("@fix", with: second) == "@codex ")
        #expect(ChatRouting.names(in: "@release go") == ["release"])
        #expect(
            ChatRouting.route(names: ["release"], agents: agents, open: first, chosen: nil)
                == .openAgent(first))
        #expect(ChatRouting.agent(named: "Release work", in: agents) == nil)
    }

    @Test("The screen takes a new title and a new name of the card at once")
    func titled() {
        let conversation = ChatFixtureConversation()
        let model = ChatScreenModel()
        var agent = Self.agent("Claude Code", nil)
        model.updateConversations(
            agents: [agent], board: CanvasID(),
            provider: ChatFixtureConversations([agent.id: conversation]))
        #expect(ChatAgentText.shownName(model.titled([agent])[0]) == "Claude Code")
        conversation.title = "Release work"
        #expect(ChatAgentText.shownName(model.titled([agent])[0]) == "Release work")
        conversation.title = "Fix the rail"
        #expect(ChatAgentText.shownName(model.titled([agent])[0]) == "Fix the rail")
        agent = Self.agent("Reviewer", nil)
        #expect(ChatAgentText.shownName(model.titled([agent])[0]) == "Reviewer")
    }

    // MARK: Pictures

    private struct Scene {
        let name: String
        var card = "Claude Code"
        var width: CGFloat = 760
        var scale: CGFloat = 1
        var draft = ""
    }

    private static let scenes = [
        Scene(name: "wide"), Scene(name: "renamed", card: "Reviewer"),
        Scene(name: "list", draft: "@"), Scene(name: "narrow", width: 420),
        Scene(name: "large", scale: 1.31), Scene(name: "large-narrow", width: 420, scale: 1.35),
    ]

    /// Set `RAFU_CHAT_PICTURES` to a folder to keep the pictures.
    @Test("The title draws in each width, text size and theme")
    func pictures() async throws {
        var images: [String: Data] = [:]
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for scene in Self.scenes {
                for isAfter in [false, true] {
                    let name =
                        "\(scene.name)-\(isAfter ? "after" : "before")-\(theme.isDark ? "indigo" : "khadi")"
                    images[name] = try await image(
                        scene, hasTitles: isAfter, theme: theme, name: name)
                }
            }
        }
        for scene in Self.scenes {
            #expect(images["\(scene.name)-before-indigo"] != images["\(scene.name)-after-indigo"])
        }
    }

    private func image(_ scene: Scene, hasTitles: Bool, theme: RafuTheme, name: String)
        async throws -> Data
    {
        let agents = [
            Self.agent(scene.card, nil), Self.agent("Claude Code", nil, status: .doneUnread),
            Self.agent("Codex", nil, cli: .codex, status: .done),
        ]
        let titles = [Self.long, "Release work", "Fix the drag of a frame"]
        var conversations: [CanvasCardID: ChatFixtureConversation] = [:]
        for (agent, title) in zip(agents, titles) {
            let conversation = ChatFixtureConversation(
                events: ChatFixtures.events([
                    .userMessage(text: "Show the name of the chat.", attachments: []),
                    .agentReply(text: "I look at the header first."),
                ]), capabilities: .verified(for: .claudeCode),
                settings: ChatAgentSettings(
                    program: .claudeCode, model: "claude-opus-5-6", effort: "high"))
            conversation.title = hasTitles ? title : nil
            conversations[agent.id] = conversation
        }
        let model = ChatScreenModel()
        model.draft = scene.draft
        let view = NSHostingView(
            rootView: EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory(agents),
                    conversations: ChatFixtureConversations(conversations)), keptModel: model
            )
            .environment(\.rafuMotionAllowed, false)
            .rafuTypeScope(scene.scale)
            .environment(\.rafuTheme, theme))
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(x: 0, y: 0, width: scene.width, height: 400)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        defer { window.close() }
        try await until("the conversations") {
            view.layoutSubtreeIfNeeded()
            return model.conversations.count == 3
        }
        for _ in 0..<20 { await Task.yield() }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        if let folder = ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] {
            try data.write(to: URL(filePath: folder).appending(path: name + ".png"))
        }
        return data
    }

    // MARK: The board

    @Test("The replies on the board name the conversation, and find an agent by its card name")
    func replies() throws {
        let agents = [
            Self.agent("Claude Code", nil), Self.agent("Claude Code", nil),
            Self.agent("Reviewer", nil),
        ]
        var conversations: [CanvasCardID: ChatFixtureConversation] = [:]
        for (agent, title) in zip(agents, [Self.long, nil, "Release work"]) {
            let conversation = ChatFixtureConversation()
            conversation.title = title
            conversations[agent.id] = conversation
        }
        let feed = CanvasReplyFeed(
            services: .fixture(directory: ChatFixtureDirectory(agents)),
            requests: AgentRequestStore.shared)
        let shown = feed.read(
            CanvasBoardState(document: CanvasDocument(title: "Chat")), WorkspaceSession(),
            conversations
        ).agents.map(\.shown)
        #expect(shown.map(\.shownName) == ["Show the name of the co…", "Claude Code", "Reviewer"])
        #expect(shown.map(\.name) == agents.map(\.name))
    }

    @Test("The zoomed-out card and the slips draw the title", arguments: ["indigo", "khadi"])
    func boardPictures(theme: String) async throws {
        var images: [Data] = []
        for hasTitles in [false, true] {
            var look = CanvasCardAppearance(
                cards: .stateEdge, focus: .glow, unfocused: .flat, showsMessageField: true,
                showsMascot: false, replies: .flow)
            look.offersMessageField = false
            let mounted = MountedFieldBoard(
                look,
                [
                    .init(
                        name: "Claude Code", cli: .claudeCode, status: .done,
                        rect: .init(x: 0, y: 0, width: 640, height: 420)),
                    .init(
                        name: "Codex", cli: .codex, status: .working,
                        rect: .init(x: 700, y: 0, width: 640, height: 420)),
                ], theme: theme, size: CGSize(width: 900, height: 520),
                standsIn: true, motion: .calm)
            defer { mounted.close() }
            let entries = mounted.directory.entries
            defer {
                for entry in entries { ChatConversationTitles.shared.set(nil, card: entry.id) }
            }
            let titles = ["Release work", "Fix the drag of a frame"]
            for (entry, title) in zip(entries, titles) where hasTitles {
                mounted.conversations.fixture(entry.id).title = title
                ChatConversationTitles.shared.set(title, card: entry.id)
            }
            await mounted.rest()
            mounted.board.setViewport(CanvasViewport(scale: 0.4, x: 180, y: 70))
            await mounted.rest()
            let store = try #require(CanvasReplyStores.shared.existing(for: mounted.board))
            store.stop()
            var replies = CanvasReplyBoard()
            let now = Date(timeIntervalSince1970: 1_798_020_000)
            var context = CanvasReplyBoard.Context(now: now)
            context.mode = .flow
            context.draftIsEmpty = true
            for (index, entry) in entries.enumerated() {
                _ = replies.apply(
                    .replied(
                        CanvasReplyItem(
                            id: .init(sessionID: "s", line: UInt64(index)), card: entry.id,
                            date: now, text: "Done. All tests pass.", isMarkdown: true,
                            peerCount: 0, peers: [])), context)
            }
            let shown = mounted.model.titled(entries).map { entry in
                (
                    entry.id,
                    CanvasReplyAgent(
                        name: entry.name, cli: entry.cli, controllerID: entry.controllerID,
                        isWorking: false, shortName: ChatAgentText.shortName(entry))
                )
            }
            store.show(replies, agents: Dictionary(uniqueKeysWithValues: shown))
            for _ in 0..<4 { await mounted.rest() }
            // A small step of the zoom draws the cards again.
            mounted.board.refreshResources { document in
                for index in document.cards.indices { document.cards[index].rect.width += 1 }
            }
            mounted.board.setViewport(CanvasViewport(scale: 0.402, x: 180, y: 70))
            let data = try #require(
                mounted.bitmap().representation(using: .png, properties: [:]))
            images.append(data)
            if let folder = ProcessInfo.processInfo.environment["RAFU_CHAT_PICTURES"] {
                let name = "board-\(hasTitles ? "after" : "before")-\(theme).png"
                try data.write(to: URL(filePath: folder).appending(path: name))
            }
        }
        #expect(images[0] != images[1])
    }
}
