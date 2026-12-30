import Foundation
import RafuCore
import SwiftUI

/// The sample data behind the preview. The session is a real one with a folder
/// that does not exist and stores that save nothing.
@MainActor
final class PreviewSample {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let emptyBoard: CanvasBoardState
    /// The note of the Note scene, on a board of its own.
    let noteBoard: CanvasBoardState
    let interaction = CanvasInteractionState()
    let standIns: CanvasCardStandIns
    let presentationID = UUID()
    let services = EnsembleChatServices(installs: [])
    let chat = ChatScreenModel()
    let chatPanel = ChatPanelSelection()
    /// With the reply that has a view, so that the first picture is complete.
    let replyCache = ChatReadReplyCache()
    let defaults: PreviewDefaults
    /// Says "Chat" for the sample board.
    let boardModes: CanvasViewModeStore
    let boardOnlyModes: CanvasViewModeStore
    let parts = RafuPreviewPartFrames()

    private let replyStores: [CanvasReplyMode: CanvasReplyStore]
    private let tabs: [CustomizePreviewScene: EditorTabState]
    private struct NoBookmark: Error {}

    /// `lastReply` is shown in place of the last reply of the sample chat.
    init(lastReply: String? = nil) {
        let session = WorkspaceSession(
            // No bookmark, thus nothing to save: `save` runs only after it.
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: "dev.rafu.appearance-preview",
                bookmarkMaker: { _ in throw NoBookmark() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        self.session = session

        let cards = PreviewCards()
        board = CanvasBoardState(document: cards.document)
        board.focusedCardID = cards.orb.id
        board.contentIsActive = true
        standIns = cards.standIns
        var emptyDocument = CanvasDocument(title: PreviewSample.boardTitle)
        // The first moves of an empty board fit in this small window.
        emptyDocument.viewport.scale = 0.45
        emptyBoard = CanvasBoardState(document: emptyDocument)
        var noteDocument = CanvasDocument(title: "Design brief")
        noteDocument.cards = [
            CanvasCard(
                title: "Design brief", rect: .init(x: 0, y: 0, width: 640, height: 400),
                content: .note(snapshot: PreviewText.brief))
        ]
        noteDocument.cards[0].noteCover = CanvasNoteCover.thread.rawValue
        noteBoard = CanvasBoardState(document: noteDocument)
        for board in [board, noteBoard] {
            // Not `installCanvasResources`: it also cleans the stored agent profiles.
            session.canvasResources[board.id] = CanvasBoardResources(board: board, session: session)
        }
        session.canvasResources[noteBoard.id]?.present(owner: presentationID)
        session.canvas.showSample(board)

        // A store reads its values only when it is made.
        defaults = PreviewDefaults(chatBoard: board.id.rawValue)
        boardModes = CanvasViewModeStore(defaults: defaults)
        boardOnlyModes = CanvasViewModeStore(defaults: PreviewDefaults(chatBoard: UUID()))

        let file = PreviewFiles.selected
        let ensemble = EditorTabState(resource: .canvas(board.id))
        let code = EditorTabState(resource: .file(file.url))
        let brief = EditorTabState(resource: .file(PreviewFiles.brief))
        tabs = [.editor: code, .chat: ensemble, .ensemble: ensemble, .note: brief]
        PreviewFiles.fill(session)
        session.openDocuments = [
            EditorDocument(url: file.url), EditorDocument(url: PreviewFiles.brief),
        ]
        session.editorLayout = EditorLayoutState(
            root: .group(
                EditorGroupState(tabs: [ensemble, code, brief], selectedTabID: code.id)))

        let agents = PreviewAgents(cards: cards, lastReply: lastReply)
        services.directory = agents.directory
        services.conversations = agents.conversations
        for event in agents.events {
            guard case .agentReply(let text) = event.kind, ChatReadReply.canHaveBlock(text) else {
                continue
            }
            replyCache.add(ChatReadReply(source: text, program: .claudeCode), for: event.id)
        }
        // They read no agent: nothing starts them.
        replyStores = Dictionary(
            uniqueKeysWithValues: [CanvasReplyMode.flow, .slips].map { [board] mode in
                let store = CanvasReplyStore(board: board, session: session)
                store.show(cards.replies(mode), agents: cards.replyAgents)
                return (mode, store)
            })
    }

    /// Selects the tab of the scene. A sidebar that is not kept open closes
    /// outside the editor.
    func show(_ scene: CustomizePreviewScene, values: AppearanceValues) {
        if let tab = tabs[scene], let group = session.editorLayout.groupIDs.first,
            session.editorLayout.group(id: group)?.selectedTabID != tab.id
        {
            session.editorLayout.select(tab.id, in: group)
        }
        let isClosed =
            values.sidebarStyle != .dock && !values.sidebarPinned && scene != .editor
        if session.isSidebarCollapsed != isClosed { session.isSidebarCollapsed = isClosed }
    }

    /// The part of the window that shows `part`.
    func place(of part: RafuPreviewPart) -> CGRect? {
        guard let frame = parts[part] else { return nil }
        let shown = frame.intersection(CGRect(origin: .zero, size: PreviewCamera.window))
        return shown.isEmpty ? nil : shown
    }

    func replies(_ mode: CanvasReplyMode) -> CanvasReplyStore { replyStores[mode]! }

    var document: EditorDocument? { session.openDocuments.first }
    var note: CanvasCard? { noteBoard.cards.first }

    static let boardTitle = "RafuAI"

    static let picker = RafuModelPickerPopover.Content(
        headline: "Applies now", tint: Color(rafuHex: "#D97757"),
        values: ModelPickerValues(
            rows: ["Fable", "Opus", "Sonnet", "Haiku"].map {
                ModelPickerRow(
                    id: $0.lowercased(), name: $0,
                    variants: [.init(id: $0.lowercased(), effort: nil)])
            },
            currentModel: "sonnet", currentEffort: "medium",
            efforts: ["low", "medium", "high", "xhigh", "max", "auto"]))
}

// MARK: Files

/// The files of the sample workspace. Each open folder has its children here,
/// so the tree never reads the disk.
@MainActor
enum PreviewFiles {
    static let root = URL(filePath: "/rafu-appearance-preview", directoryHint: .isDirectory)
    static let brief = root.appending(path: "Design brief.md", directoryHint: .notDirectory)
    static let selected = node("Sources/RafuApp/Views/WorkspaceNavigatorView.swift")

    /// One visible row: its name, how deep it is, and its Git letter.
    struct Row: Equatable {
        let name: String
        let depth: Int
        let hasBadge: Bool
    }

    private static let children: [String: [WorkspaceFileNode]] = [
        "": [
            node("Sources", true), node("Tests", true), node("docs", true), node("AGENTS.md"),
            node("Package.swift"), node("capture-test.txt"),
        ],
        "Sources": [node("Sources/RafuApp", true), node("Sources/RafuCore", true)],
        "Sources/RafuApp": [
            node("Sources/RafuApp/Views", true), node("Sources/RafuApp/Models", true),
            node("Sources/RafuApp/Support", true), node("Sources/RafuApp/EnsembleChat", true),
        ],
        "Sources/RafuApp/Views": [
            selected, node("Sources/RafuApp/Views/WorkspaceWindowView.swift"),
            node("Sources/RafuApp/Views/WorkspaceTitlebarRow.swift"),
            node("Sources/RafuApp/Views/WorkbenchSplitHandle.swift"),
        ],
        "docs": [node("docs/rafu_product_architecture_plan.md")],
    ]
    private static let changes = [
        "Sources/RafuApp/Views/WorkspaceNavigatorView.swift": "M" as Character,
        "Sources/RafuApp/Views/WorkbenchSplitHandle.swift": "M", "capture-test.txt": "?",
    ]

    /// The rows of the tree from top to bottom.
    static let rows: [Row] = {
        @MainActor func rows(in folder: String, depth: Int) -> [Row] {
            (children[folder] ?? []).flatMap { node in
                [
                    Row(
                        name: node.name, depth: depth,
                        hasBadge: changes[node.relativePath] != nil)
                ] + rows(in: node.relativePath, depth: depth + 1)
            }
        }
        return rows(in: "", depth: 0)
    }()

    private static func node(_ path: String, _ isDirectory: Bool = false) -> WorkspaceFileNode {
        WorkspaceFileNode(
            url: root.appending(
                path: path, directoryHint: isDirectory ? .isDirectory : .notDirectory),
            relativePath: path, isDirectory: isDirectory)
    }

    static func fill(_ session: WorkspaceSession) {
        session.descriptor = WorkspaceDescriptor(
            displayName: "rafu", location: .local(LocalWorkspaceReference(path: root.path)))
        session.loadedChildren = children
        session.expandedDirectories = Set(children.keys.filter { !$0.isEmpty })
        session.selectedTreePath = selected.url.path
        session.sidebarWidth = 236
        session.gitSnapshot = GitSnapshot(
            repositoryRoot: root, branch: "main", upstream: "origin/main", aheadCount: 34,
            changes: changes.sorted { $0.key < $1.key }.map { path, letter in
                GitChange(
                    path: path, originalPath: nil, indexStatus: letter == "?" ? "?" : ".",
                    worktreeStatus: letter)
            })
    }
}

// MARK: Board

/// The cards of the Ensemble scene and the values in place of their terminals.
@MainActor
private struct PreviewCards {
    let orb = terminal("Rafu orb redesign", 14, 30, 318, 226)
    let review = terminal("Astra review", 348, 196, 300, 100)
    let lint = terminal("Lint", 560, 30, 150, 150)

    var document: CanvasDocument {
        let brief = CanvasCard(
            title: "Design brief", rect: .init(x: 348, y: 30, width: 196, height: 150),
            content: .note(snapshot: PreviewText.tasks))
        var document = CanvasDocument(title: PreviewSample.boardTitle)
        // The last card reports its place first, so Astra is the "other card".
        document.cards = [orb, brief, lint, review]
        document.connections = [
            CanvasConnection(from: orb.id, to: review.id),
            CanvasConnection(from: review.id, to: lint.id),
        ]
        return document
    }

    var standIns: CanvasCardStandIns {
        CanvasCardStandIns([
            orb.id: CanvasCardStandIn(
                cli: .claudeCode, status: .working, elapsed: "4m", settings: "Sonnet",
                content: AnyView(PreviewTerminalText(lines: PreviewText.orb, hasCursor: true))),
            review.id: CanvasCardStandIn(
                cli: .codex, status: .needsYou(.approval), settings: "GPT-6.3-Astra",
                content: AnyView(PreviewApprovalText())),
            lint.id: CanvasCardStandIn(
                cli: .grokBuild, status: .inactive,
                content: AnyView(PreviewTerminalText(lines: PreviewText.lint))),
        ])
    }

    var replyAgents: [CanvasCardID: CanvasReplyAgent] {
        func agent(_ name: String, _ cli: ConductorCLIID) -> CanvasReplyAgent {
            CanvasReplyAgent(name: name, cli: cli, controllerID: nil, isWorking: false)
        }
        return [
            orb.id: agent("Rafu orb redesign", .claudeCode),
            review.id: agent("Astra review", .codex),
        ]
    }

    /// Two agents replied. Flow has one of them open.
    func replies(_ mode: CanvasReplyMode) -> CanvasReplyBoard {
        let now = Date(timeIntervalSince1970: 1_798_020_000)
        var board = CanvasReplyBoard()
        let context = CanvasReplyBoard.Context(now: now, mode: mode)
        for (index, reply) in [(orb.id, PreviewText.reply), (review.id, PreviewText.otherReply)]
            .enumerated()
        {
            let item = CanvasReplyItem(
                id: ChatEvent.ID(sessionID: "preview", line: UInt64(index)), card: reply.0,
                date: now, text: reply.1, isMarkdown: true)
            _ = board.apply(.replied(item), context)
        }
        return board
    }

    private static func terminal(
        _ title: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double
    ) -> CanvasCard {
        CanvasCard(
            title: title, rect: .init(x: x, y: y, width: width, height: height),
            content: .terminal(groupID: TerminalGroupID()))
    }
}

// MARK: Chat

@MainActor
private struct PreviewAgents {
    let directory: PreviewDirectory
    let conversations: PreviewConversations
    let events: [ChatEvent]

    init(cards: PreviewCards, lastReply: String?) {
        func agent(
            _ id: CanvasCardID, _ name: String, _ cli: ConductorCLIID, _ program: ChatProgram,
            _ status: AgentCardStatus
        ) -> ChatAgentEntry {
            ChatAgentEntry(
                cardID: id, controllerID: UUID(), name: name, mention: "@" + name.lowercased(),
                cli: cli, program: program, status: status, startedBy: .user, runState: .running,
                startedProgram: cli, isAgentSeen: true)
        }
        directory = PreviewDirectory(entries: [
            agent(cards.orb.id, "Advisor", .claudeCode, .claudeCode, .inactive),
            agent(cards.review.id, "Astra", .codex, .codex, .doneUnread),
            agent(CanvasCardID(), "Antigravity", .antigravity, .antigravity, .inactive),
            agent(cards.lint.id, "Lint", .grokBuild, .grokBuild, .inactive),
        ])
        var chat = PreviewText.chat
        if let lastReply { chat[chat.count - 1] = .agentReply(text: lastReply) }
        events = chat.enumerated().map { index, kind in
            ChatEvent(
                id: ChatEvent.ID(sessionID: PreviewText.chatSession, line: UInt64(index)),
                order: UInt64(index),
                timestamp: Date(timeIntervalSince1970: 1_798_020_000 + Double(index) * 60),
                kind: kind)
        }
        conversations = PreviewConversations(values: [
            cards.orb.id: PreviewConversation(
                events: events,
                settings: ChatAgentSettings(
                    program: .claudeCode, model: "sonnet", effort: "medium"),
                workEvents: PreviewText.runningWork),
            cards.review.id: PreviewConversation(events: [], unreadCount: 2),
        ])
    }
}

private struct PreviewDirectory: ChatAgentDirectory {
    let entries: [ChatAgentEntry]
    func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry] {
        entries
    }
}

@MainActor
private final class PreviewConversation: ChatConversationViewing {
    let events: [ChatEvent]
    let settings: ChatAgentSettings?
    let unreadCount: Int
    let workEvents: [ChatEvent]

