import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_ZOOM_PICS=<folder>` draws the real board at a
/// medium and a far zoom with the cards of the prototype
/// (`docs/plans/look-and-feel/board.html`), and the + list of the side panel.
/// "Edge routing" and "New agent" are real stopped cards with no terminal, as
/// after a restart of Rafu. No terminal and no program starts.
@Suite("Pictures of a zoomed-out board", .serialized)
@MainActor
struct CanvasMediumZoomPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_ZOOM_PICS"]
    private nonisolated static let themes = ["indigo", "khadi"]

    private static let agents: [MountedFieldBoard.Agent] = [
        .init(
            name: "Rafu orb redesign", cli: .claudeCode, status: .working,
            rect: .init(x: 40, y: 60, width: 440, height: 300), line: "Stitching the edge layer"),
        .init(
            name: "Astra review", cli: .codex, status: .needsYou(.approval),
            rect: .init(x: 604, y: 70, width: 380, height: 292), line: "Asks to run a test"),
        .init(
            name: "Docs sweep", cli: .antigravity, status: .doneUnread,
            rect: .init(x: 40, y: 470, width: 400, height: 250), line: "4 notes updated"),
        .init(
            name: "Theme check", cli: .codex, status: .inactive,
            rect: .init(x: 40, y: 800, width: 400, height: 250), line: "6 themes pass"),
    ]

    private static let stopped = CanvasCard(
        title: "Edge routing", rect: .init(x: 1064, y: 70, width: 280, height: 292),
        content: .terminal(groupID: TerminalGroupID()), startedBy: .user(.grokBuild))
    private static let new = CanvasCard(
        title: "New agent", rect: .init(x: 520, y: 800, width: 280, height: 250),
        content: .terminal(groupID: TerminalGroupID()), startedBy: .user(.antigravity))
    private static let wide = CanvasCard(
        title: "Edge routing", rect: .init(x: 40, y: 70, width: 520, height: 320),
        content: .terminal(groupID: TerminalGroupID()), startedBy: .user(.grokBuild))

    private static var others: [CanvasCard] {
        get throws {
            [
                CanvasCard(
                    title: "Plan", rect: .init(x: 520, y: 480, width: 230, height: 240),
                    content: .note(
                        snapshot: "- [x] a\n- [x] b\n- [x] c\n- [ ] Floating field\n- [ ] e")),
                CanvasCard(
                    title: "Message path", rect: .init(x: 830, y: 480, width: 300, height: 240),
                    content: .mermaid(source: "flowchart LR\n  A --> B")),
                CanvasCard(
                    title: "Board prototype", rect: .init(x: 1190, y: 480, width: 330, height: 240),
                    content: .web(
                        destination: try CanvasWebDestination("http://127.0.0.1:8765/board/"))),
                CanvasCard(
                    title: "zsh", rect: .init(x: 880, y: 800, width: 280, height: 250),
                    content: .terminal(groupID: TerminalGroupID())),
                CanvasCard(
                    title: "orb.png", rect: .init(x: 1240, y: 800, width: 280, height: 250),
                    content: .image(path: "docs/images/orb.png")),
            ]
        }
    }

    private func save(_ bitmap: NSBitmapImageRep, _ name: String) throws {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: folder.appending(path: "\(name).png"))
    }

    private func draw(
        _ theme: String, _ name: String, scale: Double, cards: AppearanceBoardCards,
        agents: [MountedFieldBoard.Agent] = agents, extra: [CanvasCard],
        size: CGSize = .init(width: 640, height: 520), selects: Bool = true
    ) async throws {
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { _, _ in nil }
        parts.file = { _, _, _ in URL(filePath: "/dev/null") }
        parts.lastWrite = { _ in Date(timeIntervalSinceNow: -7_300) }
        parts.terminals = { [] }
        let store = MemoryResumeStore()
        let resumes = CanvasAgentResumes(store: store, parts: parts)
        let mounted = MountedFieldBoard(
            .init(cards: cards, focus: .glow), agents, extra: extra, theme: theme, size: size,
            standsIn: true, motion: .calm)
        defer { mounted.close() }
        let board = mounted.board
        for card in extra {
            guard let cli = card.startedBy?.cli, let provider = AgentHookProvider(cli: cli) else {
                continue
            }
            let program = ChatProgram(provider)
            if program == .grokBuild {
                await store.save(
                    ChatResumePointer(
                        boardID: board.id.rawValue, cardID: card.id.rawValue, program: program,
                        sessionID: "s-1", folder: "/tmp",
                        account: ChatResumePointer.defaultAccount, savedAt: .distantPast))
            }
            await resumes.waitForRows(of: board.id)
            await resumes.prepareLastActivity(board: board.id, card: card.id, program: program)
        }
        var viewport = CanvasViewport()
        viewport.scale = scale
        (viewport.x, viewport.y) = (15, 64)
        await mounted.rest()
        board.setViewport(viewport)
        if selects, let plan = board.cards.first(where: { $0.title == "Plan" }) {
            board.select([plan.id])
        }
        for _ in 0..<4 { await mounted.rest() }
        // The views read the conversations only while they draw in this task:
        // a small step of the zoom and of the width draws the cards again.
        try CanvasAgentResumes.$override.withValue(resumes) {
            viewport.scale += 0.002
            board.refreshResources { document in
                for index in document.cards.indices { document.cards[index].rect.width += 1 }
            }
            board.setViewport(viewport)
            try save(mounted.bitmap(), "\(name)-\(theme)")
        }
    }

    @Test("Medium and far zoom", .enabled(if: folder != nil), arguments: themes)
    func zooms(_ theme: String) async throws {
        let extra = try [Self.stopped, Self.new] + Self.others
        try await draw(theme, "medium-edge", scale: 0.38, cards: .stateEdge, extra: extra)
        try await draw(theme, "medium-quiet", scale: 0.38, cards: .quiet, extra: extra)
        try await draw(theme, "far-edge", scale: 0.18, cards: .stateEdge, extra: extra)
        try await draw(theme, "farther-edge", scale: 0.1, cards: .stateEdge, extra: extra)
        try await draw(
            theme, "stopped-large", scale: 0.48, cards: .stateEdge, agents: [],
            extra: [Self.wide], size: .init(width: 640, height: 280), selects: false)
    }

    @Test("The + list with its keys", .enabled(if: folder != nil), arguments: themes)
    func list(_ theme: String) throws {
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        for (name, scale) in [("list", 1.0), ("list-large", 1.3)] {
            let size = CGSize(width: 360 * scale, height: 330 * scale)
            let window = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: resolved.isDark ? .darkAqua : .aqua)
            let view = NSHostingView(
                rootView: ChatPanelAddList(isFull: false, choose: { _ in }, dismiss: {})
                    .rafuTypeScope(scale)
                    .rafuTheme(resolved)
                    .frame(width: size.width, height: size.height)
                    .background(resolved.palette.elevatedBackground))
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                    pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                    bitsPerPixel: 0))
            bitmap.size = size
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try save(bitmap, "\(name)-\(theme)")
        }
    }
}
