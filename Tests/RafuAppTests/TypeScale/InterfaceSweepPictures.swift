import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. Draws each window area at one interface text size and
/// one density, to look for text that is cut and to compare two versions of
/// the app pixel by pixel.
///
/// - `RAFU_SWEEP_PICS`: the folder for the pictures.
/// - `RAFU_SWEEP_FIXTURE`: a small Git repository (`README.md`,
///   `Sources/App/OrbView.swift`, `Sources/App/Limits.swift`).
/// - `RAFU_SWEEP_SIZE`: `standard` (default), `large` or `larger`.
/// - `RAFU_SWEEP_DENSITY`: `compact` (default) or `comfortable`.
/// - `RAFU_SWEEP_THEMES`: theme names with commas; `indigo` is the default.
///
/// One run has one size, because a popover reads the size from the one store
/// of the app. No agent, terminal or file of the user is read.
@Suite(
    "Pictures of the interface text sizes", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_SWEEP_PICS"] != nil))
@MainActor
struct InterfaceSweepPictures {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    nonisolated static let folder = URL(filePath: environment["RAFU_SWEEP_PICS"] ?? "/nonexistent")
    nonisolated static let root = URL(
        filePath: environment["RAFU_SWEEP_FIXTURE"] ?? "/nonexistent", directoryHint: .isDirectory)
    nonisolated static let themes = (environment["RAFU_SWEEP_THEMES"] ?? "indigo")
        .split(separator: ",").map(String.init)

    init() { Self.useSizes() }

    /// The argument domain is volatile: it gives the store of the app a value
    /// and writes nothing. Before the first read of the store.
    private static func useSizes() {
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        domain[AppearanceOption.interfaceTextSize.key] =
            environment["RAFU_SWEEP_SIZE"] ?? "standard"
        domain[AppearanceOption.density.key] = environment["RAFU_SWEEP_DENSITY"] ?? "compact"
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    // MARK: Drawing

    static func draw(
        _ name: String, _ width: CGFloat, _ height: CGFloat, turns: Int = 30,
        themes: [String] = themes, _ content: () -> some View
    ) async throws {
        _ = NSApplication.shared
        // A sheet or a popover sets its own width, which follows the text.
        let ownWidth = [
            "palette", "peek", "hunk-", "blame-", "hover-", "commit-", "board-",
            "sheet-", "tab-hover", "picker-", "note-icons",
        ]
        let scale =
            ownWidth.contains { name.hasPrefix($0) } ? RafuInterfaceScale.textSize.scale : 1
        let width = (width * scale).rounded()
        let height =
            (height * (name == "agents" ? RafuInterfaceScale.textSize.scale : scale)).rounded()
        for themeName in themes {
            let theme = RafuThemeCatalog.resolved(identifier: themeName, systemScheme: .dark)
            let view = NSHostingView(
                rootView: content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .rafuTheme(theme)
                    .rafuTypeScope()
                    .environment(\.colorScheme, theme.colorScheme)
                    .transaction { $0.disablesAnimations = true }
                    // Loops show their still pose, so two runs are equal.
                    .environment(\.rafuMotionAllowed, false)
                    .environment(\.readsThemeFolder, false)
                    .background(theme.palette.editorBackground))
            view.sizingOptions = []
            view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            window.contentView = view
            view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            defer { window.close() }
            for _ in 0..<turns {
                view.layoutSubtreeIfNeeded()
                spin()
                try await Task.sleep(for: .milliseconds(10))
            }
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(PreviewRig.draw(view, pixels: 2))
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: "\(name)-\(themeName).png"))
        }
    }

    private static func spin() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }

    static func session() async -> WorkspaceSession {
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.interface-sweep"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        session.descriptor = WorkspaceDescriptor(
            displayName: "app", location: .local(.init(path: root.path)))
        await session.refreshWorkspace()
        for path in ["Sources", "Sources/App", "docs"] {
            session.expandedDirectories.insert(path)
            session.loadChildrenIfNeeded(path)
        }
        return session
    }

    static func open(_ paths: [String], in session: WorkspaceSession) {
        for path in paths {
            session.open(
                WorkspaceFileNode(
                    url: root.appending(path: path), relativePath: path, isDirectory: false))
        }
    }

    /// Writes each pair of a text or a mark and its surface that is below 4.5
    /// or 3.0, with the colours that the app derives for a theme.
    @Test("Contrast of all themes")
    func contrast() throws {
        var lines: [String] = []
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let palette = theme.palette
            func tone(_ color: Color) -> ChatTone {
                let color = NSColor(color).usingColorSpace(.sRGB) ?? .black
                return ChatTone(
                    red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
            }
            let surfaces = [
                ("app", palette.appBackground), ("sidebar", palette.sidebarBackground),
                ("editor", palette.editorBackground), ("elevated", palette.elevatedBackground),
                ("status bar", palette.statusBarBackground), ("card", palette.cardBackground),
                ("active tab", palette.tabActiveBackground), ("field", palette.fieldBackground),
                ("selection", palette.selection), ("hover", palette.hover),
            ]
            let marks: [(String, Color, Double)] = [
                ("primary text", palette.textPrimary, 4.5),
                ("secondary text", palette.textSecondary, 4.5),
                ("muted text", palette.textMuted, 4.5), ("accent text", palette.accent, 4.5),
                ("error", palette.error, 4.5), ("warning", palette.warning, 4.5),
                ("success", palette.success, 4.5), ("info", palette.info, 4.5),
                ("Git added", palette.gitAdded, 4.5), ("Git modified", palette.gitModified, 4.5),
                ("Git deleted", palette.gitDeleted, 4.5),
                ("Git untracked", palette.gitUntracked, 4.5),
                ("focus ring", palette.focusRing, 3), ("violet mark", palette.violet, 3),
            ]
            for (mark, color, minimum) in marks {
                let low = surfaces.compactMap { surface, background -> String? in
                    let ratio = tone(color).contrast(with: tone(background))
                    guard ratio < minimum else { return nil }
                    return "\(surface) \(ratio.formatted(.number.precision(.fractionLength(2))))"
                }
                if !low.isEmpty {
                    lines.append("\(theme.name): \(mark) on \(low.joined(separator: ", "))")
                }
            }
            let button = tone(palette.onAccent).contrast(with: tone(palette.accent))
            if button < 4.5 { lines.append("\(theme.name): text on the accent \(button)") }
        }
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(
            to: Self.folder.appending(path: "contrast.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: The sidebar

    @Test("Sidebar panels", arguments: WorkspaceNavigatorMode.allCases.map(\.rawValue))
    func sidebar(mode: String) async throws {
        let session = await Self.session()
        session.navigatorMode = try #require(WorkspaceNavigatorMode(rawValue: mode))
        // The Agents and Meetings panels read the data of the user.
        guard ["files", "search", "sourceControl", "terminals", "ensemble"].contains(mode) else {
            return
        }
        if mode == "search" {
            session.workspaceSearch.query = "Orb"
            session.workspaceSearch.search(in: session.workspaceSearchRoots)
        }
        try await Self.draw("sidebar-\(mode)", 320, 640, turns: 60) {
            WorkbenchNavigatorColumn(session: session, edge: .leading, showsShortcutHints: true)
        }
    }

    @Test("History panel of the agents")
    func agentHistory() async throws {
        let suite = TestDefaultsSuite.name("interface-sweep-history")
        defer { TestDefaultsSuite.remove(suite) }
        let base = FileManager.default.temporaryDirectory
            .appending(path: "rafu-sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        for (index, title) in [
            "Make the orb quiet and keep the limits", "Sweep the notes for old names",
        ].enumerated() {
            let project = base.appending(path: "projects/-work-orb-\(index)")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            let id = "0000000\(index)-0000-4000-8000-000000000000"
            let lines = (0..<4).map { line in
                """
                {"type":"\(line % 2 == 0 ? "user" : "assistant")","sessionId":"\(id)",\
                "uuid":"u\(line)","cwd":"/work/orb-\(index)","gitBranch":"main",\
                "timestamp":"2026-01-0\(line + 1)T10:00:00.000Z",\
                "message":{"role":"\(line % 2 == 0 ? "user" : "assistant")","content":"\(title)"}}
                """
            }
            try lines.joined(separator: "\n").write(
                to: project.appending(path: "\(id).jsonl"), atomically: true, encoding: .utf8)
        }
        let store = AgentHistoryStore(
            locations: AgentHistoryLocations(
                claudeProjectsDirectory: base.appending(path: "projects"),
                codexHomeDirectory: base.appending(path: "codex")),
            defaults: try #require(UserDefaults(suiteName: suite)))
        let session = await Self.session()
        try await Self.draw("history-agents", 280, 420, turns: 80) {
            AgentHistoryPanelView(session: session, store: store)
        }
        let items = [
            AgentTranscriptItem(
                id: 0, role: .user, kind: .message, text: "Make the orb **quiet**.",
                timestamp: Date(timeIntervalSince1970: 1_700_000_000)),
            AgentTranscriptItem(
                id: 1, role: .assistant, kind: .toolCall, text: "swift test --filter Orb",
                detail: "swift test --filter Orb", toolName: "Bash",
                timestamp: Date(timeIntervalSince1970: 1_700_000_100)),
            AgentTranscriptItem(
                id: 2, role: .assistant, kind: .message, text: "The orb has two states now.",
                timestamp: Date(timeIntervalSince1970: 1_700_000_200)),
        ]
        try await Self.draw("history-transcript", 620, 320) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    AgentTranscriptItemRow(
                        item: item, provider: .claudeCode, isExpanded: item.id == 1,
                        matchState: item.id == 2 ? .current : .none, toggle: {})
                }
            }.padding(12)
        }
    }

    @Test("Whole window in each sidebar style", arguments: ["dock", "float", "grow", "header"])
    func window(style: String) async throws {
        for edge in ["leading", "trailing"] {
            for mode in [WorkspaceNavigatorMode.files, .sourceControl] {
                let suite = TestDefaultsSuite.name("interface-sweep-window")
                defer { TestDefaultsSuite.remove(suite) }
                let defaults = try #require(UserDefaults(suiteName: suite))
                defaults.set(edge, forKey: WorkbenchLayoutPreferences.sidebarEdgeKey)
                let settings = AppearanceSettings(defaults: defaults)
                settings.set(.sidebarStyle, to: .text(style))
                settings.set(.sidebarPinned, to: .flag(true))
                let session = await Self.session()
                Self.open(["Sources/App/OrbView.swift", "Sources/App/Limits.swift"], in: session)
                session.navigatorMode = mode
                try await Self.draw("window-\(style)-\(edge)-\(mode.rawValue)", 1100, 720) {
                    WorkspaceWindowView(session: session).environment(settings)
                        .defaultAppStorage(defaults)
                }
            }
        }
    }

    // MARK: The editor

    @Test("Editor with tabs, find bar, breadcrumb and status bar")
    func editor() async throws {
        let session = await Self.session()
        Self.open(
            [
                "README.md", "Sources/App/OrbView.swift", "docs/new-file-with-a-long-name.md",
                "Sources/App/Limits.swift",
            ], in: session)
        try await Self.draw("editor", 900, 420) {
            VStack(spacing: 0) {
                EditorCanvasView(session: session, openFolder: {})
                WorkspaceStatusBar(session: session)
            }
        }
        session.isDocumentFindPresented = true
        try await Self.draw("editor-find", 900, 420) {
            VStack(spacing: 0) {
                EditorCanvasView(session: session, openFolder: {})
                WorkspaceStatusBar(session: session)
            }
        }
        session.cycleEditorTabSwitcher(.forward)
        try await Self.draw("tab-switcher", 700, 420) { EditorTabSwitcherOverlay(session: session) }
        try await Self.draw("titlebar", 900, 60) {
            WindowTitlebarRow(session: session, isFullScreen: false)
        }
        try await Self.draw("editor-narrow", 474, 260) {
            VStack(spacing: 0) {
                EditorCanvasView(session: session, openFolder: {})
                WorkspaceStatusBar(session: session)
            }
        }
        try await Self.draw("tab-hover", 360, 160) {
            VStack(spacing: 12) {
                AgentRowUsageMark(value: Self.rings)
                RafuDragPreviewLabel(icon: Image(systemName: "swift"), title: "OrbView.swift")
            }.padding(12)
        }
    }

    static let rings = TerminalTitleUsageRingsValue(
        accountName: "Personal", fiveHourUsedPercent: 81, weeklyUsedPercent: 42)

    @Test("Command palette, peek and diff")
    func overlays() async throws {
        let session = await Self.session()
        try await Self.draw("palette", 640, 460) { CommandPaletteView(session: session) }
        session.navigationPeekContent = .results(
            NavigationAnswer(
                tier: .syntactic,
                candidates: ["orb", "gypOrb"].map {
                    SymbolCandidate(
                        relativePath: "Sources/App/OrbView.swift",
                        range: NSRange(location: 0, length: 3), name: $0, kindLabel: "function",
                        previewLine: "func \($0)(size: CGFloat) {}")
                }, state: .ready))
        try await Self.draw("peek", 560, 320) { NavigationPeekView(session: session) }
        let diff = try #require(
            try? await GitService().diff(
                GitDiffRequest(path: "Sources/App/Limits.swift"), at: Self.root))
        let theme = RafuThemeCatalog.indigo
        try await Self.draw("diff", 900, 260) {
            GitSideBySideDiffView(
                openDiff: GitOpenDiff(
                    title: "Limits.swift", subtitle: "Sources/App", diff: diff, identity: "sweep",
                    scope: .workingTree), session: session)
        }
        let hunk = try #require(diff.hunks.first)
        try await Self.draw("hunk-peek", 500, 260) {
            GitHunkPeekCard(
                hunk: hunk, rows: hunk.rows, isTruncated: true, theme: theme, isBusy: false,
                stageHunk: {}, openFullDiff: {})
        }
        let line = GitBlameLine(
            lineNumber: 1, commitID: String(repeating: "a", count: 40), shortID: "aaaaaaa",
            author: "Ada Example", time: Date(timeIntervalSince1970: 1_600_000_000),
            summary: "Orb: describe the redesign, with g and y", isBoundary: false)
        try await Self.draw("blame-card", 400, 220) {
            GitBlameHoverCard(
                line: line, theme: theme, copySHA: {}, showInHistory: {}, openBlameCanvas: {})
        }
        try await Self.draw("hover-card", 440, 240) {
            EditorHoverTooltipView(
                info: EditorHoverInfo(
                    text: "func orb()", symbolName: "orb", signature: "func orb(size: CGFloat)",
                    documentation: "Draws **the orb** in `size`.", isMarkdown: true),
                theme: theme
            ) {}
        }
    }

    @Test("Commit graph and its card")
    func history() async throws {
        func oid(_ index: Int) -> String { "abc0000\(index)" + String(repeating: "0", count: 32) }
        var commits: [GitCommitSummary] = []
        for index in 0..<9 {
            commits.append(
                GitCommitSummary(
                    id: oid(index), parentIDs: index == 8 ? [] : [oid(index + 1)],
                    authorName: "Ada Example", authorEmail: "ada@example.com",
                    authoredAt: Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * 90_000),
                    subject: "Orb: describe step \(index) of the redesign plan, with g and y",
                    decorations: index == 0 ? ["HEAD -> main", "origin/main"] : []))
        }
        for width in [280.0, 760] {
            try await Self.draw("history-git-\(Int(width))", width, 420) {
                GitCommitGraphView(
                    commits: commits, upstream: "origin/main", lastFetchedAt: nil, hasMore: true,
                    isBusy: false, rootURL: nil, headOID: commits[0].id,
                    selection: .constant(commits[2].id),
                    detailChanges: [
                        .init(
                            path: "Sources/App/OrbView.swift", originalPath: nil, kind: .modified)
                    ], isDetailLoading: false, onSelect: { _ in }, onOpenDiff: { _ in },
                    onFetch: {}, onLoadMore: {})
            }
        }
        try await Self.draw("commit-card", 380, 240) {
            GitCommitHoverCard(
                commit: commits[0], refs: [], laneColor: .blue, detail: nil, gitHubURL: nil,
                onHoverChange: { _ in })
        }
    }

    // MARK: Ensemble and chat

    @Test("Ensemble chat")
    func chat() async throws {
        for (name, width) in [("chat", 900.0), ("chat-narrow", 474)] {
            try await Self.draw(name, width, 700) {
                EnsembleChatScreen(
                    board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                    session: WorkspaceSession(), panel: ChatPanelSelection(),
                    services: .fixture())
            }
        }
        try await Self.draw("chat-top-row", 900, 420) {
            EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                session: WorkspaceSession(), panel: ChatPanelSelection(), services: .fixture()
            )
            .environment(
                \.rafuSidebar,
                WorkbenchSidebarAppearance(
                    {
                        var values = AppearanceValues()
                        values.sidebarChatAgents = .topRow
                        return values
                    }()))
        }
        try await Self.draw("chat-empty", 700, 560) {
            EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(directory: ChatFixtureDirectory([])))
        }
    }

    @Test("Chat with subagents and attachments")
    func chatParts() async throws {
        let agent = ChatFixtures.claude
        // A start in the future: the clock of a working row stays at 0 s.
        let conversation = ChatFixtureConversation(
            events: ChatFixtures.subagentKinds.enumerated().map { index, kind in
                ChatEvent(
                    id: .init(sessionID: "fixture", line: UInt64(index)), order: UInt64(index),
                    timestamp: Date(timeIntervalSince1970: 4_000_000_000 + Double(index)),
                    kind: kind)
            }, capabilities: .verified(for: .claudeCode))
        conversation.activities = [
            .init(sessionID: "fixture", callID: "a"): ChatFixtures.subagentActivity,
            .init(sessionID: "fixture", callID: "d"): ChatFixtures.subagentActivity,
        ]
        let model = ChatScreenModel()
        model.toggleRow(.event(ChatEvent.ID(sessionID: "fixture", line: 1)))
        try await Self.draw("chat-subagents", 820, 820) {
            EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(
                    conversations: ChatFixtureConversations([agent.id: conversation])),
                keptModel: model)
        }
        let paths = ["README.md", "Sources/App/OrbView.swift", "gone.txt"].map {
            Self.root.appending(path: $0).path
        }
        let files = ChatFixtureConversation(
            events: ChatFixtures.events([
                .userMessage(
                    text: "Read these files.",
                    attachments: paths.compactMap { ChatAttachmentRef(path: $0, kind: .file) }),
                .agentReply(text: "I read them."),
            ]), capabilities: .verified(for: .claudeCode))
        let filesModel = ChatScreenModel()
        await filesModel.addFiles(paths.map { URL(filePath: $0) }).value
        filesModel.draft = "One more message, with g and y"
        try await Self.draw("chat-attachments", 820, 520) {
            EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                session: WorkspaceSession(), panel: ChatPanelSelection(),
                services: .fixture(conversations: ChatFixtureConversations([agent.id: files])),
                keptModel: filesModel)
        }
    }

    @Test("Ensemble board, bars, menus and popovers")
    func board() async throws {
        let session = await Self.session()
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb"))
        session.canvas.showSample(board)
        session.presentCanvasBoard(board)
        try board.add(
            title: "Plan", content: .note(snapshot: "# Orb\n\nA note with gyp."),
            center: CGPoint(x: 200, y: 200))
        try board.add(
            title: "README.md", content: .file(path: "README.md"), center: CGPoint(x: 620, y: 200))
        try board.add(
            title: "Text", content: .text(CanvasText(text: "Whiteboard gyp")),
            center: CGPoint(x: 200, y: 480))
        session.addCanvasStoppedTerminal(board.id)
        board.setViewport(CanvasViewport(scale: 0.8, x: 20, y: 20))
        for (name, width) in [("board", 1000.0), ("board-narrow", 474)] {
            try await Self.draw(name, width, 700) {
                EditorCanvasView(session: session, openFolder: {})
            }
        }
        try await Self.draw("board-bars", 760, 260) {
            VStack(alignment: .leading, spacing: 12) {
                CanvasZoomCapsule(board: board)
                CanvasBar(board: board, session: session, interaction: CanvasInteractionState())
                EnsembleTabPillButton(
                    pill: EnsembleTabPill(kind: .failed, count: 2, otherCount: 0), action: {})
                CanvasToolPalette(board: board, session: session, tool: .forBoard(board.id))
                CanvasLinkStatusItem(board: board)
                CanvasAgentControlItem(board: board)
            }
            .padding(12)
        }
        try await Self.draw("board-find", 460, 420) {
            CanvasFindPanel(board: board, session: session, dismiss: {})
        }
        try await Self.draw("board-add", 460, 520) {
            CanvasAddPopover(board: board, session: session, boardPoint: nil, dismiss: {})
        }
        for (name, dialog) in [
            ("shortcuts", CanvasDialog.shortcuts), ("new", .newBoard), ("library", .library),
            ("connection", .connection(board.id, board.cards[0].id, board.cards[1].id)),
        ] {
            try await Self.draw("board-dialog-\(name)", 600, 560) {
                CanvasDialogView(dialog: dialog, session: session)
            }
        }
        try await Self.draw("board-export", 640, 620) {
            CanvasDiagramExportSheet(
                board: board, session: session, initialTarget: .board, dismiss: {})
        }
    }

    @Test("Message field on the board")
    func field() async throws {
        let size = CGSize(width: 900, height: 560)
        for theme in Self.themes {
            for isMenuOpen in [false, true] {
                let mounted = MountedFieldBoard(
                    .init(
                        cards: .stateEdge, focus: .glow, unfocused: .flat, showsMessageField: true,
                        showsMascot: false),
                    [
                        .init(
                            name: "Rafu orb redesign", cli: .claudeCode, status: .working,
                            rect: .init(x: 40, y: 60, width: 440, height: 300), elapsed: "4m",
                            settings: "Fable 5.2 · high"),
                        .init(
                            name: "Edge routing", cli: .grokBuild, status: .stopped,
                            rect: .init(x: 600, y: 70, width: 280, height: 292)),
                    ], theme: theme, size: size, standsIn: true, motion: .calm)
                defer { mounted.close() }
                await mounted.rest()
                mounted.model.open(mounted.board.cards[0].id)
                mounted.field.address(mounted.board.cards[0].id)
                await mounted.rest()
                mounted.field.isMenuOpen = isMenuOpen
                await mounted.rest()
                await mounted.rest()
                let data = try #require(
                    mounted.bitmap().representation(using: .png, properties: [:]))
                try data.write(
                    to: Self.folder.appending(
                        path: "field\(isMenuOpen ? "-menu" : "")-\(theme).png"))
            }
        }
    }

    @Test("Model picker, effort controls and speed")
    func picker() async throws {
        var form = ChatStartForm()
        form.select(.claudeCode)
        let models = ClaudeCodeAdapter().curatedModels()
        form.choose(.init(model: .id(models[1].id), effort: "medium"))
        for control in EffortControlStyle.allCases {
            try await Self.draw("picker-\(control)", 400, 540) {
                RafuModelPickerPopover(
                    content: .init(
                        headline: "Claude", tint: .red,
                        values: form.pickerValues(models: models, speeds: .empty))
                ) { _ in }
                .environment(\.effortControlStyle, control)
                .environment(\.rafuFunMode, control.isFun)
            }
        }
    }

    // MARK: Settings, Meetings and sheets

    @Test(
        "Settings",
        arguments: [
            "general", "appearance", "notch", "ensemble", "providers", "voice", "languageServers",
            "meetings",
        ])
    func settings(pane: String) async throws {
        SettingsPaneRouter.shared.request(try #require(SettingsPane(rawValue: pane)))
        try await Self.draw("settings-\(pane)", 900, 700, themes: ["indigo"]) { RafuSettingsView() }
    }

    @Test("Customize page")
    func customize() async throws {
        for (name, showsMore, showsTheme) in [
            ("page", false, false), ("more", true, false), ("themes", false, true),
        ] {
            let suite = TestDefaultsSuite.name("interface-sweep-customize")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            for option in [AppearanceOption.interfaceTextSize, .density] {
                defaults.set(UserDefaults.standard.string(forKey: option.key), forKey: option.key)
            }
            let settings = AppearanceSettings(defaults: defaults)
            try await Self.draw("customize-\(name)", 780, 678) {
                CustomizePage(
                    settings: settings, preview: CustomizeLivePreview.self, showsMore: showsMore,
                    showsThemeSettings: showsTheme)
            }
        }
    }

    @Test("Meetings")
    func meetings() async throws {
        let base = FileManager.default.temporaryDirectory.appending(
            path: "rafu-sweep-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = MeetingStore(
            rootDirectory: base.appending(path: "Library", directoryHint: .isDirectory),
            snapshotRoot: base.appending(path: "Snapshots", directoryHint: .isDirectory))
        let created = try await store.create(
            title: "Weekly sync about the orb and its limits",
            startDate: Date(timeIntervalSince1970: 1_700_000_000))
        var version = try await store.appendTurns(
            MeetingDetailFixture.syntheticTurns(count: 12), to: created.id,
            expectedVersion: created.version)
        version = try await store.setDuration(600, of: created.id, expectedVersion: version)
        try await store.setState(.ready, of: created.id, expectedVersion: version)
        let feature = MeetingsFeature(availability: .available)
        feature.register(.store(store))
        let session = await Self.session()
        try await Self.draw("meeting", 900, 640) {
            MeetingView(feature: feature, meeting: created.id)
        }
        try await Self.draw("meetings-window", 1000, 640, turns: 60) {
            MeetingsWindowView(feature: feature)
        }
        try await Self.draw("meetings-sidebar", 280, 420, turns: 60) {
            MeetingsNavigatorView(feature: feature, workspaceSession: session)
        }
        try await Self.draw("meetings-start", 700, 560) {
            MeetingsStartView(
                feature: feature, commands: MeetingsWindowCommands(session: feature.session),
                onDownload: {}, microphoneReader: SweepMicrophone())
        }
    }

    @Test("Sheets and alerts")
    func sheets() async throws {
        let session = await Self.session()
        try await Self.draw("sheet-message", 460, 220) {
            RafuMessagePopup(
                title: "The folder did not open", message: "Rafu cannot read this folder.",
                dismiss: {})
        }
        try await Self.draw("sheet-confirm", 460, 260) {
            RafuConfirmPopup(
                title: "Move “OrbView.swift” to the Trash?",
                message: "You can put it back from the Trash.",
                actions: [.init("Move to Trash", isDestructive: true) {}], cancel: {})
        }
        try await Self.draw("sheet-text", 460, 280) {
            RafuTextFieldPopup(
                title: "Rename File", subtitle: "Sources/App/OrbView.swift", fieldLabel: "Name",
                initialText: "OrbView.swift", actionTitle: "Rename",
                errorMessage: "A file with this name exists.", cancel: {}, submit: { _ in })
        }
        try await Self.draw("sheet-publish", 520, 420) { GitHubPublishSheet(session: session) }
        try await Self.draw("sheet-save-group", 520, 360) {
            TerminalGroupSaveSheet(
                session: session,
                request: .init(id: TerminalGroupID(), kind: .firstSave, proposedName: "Orb group"))
        }
        try await Self.draw("sheet-trust", 520, 420) {
            LanguageServerTrustPromptView(
                request: .init(serverID: "gopls", displayName: "gopls", languageID: "go"),
                onApprove: { _ in }, onDecline: { _ in })
        }
        try await Self.draw("sheet-shells", 420, 320) {
            TerminalShellPickerView(
                shells: ["zsh", "bash"].map {
                    TerminalShell(path: "/bin/\($0)", name: $0, isDefault: $0 == "zsh")
                }, onSelect: { _ in }, onCancel: {})
        }
        let profile = AgentProfile(kind: .claude, name: "Personal", configDirectory: "/work/p")
        try await Self.draw("sheet-remove-profile", 520, 420) {
            AgentProfileRemoveSheet(profile: profile, home: "/work", onRemove: { _ in })
        }
    }

    @Test("Rows of the Agents pane and of Usage")
    func agents() async throws {
        let icon = try #require(AgentProfileIcon(kind: .symbol, value: "star.fill", tint: "info"))
        try await Self.draw("agents", 280, 640) {
            VStack(alignment: .leading, spacing: 8) {
                AgentsFirstRunCard(
                    needs: [(.claudeCode, AgentSetupPiece.all), (.codex, AgentSetupPiece.all)],
                    isBusy: false, connect: { _ in }, dismiss: {})
                AgentSetupUpdateCard(
                    lines: [(.codex, "Codex: Activity and Skills need an update")], isBusy: false,
                    update: { _ in }, reviewAll: {}, dismiss: {})
                AgentRosterRowContent(
                    row: .init(
                        id: .claudeCode, displayName: "Claude Code",
                        icon: FileIconProvider.icon(
                            for: URL(filePath: "/a.swift"), isDirectory: false), state: .ready,
                        verificationNote: nil), needsSetup: true, usage: Self.rings)
                AgentRosterRowContent(
                    row: .init(
                        id: .antigravity, displayName: "Antigravity",
                        icon: FileIconProvider.icon(
                            for: URL(filePath: "/a.swift"), isDirectory: false),
                        state: .unavailable("Not installed"), verificationNote: nil,
                        isNotInstalled: true))
                AgentSetupRow(
                    label: "Activity, tools and skills", symbol: "checkmark.circle",
                    word: "Connected", message: "Activity: Connected · Skills: Needs update"
                ) {
                    Button("Disconnect…") {}
                }
                AgentProfileRow(
                    name: "Personal account", kind: .claude, icon: icon, folderPath: "/work/p",
                    state: .checked(
                        .init(state: .signedIn, kindWord: "Subscription", email: "ada@example.com"),
                        at: Date(timeIntervalSince1970: 1_700_000_000)), home: "/work",
                    style: .compact, usage: Self.rings, perform: { _ in })
            }.padding(10)
        }
        // The row with two lines is for Settings, which is wide.
        try await Self.draw("agents-account", 560, 80) {
            AgentProfileRow(
                name: "Work", kind: .codex, icon: .fallback, folderPath: "/work/w",
                state: .notChecked, home: "/work", perform: { _ in }
            ).padding(10)
        }
        let snapshot = UsageSnapshot(
            providerID: .claude,
            windows: [
                UsageWindow(label: "5h", percent: 81, tokens: 120_000, resetsAt: nil),
                UsageWindow(label: "7d", percent: 42, tokens: 1_400_000, resetsAt: nil),
            ], costLine: "$12.40 this month", identity: "ada@example.com")
        for compact in [true, false] {
            for isFun in [false, true] {
                try await Self.draw(
                    "usage-\(compact ? "compact" : "full")\(isFun ? "-fun" : "")", 380, 330
                ) {
                    UsageProviderCardView(
                        card: .init(
                            snapshot: snapshot, observedAt: nil, isStale: false,
                            hasNetworkConsent: true), providerID: .claude, displayName: "Claude",
                        authPattern: .localZeroConfig, mode: .used, isRefreshing: false,
                        compact: compact,
                        ink: .settings(
                            theme: RafuThemeCatalog.indigo, palette: .color,
                            increasedContrast: false), connect: {}, account: .defaultAccount
                    ).environment(\.rafuFunMode, isFun).padding(8)
                }
            }
        }
    }

    // MARK: Notes

    @Test("Notes tools")
    func notes() async throws {
        let session = await Self.session()
        let card = CanvasCard(
            title: "Board flow", rect: .init(x: 0, y: 0, width: 420, height: 460),
            content: .note(snapshot: CanvasNotePictureTests.flow))
        var document = CanvasDocument(title: "Board")
        document.cards = [card]
        let board = CanvasBoardState(document: document)
        let resources = CanvasBoardResources(board: board, session: session)
        session.canvasResources[board.id] = resources
        let owner = UUID()
        resources.present(owner: owner)
        let buffer = try #require(resources.note(for: card))
        for change in [false, true] {
            if change {
                _ = buffer.agentChanges.write(
                    buffer.markdown.replacing("Codex", with: "Astra"),
                    by: CanvasNoteAgent(name: "Claude", cli: .claudeCode))
            }
            for isEditing in [false, true] {
                try await Self.draw(
                    "note\(change ? "-change" : "")\(isEditing ? "-edit" : "")", 440, 620
                ) {
                    CanvasNoteCard(
                        card: card, board: board, session: session, presentationID: owner,
                        isCurrentPresentation: true, scale: 1, showsInlineChrome: true
                    )
                    .environment(\.canvasNoteCovers, true)
                    .environment(\.canvasNoteFormatBar, true)
                    .environment(\.canvasNoteSampleEditing, isEditing)
                }
            }
        }
        try await Self.draw("note-covers", 380, 320) {
            CanvasNoteCoverGallery(model: CanvasNoteCoverGalleryModel(selected: nil) { _ in }) {}
                .padding(8)
        }
    }
}

private struct SweepMicrophone: MeetingsMicrophoneReading {
    func read() async -> MeetingsMicrophoneSummary {
        MeetingsMicrophoneSummary(name: "Studio Microphone", isHeadset: false)
    }
}