    init(
        events: [ChatEvent], settings: ChatAgentSettings? = nil, unreadCount: Int = 0,
        workEvents: [ChatEvent] = []
    ) {
        self.events = events
        self.workEvents = workEvents
        self.settings = settings
        self.unreadCount = unreadCount
    }

    var pending: [ChatPendingMessage] { [] }
    var problem: ChatSourceProblem? { nil }
    var droppedCount: Int { 0 }
    var capabilities: ChatCapabilities? { nil }
    var title: String? { nil }
    var sessionUsage: ChatUsage? { nil }
    var runningWork: AgentBackgroundWork { AgentBackgroundWork() }
    func subagentActivity(_ key: ChatSubagentKey) -> ChatSubagentActivity? { nil }
    func followSubagents(open: Set<ChatSubagentKey>?, viewer: UUID) {}
    func markRead() {}
    func addPending(_ message: ChatPendingMessage) {}
    func updatePending(id: ChatPendingMessage.ID, state: ChatPendingMessage.State) {}
    func removePending(id: ChatPendingMessage.ID) {}
}

@MainActor
private struct PreviewConversations: ChatConversationProviding {
    let values: [CanvasCardID: PreviewConversation]
    func conversation(board: CanvasID, card: CanvasCardID) -> any ChatConversationViewing {
        values[card] ?? PreviewConversation(events: [])
    }
    func loadHistory(board: CanvasID, card: CanvasCardID) {}
}

// MARK: Text

nonisolated enum PreviewText {
    static let tasks = """
        - [x] Sidebar pill
        - [x] Effort ladder
        - [ ] One page for the look
        - [ ] Text sizes
        """
    static let selected = "Keep it small and lean"
    static let reply = """
        The orb now keeps its place when a card opens. I changed **two files**:

        - `EdgeLayer.swift`
        - `OrbLayout.swift`
        """
    static let otherReply = "The change is good. One test has no name yet."
    static let brief = """
        # 🧵 Design brief

        One page for the look of Rafu. Keep it small and lean, with some life from the theme.

        - [x] Sidebar pill
        - [ ] Effort ladder

        ![The board](board.png "width=medium")

        /he
        """

    static let chatSession = "preview"
    static let chat: [ChatEvent.Kind] = [
        .userMessage(
            text: "Make the icon strip a centred pill. What happens when the sidebar opens?",
            attachments: []),
        .agentReply(
            text:
                "There are two answers for the open state: a floating card, and a docked sidebar with the pill as its header. Each one has a peek mode and a pinned mode."
        ),
        .peerMessage(
            ChatPeerMessage(
                direction: .received, peerName: "Astra",
                text:
                    "The minimum window is 774 pt wide. A pinned sidebar leaves the editor less than its minimum, thus the small window uses the peek mode.",
                state: .delivered, form: .bridgeLog)),
        // With a look word, so that "Agent decides" is not the same as Tint.
        .agentReply(
            text: """
                The small window now uses the peek mode.

                ```rafu
                steps card: The pill
                + Peek mode | done
                > Pinned mode | tests run now
                - Shortcuts
                ```
                """),
    ]

    /// Only for the strip at the message field. With no time, so that the
    /// picture stays still.
    static let runningWork: [ChatEvent] = [
        ChatSubagent(callID: "1", name: "Plan the pill", type: "advisor", state: .working),
        ChatSubagent(callID: "2", name: "Build the pill", type: "implementor", state: .working),
    ].enumerated().map { index, subagent in
        ChatEvent(
            id: ChatEvent.ID(sessionID: "preview-work", line: UInt64(index)),
            order: UInt64(index), timestamp: nil, kind: .subagent(subagent))
    }

    typealias Part = PreviewTerminalText.Part
    static let orb: [[Part]] = [
        [.init("⏺", .agent), .init(" Read EdgeLayer.swift "), .init("(698 lines)", .dim)],
        [.init("⏺", .agent), .init(" The activity dot runs on a timeline")],
        [.init("  that exists only while a message travels.")],
        [.init("⏺", .agent), .init(" Update(EdgeLayer.swift)")],
        [.init("  ⎿ ", .dim), .init("+12", .success), .init(" −3", .dim)],
        [],
        [.init("✻", .violet), .init(" Stitching the edge layer… "), .init("(4m 12s)", .dim)],
        [.init("› ", .dim)],
    ]
    static let lint: [[Part]] = [
        [.init("›", .dim), .init(" lint Sources")], [.init("No warnings.", .success)],
    ]

    static let firstLine = 116
    static let currentLine = 128
    static let code = #"""
        struct WorkspaceActivityRail: View {
            @Bindable var session: WorkspaceSession
            var edge: WorkbenchSidebarEdge = .leading
            @Environment(\.rafuTheme) private var theme

            /// The rail's full width: inset + a 30 pt button + deck-side inset.
            static let width: CGFloat = 38

            var body: some View {
                VStack(spacing: 6) {
                    RafuRailAppTile()
                        .padding(.bottom, 4)
                    ForEach(WorkspaceNavigatorMode.allCases, id: \.self) { mode in
                        railButton(mode)
                    }
                    Spacer()
                }
                .padding(.top, RafuMetrics.deckInsetTop)
                .frame(width: Self.width, alignment: edge.frameAlignment)
                .frame(maxHeight: .infinity)
                .background(WindowDragHandle())
            }

            private func railButton(_ mode: WorkspaceNavigatorMode) -> some View {
                let isEnabled = session.isNavigatorModeAvailable(mode)
                let isActive = isEnabled && session.navigatorMode == mode
                return Button(mode.title, glyph: mode.glyph) {
                    session.selectNavigatorRailIcon(mode)
                }
                .help("Hide \(mode.title)")
            }
        }
        """#
}
