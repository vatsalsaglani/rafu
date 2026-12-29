import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_REPLY_PICS=<folder>` draws the real board view with
/// the replies of the prototype (`docs/plans/look-and-feel/replies/index.html`).
/// Each agent and each reply is a sample; no terminal and no program starts. The
/// blur is not in a picture, because nothing is behind a view that draws alone.
@Suite("Pictures of the replies", .serialized)
@MainActor
struct CanvasReplyPictureTests {
    nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_REPLY_PICS"]
    nonisolated static let themes = ["indigo", "khadi"]

    enum Agent: Int { case claude, codex, agy, grok, docs, tests }

    private struct Lines: View {
        let lines: [String]
        var body: some View {
            Text(lines.joined(separator: "\n"))
                .font(.system(size: 12, design: .monospaced)).lineSpacing(4.5)
                .fixedSize()
                .padding(CanvasCardMetrics.terminalInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private static let agents: [MountedFieldBoard.Agent] = [
        .init(
            name: "Claude Code", cli: .claudeCode, status: .done,
            rect: .init(x: 40, y: 40, width: 440, height: 290), settings: "Sonnet 5.6 · Medium",
            content: AnyView(
                Lines(lines: [
                    "● Read AgentRoster.swift (212 lines)", "● Update(AgentRoster.swift)",
                    "  ⎿ +4 −38", "", "✻ Cogitated for 4s", "", "❯",
                ]))),
        .init(
            name: "Codex", cli: .codex, status: .done,
            rect: .init(x: 560, y: 40, width: 380, height: 290), settings: "gpt-6.3-astra · High",
            content: AnyView(
                Lines(lines: [
                    "› draw the tile set", "", "• Ran git diff --stat",
                    "  └ 3 files changed, 41 insertions(+)", "", "• Understood.", "",
                    "Worked for 6s",
                ]))),
        .init(
            name: "Antigravity", cli: .antigravity, status: .done,
            rect: .init(x: 1020, y: 40, width: 340, height: 290),
            settings: "gemini-4-neon · Medium",
            content: AnyView(
                Lines(lines: [
                    "● Called 4 tools", "● Ran the board check", "",
                    "PONG. The board is ready.", "", ">",
                ]))),
        .init(
            name: "Grok Build", cli: .grokBuild, status: .inactive,
            rect: .init(x: 340, y: 392, width: 720, height: 230), settings: "grok-code",
            content: AnyView(
                Lines(lines: [
                    "> fix the edge routing", "", "◆ Reading EdgeLayer.swift (698 lines)",
                    "◆ The route makes one curve for each link and",
                    "  draws the arrow at the port of the card.",
                    "✓ Update(EdgeLayer.swift)  +12 −3", "● Ran the focused tests: 18 passed", "",
                    ">",
                ]))),
    ]

    static let short = "Done. The four old agent rows are gone and all tests pass."
    static let tiles = "Understood. I start the Mahjong tiles now."
    static let pong = "PONG. The chess board is ready."
    static let middle =
        "The roster is clean. I changed 3 files and added 2 tests. Do you want a summary of each file?"
    static let long = """
        The other agents are removed. This is what changed.

        - The Cursor row and its adapter are deleted
        - The setup check is in one file now
        - 14 tests are updated

        | Agent | PING | PONG |
        |---|---|---|
        | Codex | Sent | Received |
        | Antigravity | Sent | Received |
        | Grok Build | Sent | Not yet |

        ```
        swift test --filter AgentRoster
        ✔ 41 tests passed (2.3 s)
        ```

        One question is open: do you want the old settings key to be moved to the new name, or deleted?

        I will tell you when Grok Build replies.
        """

    /// One board of the prototype, with the replies that a test puts there.
    @MainActor
    final class Scene {
        let mounted: MountedFieldBoard
        let store: CanvasReplyStore
        var board = CanvasReplyBoard()
        var context = CanvasReplyBoard.Context(now: Date(timeIntervalSince1970: 1_798_020_000))
        private var line: UInt64 = 0

        init(
            _ theme: String, _ replies: AppearanceBoardReplies = .flow,
            size: CGSize = CGSize(width: 1440, height: 815), hidesField: Bool = false,
            motion: RafuMotionLevel = .calm, glass: CanvasReplyGlass.Form = .material,
            contrast: Bool = false, text: CGFloat = 1, draft: String = "", target: Agent = .claude,
            extra: [MountedFieldBoard.Agent] = []
        ) async throws {
            var look = CanvasCardAppearance(
                cards: .stateEdge, focus: .glow, unfocused: .flat,
                showsMessageField: !hidesField, showsMascot: !hidesField, replies: replies)
            look.offersMessageField = hidesField
            mounted = MountedFieldBoard(
                look, CanvasReplyPictureTests.agents + extra, theme: theme, size: size,
                standsIn: true,
                motion: motion
            ) { view in
                AnyView(
                    view.environment(\.canvasReplyGlass, glass)
                        .environment(\._colorSchemeContrast, contrast ? .increased : .standard)
                        .rafuTypeScope(text))
            }
            for card in mounted.board.cards.prefix(1) {
                mounted.conversations.fixture(card.id).settings = ChatAgentSettings(
                    program: .claudeCode, model: "sonnet", effort: "medium")
            }
            await mounted.rest()
            let scale = min(1, (size.width - 50) / 1320, (size.height - 240) / 570)
            mounted.board.setViewport(
                CanvasViewport(
                    scale: scale, x: (size.width - 1320 * scale) / 2 - 40 * scale, y: 14))
            let card = mounted.board.cards[target.rawValue].id
            mounted.model.open(card)
            mounted.field.address(card)
            mounted.model.draft = draft
            store = try #require(CanvasReplyStores.shared.existing(for: mounted.board))
            store.stop()
            context.mode = replies.mode ?? .flow
            context.draftIsEmpty = draft.isEmpty
            await mounted.rest()
        }

        func id(_ agent: Agent, _ kind: CanvasReplyGroup.Kind = .reply) -> CanvasReplyGroup.ID {
            .init(card: mounted.board.cards[agent.rawValue].id, kind: kind)
        }

        func send(_ event: CanvasReplyBoard.Event) { _ = board.apply(event, context) }

        func say(
            _ agent: Agent, _ text: String, after: TimeInterval = 0, peers: [CanvasReplyPeer] = [],
            parts: [ChatReplyPart] = []
        ) {
            context.now += after
            line += 1
            send(
                .replied(
                    CanvasReplyItem(
                        id: .init(sessionID: "s", line: line), card: id(agent).card,
                        date: context.now, text: text, isMarkdown: true, parts: parts,
                        peerCount: peers.count,
                        peers: peers)))
        }

        func tell(_ from: Agent, _ to: Agent, _ text: String) {
            send(
                .message(
                    CanvasReplyMessage(
                        id: UUID(), from: id(from).card, to: id(to).card, date: context.now,
                        text: text)))
        }

        func show() async {
            store.show(board, agents: agents)
            await mounted.rest()
        }

        var agents: [CanvasCardID: CanvasReplyAgent] {
            Dictionary(
                uniqueKeysWithValues: mounted.directory.entries.map {
                    (
                        $0.id,
                        CanvasReplyAgent(
                            name: $0.name, cli: $0.cli, controllerID: $0.controllerID,
                            isWorking: false)
                    )
                })
        }

        func save(_ name: String) throws {
            let folder = URL(filePath: try #require(CanvasReplyPictureTests.folder))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try #require(mounted.bitmap().representation(using: .png, properties: [:]))
            try data.write(to: folder.appending(path: "\(name).png"))
        }

        private var asked: [UUID] = []

        func ask(_ agent: Agent, _ request: CanvasAgentRequest) {
            guard let controller = mounted.directory.entries[agent.rawValue].controllerID else {
                return
            }
            asked.append(controller)
            _ = AgentRequestStore.shared.open(request, controllerID: controller)
            send(
                .requests([
                    id(agent).card: .init(
                        key: request.key, title: CompanionRequestPresentation.title(for: request))
                ]))
            context.now += CanvasReplyBoard.requestWait
            send(.refresh)
        }

        func closeRequests() {
            for controller in asked { AgentRequestStore.shared.clear(controllerID: controller) }
        }

        func close() {
            closeRequests()
            mounted.close()
        }
    }

    private func picture(_ name: String, _ scene: Scene, _ work: (Scene) -> Void) async throws {
        defer { scene.close() }
        work(scene)
        await scene.show()
        try scene.save(name)
    }

    @Test("Flow", .enabled(if: folder != nil), arguments: themes)
    func flow(_ theme: String) async throws {
        try await picture("D-1-\(theme)", try await Scene(theme)) { $0.say(.claude, Self.short) }
        try await picture("D-1b-\(theme)", try await Scene(theme)) { $0.say(.claude, Self.long) }
        try await picture("D-1b-\(theme)-solid", try await Scene(theme, glass: .solid)) {
            $0.say(.claude, Self.long)
        }
        func three(_ scene: Scene) {
            scene.say(.codex, Self.tiles)
            scene.say(.agy, Self.pong)
            scene.say(.claude, Self.long)
        }
        try await picture("D-2-\(theme)", try await Scene(theme)) { three($0) }
        try await picture("D-2-\(theme)-xl", try await Scene(theme, text: 1.35)) { three($0) }
        try await picture("D-2-\(theme)-ic", try await Scene(theme, contrast: true)) { three($0) }
        try await picture(
            "D-2-\(theme)-small",
            try await Scene(theme, size: CGSize(width: 900, height: 515))
        ) { three($0) }
        try await picture(
            "D-3-\(theme)",
            try await Scene(theme, draft: "Next, check the Khadi colours of the status pill")
        ) {
            $0.say(.claude, "Step 1 of 3 is done: the roster is clean.")
            $0.say(.claude, "Step 2 is done: the menu has no old row.")
            $0.say(.claude, "All three steps are done. 41 tests pass.")
        }
        try await picture("D-6d-\(theme)", try await Scene(theme, hidesField: true)) {
            $0.say(.claude, Self.short)
            $0.say(.codex, Self.tiles)
        }
        try await picture("D-7-\(theme)", try await Scene(theme)) { away($0) }
    }

    @Test("A rich view in a reply is one line", .enabled(if: folder != nil), arguments: themes)
    func richView(_ theme: String) async throws {
        let reply =
            "Two tests failed, so I did not sign the app.\n\n```rafu\nview: Release 0.1.41-beta\nk7m2q-9xdp4\n```\n\nTell me if I must correct them now."
        let parts = ChatReadReply(source: reply, program: .claudeCode).drawnParts
        for (name, width) in [("wide", 900.0), ("420", 420)] {
            try await picture(
                "rich-view-board-line-\(name)-\(theme)",
                try await Scene(theme, size: CGSize(width: width, height: 515))
            ) { $0.say(.claude, parts.plainText, parts: parts) }
        }
    }

    private func away(_ scene: Scene) {
        scene.send(.presence(false))
        scene.say(.claude, "Step 1 of 3 is done: the roster is clean.")
        scene.say(.codex, Self.tiles, after: 60)
        scene.say(.claude, "Step 2 is done: the menu has no old row.", after: 120)
        scene.say(.agy, Self.pong, after: 120)
        scene.say(.codex, "The tiles are drawn. 3 files changed.", after: 180)
        scene.say(.claude, "All three steps are done. 41 tests pass.", after: 120)
        scene.context.now += 120
        scene.send(.presence(true))
    }

    @Test("Questions, notices and problems", .enabled(if: folder != nil), arguments: themes)
    func requests(_ theme: String) async throws {
        let command = CanvasAgentRequest(
            kind: .command, command: "swift test --filter EdgeRouting", cwd: "/Users/me/rafu")
        for (name, form) in [("D", AppearanceBoardReplies.flow), ("C", .slips)] {
            try await picture("\(name)-5-\(theme)", try await Scene(theme, form)) {
                $0.say(.claude, Self.middle)
                $0.ask(.codex, command)
            }
        }
        try await picture("D-5-\(theme)-ic", try await Scene(theme, contrast: true)) {
            $0.say(.claude, Self.middle)
            $0.ask(.codex, command)
        }
        try await picture(
            "D-5-\(theme)-xl", try await Scene(theme, text: 1.35)
        ) {
            $0.say(.claude, Self.middle)
            $0.ask(.codex, command)
        }
        try await picture("D-long-\(theme)", try await Scene(theme)) {
            $0.ask(
                .codex,
                CanvasAgentRequest(
                    kind: .command, command: String(repeating: "swift test ", count: 20)))
        }
        try await picture("D-link-\(theme)", try await Scene(theme)) {
            $0.say(.codex, Self.tiles)
            $0.ask(.claude, CanvasLinkQuestion.request())
        }
        try await picture(
            "D-8-\(theme)", try await Scene(theme, draft: "Check the link test", target: .grok)
        ) {
            $0.send(
                .problem(
                    .init(
                        id: UUID(),
                        reason:
                            "Rafu does not know this Grok screen, so it cannot type the message. Your text is back in the field.",
                        time: "3:30 PM"), $0.id(.grok).card))
        }
    }

    @Test("The messages between agents", .enabled(if: folder != nil), arguments: themes)
    func peers(_ theme: String) async throws {
        let scene = try await Scene(theme)
        defer { scene.close() }
        func peer(_ direction: ChatPeerMessage.Direction, _ text: String) -> CanvasReplyPeer {
            CanvasReplyPeer(
                ChatPeerMessage(
                    direction: direction, peerName: "Codex", text: text, state: .delivered,
                    form: .bridgeLog))
        }
        scene.say(
            .claude,
            "Codex confirms that the edge test passes on `main`, so I did not change it.",
            peers: [
                peer(.sent, "Does the edge test still fail on main?"),
                peer(.received, "No. It passes since commit a6506944."),
            ])
        await scene.show()
        try scene.save("D-4-\(theme)")
        await scene.mounted.listen()
        #expect(scene.mounted.pressControl("2 messages with Codex"))
        await scene.mounted.rest()
        try scene.save("D-4-\(theme)-open")
    }

    /// Each scene has a picture with no message between agents, which is what the
    /// board showed before, and one with them.
    @Test(
        "The slips of agents that write to each other", .enabled(if: folder != nil),
        arguments: themes)
    func pairs(_ theme: String) async throws {
        typealias Work = (Scene) -> Void
        let pongs: Work = {
            $0.tell(.claude, .codex, "PING. Answer with PONG, please.")
            $0.tell(.claude, .agy, "PING. Answer with PONG, please.")
            $0.tell(.claude, .grok, "PING. Answer with PONG, please.")
            $0.tell(.codex, .claude, "PONG. I am ready for the next task.")
        }
        let review: Work = {
            $0.tell(.claude, .codex, "Does the edge test still fail on main?")
            $0.tell(.codex, .claude, "No. It passes since commit a6506944.")
        }
        let two: Work = {
            review($0)
            $0.tell(.agy, .grok, "Take the second half of the files, from CanvasEdge on.")
        }
        let opened: Work = {
            two($0)
            $0.tell(
                .claude, .codex,
                "Good. Then I leave the test as it is, and I look only at the arrow at the port of the card."
            )
            $0.send(.toggle(CanvasReplyPairs.id($0.id(.claude).card, $0.id(.codex).card)))
        }
        let none: Work = { _ in }
        let middle: Work = { $0.say(.claude, Self.middle) }
        let scenes: [(String, AppearanceBoardReplies, before: Work, after: Work)] = [
            ("replay", .flow, none, pongs),
            ("two", .flow, none, two),
            (
                "reply", .flow, middle,
                {
                    middle($0)
                    review($0)
                }
            ),
            ("open", .flow, none, opened),
            (
                "slips", .slips, middle,
                {
                    middle($0)
                    two($0)
                }
            ),
        ]
        for scene in scenes {
            try await picture(
                "P-\(scene.0)-\(theme)-before", try await Scene(theme, scene.1), scene.before)
            try await picture(
                "P-\(scene.0)-\(theme)-after", try await Scene(theme, scene.1), scene.after)
        }
        try await picture("P-xl-\(theme)", try await Scene(theme, text: 1.35)) {
            middle($0)
            opened($0)
        }
        try await picture("P-ic-\(theme)", try await Scene(theme, contrast: true)) {
            middle($0)
            two($0)
        }
        try await picture("P-closed-\(theme)", try await Scene(theme)) {
            $0.ask(.codex, CanvasAgentRequest(kind: .command, command: "swift test"))
            $0.send(.requests([:]))
            $0.closeRequests()
        }
    }

    @Test("The folded agents", .enabled(if: folder != nil), arguments: themes)
    func folded(_ theme: String) async throws {
        let extra = [("Docs", ConductorCLIID.claudeCode), ("Edge tests", .codex)].map { name, cli in
            MountedFieldBoard.Agent(
                name: name, cli: cli, status: .done,
                rect: .init(x: 4_000, y: 40, width: 340, height: 290))
        }
        for isOpen in [false, true] {
            try await picture(
                "D-more-\(theme)\(isOpen ? "-open" : "")", try await Scene(theme, extra: extra)
            ) {
                $0.say(.grok, "The edge routing is correct now.")
                $0.say(.docs, "The guide has the new keys.")
                $0.say(.tests, "18 tests pass.")
                $0.say(.codex, Self.tiles)
                $0.say(.agy, Self.pong)
                $0.say(.claude, Self.long)
                $0.send(.showAll(isOpen))
            }
        }
    }

    @Test("Slips", .enabled(if: folder != nil), arguments: themes)
    func slips(_ theme: String) async throws {
        func three(_ scene: Scene) {
            scene.say(.codex, Self.tiles)
            scene.say(.agy, Self.pong)
            scene.say(.claude, Self.long)
        }
        try await picture("C-1-\(theme)", try await Scene(theme, .slips)) {
            $0.say(.claude, Self.short)
        }
        try await picture("C-2-\(theme)", try await Scene(theme, .slips)) { three($0) }
        try await picture("C-2-\(theme)-open", try await Scene(theme, .slips)) {
            three($0)
            $0.send(.toggle($0.id(.claude)))
        }
        try await picture("C-7-\(theme)", try await Scene(theme, .slips)) { away($0) }
    }

    /// The stack with no board behind it: a picture of the board takes longer than
    /// the motion.
    @Test("The slip becomes the sheet", .enabled(if: folder != nil), arguments: themes)
    func motion(_ theme: String) async throws {
        let scene = try await Scene(theme)
        defer { scene.close() }
        scene.say(.codex, Self.tiles)
        scene.say(.agy, Self.pong)
        scene.say(.claude, Self.long)
        await scene.show()

        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        let size = CGSize(width: 640, height: 480)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
        let view = NSHostingView(
            rootView: CanvasReplyStack(
                board: scene.mounted.board, store: scene.store, mode: .flow,
                size: CGSize(width: 1440, height: 815), showsField: true, isSample: true
            )
            .environment(\.canvasReplyGlass, .material)
            .environment(\.rafuMotionLevel, .full)
            .rafuTheme(resolved)
            .rafuTypeScope(1)
            .frame(width: size.width, height: size.height, alignment: .bottom)
            .background(resolved.palette.editorBackground))
        window.contentView = view
        defer { window.contentView = nil }
        func bitmap() throws -> NSBitmapImageRep {
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                    pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0))
            bitmap.size = size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap
        }
        for _ in 0..<150 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        var frames = [try bitmap()]
        var times = ["before"]
        scene.send(.toggle(scene.id(.claude)))
        scene.store.show(scene.board, agents: scene.agents)
        let start = ContinuousClock.now
        for time in [30, 80, 130, 200, 280, 380, 520, 800] {
            try await Task.sleep(until: start + .milliseconds(time))
            times.append("\(ContinuousClock.now - start)")
            frames.append(try bitmap())
        }
        for (index, frame) in frames.enumerated() {
            let folder = URL(filePath: try #require(Self.folder))
            try #require(frame.representation(using: .png, properties: [:]))
                .write(to: folder.appending(path: "motion-\(index)-\(theme).png"))
        }
        print("MOTION \(theme) \(times)")
    }
}
