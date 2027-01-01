import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_CARD_PICS=<folder>` draws the cards as they are
/// in the prototypes (`docs/plans/look-and-feel/terminals.html`, `board.html`),
/// one sheet for each theme, for a side-by-side picture. `<sheet>.json` has
/// the same cells for the prototype half. No window is on a screen.
@Suite("Pictures of the cards", .serialized)
@MainActor
struct CanvasCardPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_CARD_PICS"]

    struct Cell: Encodable {
        var label: String
        var x = 0.0
        var y = 0.0
        var w = 380.0
        var h = 200.0
        var agent: String? = "claude"
        var title = "Orb redesign"
        var model: String? = "Fable 5.2 · high"
        var state = "working"
        var time: String? = "4m"
        var cards = "stateEdge"
        var focus = "glow"
        var glass = "flat"
        var isFocused = false
        var isSelected = false
        var isHovered = false
        var isOtherFocused = false
        var fade: Double?
        /// The board moves: Real frost shows the Glass slab.
        var moves = false
        var html = ""
    }

    // MARK: Sheets

    @Test("Card, glass and focus", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func cards(_ theme: String) async throws {
        var cells: [Cell] = []
        for glass in ["flat", "glassSlab"] {
            let name = glass == "flat" ? "Flat" : "Glass slab"
            cells += [
                Cell(label: "\(name): working", glass: glass),
                Cell(
                    label: "\(name): needs approval", agent: "codex", title: "Astra review",
                    model: "gpt-6.3-astra · medium", state: "needs", time: nil, glass: glass),
                Cell(
                    label: "\(name): done, not read", agent: "agy", title: "Docs sweep",
                    model: "Gemini 3 Pro", state: "unread", time: "12m", glass: glass),
                Cell(
                    label: "\(name): stopped", agent: "grok", title: "Edge routing",
                    model: "grok-code", state: "stopped", time: nil, glass: glass),
            ]
        }
        cells += [
            Cell(label: "In focus (glow)", isFocused: true, isSelected: true),
            Cell(label: "Selected", isSelected: true),
            Cell(label: "Hover", isHovered: true),
            Cell(
                label: "In focus, needs approval", agent: "codex", title: "Astra review",
                model: "gpt-6.3-astra · medium", state: "needs", time: nil, isFocused: true,
                isSelected: true),
            Cell(label: "Narrow, at rest", w: 260),
            Cell(label: "Narrow, hover", w: 260, isHovered: true),
            Cell(
                label: "Narrow, needs approval", w: 260, agent: "codex", title: "Astra review",
                model: "gpt-6.3-astra", state: "needs", time: nil),
        ]
        try await draw("card", cells, columns: 4, theme: theme)
    }

    /// Real frost has no blur here: an off-screen picture omits it.
    @Test("Bent and frost", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func bentAndFrost(_ theme: String) async throws {
        for (glass, name) in [("bentScreen", "Bent"), ("realFrost", "Frost, blur not drawn")] {
            var cells = [
                Cell(label: "\(name): working", glass: glass),
                Cell(
                    label: "\(name): needs approval", agent: "codex", title: "Astra review",
                    model: "gpt-6.3-astra · medium", state: "needs", time: nil, glass: glass),
                Cell(
                    label: "\(name): done, not read", agent: "agy", title: "Docs sweep",
                    model: "Gemini 3 Pro", state: "unread", time: "12m", glass: glass),
                Cell(
                    label: "\(name): stopped", agent: "grok", title: "Edge routing",
                    model: "grok-code", state: "stopped", time: nil, glass: glass),
                Cell(
                    label: "\(name): failed", title: "Hook tests", state: "failed", time: nil,
                    glass: glass),
                Cell(label: "\(name): in focus", glass: glass, isFocused: true, isSelected: true),
                Cell(label: "\(name): selected", glass: glass, isSelected: true),
                Cell(label: "\(name): hover", glass: glass, isHovered: true),
                Cell(label: "\(name): narrow", w: 260, glass: glass),
                Cell(label: "\(name): large", w: 560, h: 420, glass: glass),
                Cell(label: "\(name): high", w: 300, h: 420, glass: glass),
            ]
            if glass == "realFrost" {
                cells.append(Cell(label: "Frost: the board moves", glass: glass, moves: true))
            }
            try await draw("terminals-\(glass)", cells, columns: 4, theme: theme)
        }
    }

    @Test("Card styles and focus", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func styles(_ theme: String) async throws {
        var cells: [Cell] = []
        for cards in ["quiet", "stateEdge"] {
            let name = cards == "quiet" ? "Quiet" : "State edge"
            let states: [(String, String, String, String, String?)] = [
                ("working", "claude", "Orb redesign", "Fable 5.2 · high", "4m"),
                ("needs", "codex", "Astra review", "gpt-6.3-astra · medium", nil),
                ("unread", "agy", "Docs sweep", "Gemini 3 Pro", "12m"),
                ("idle", "grok", "Edge routing", "grok-code", "1h"),
                ("failed", "claude", "Hook tests", "Fable 5.2 · high", nil),
                ("stopped", "grok", "Edge routing", "grok-code", nil),
            ]
            for state in states {
                cells.append(
                    Cell(
                        label: "\(name): \(state.0)", w: 340, h: 120, agent: state.1,
                        title: state.2, model: state.3, state: state.0, time: state.4,
                        cards: cards, focus: "plain"))
            }
        }
        for focus in ["glow", "spotlight", "plain"] {
            cells += [
                Cell(
                    label: "\(focus.capitalized): in focus", w: 340, h: 150, focus: focus,
                    isFocused: true),
                Cell(
                    label: "\(focus.capitalized): another card", w: 340, h: 150, agent: "agy",
                    title: "Docs sweep", model: "Gemini 3 Pro", state: "unread", time: "12m",
                    focus: focus, isOtherFocused: true),
            ]
        }
        cells.append(
            Cell(
                label: "Spotlight: another card that waits", w: 340, h: 150, agent: "codex",
                title: "Astra review", model: "gpt-6.3-astra · medium", state: "needs", time: nil,
                focus: "spotlight", isOtherFocused: true))
        try await draw("styles", cells, columns: 3, theme: theme)
    }

    @Test("A focus change", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func motion(_ theme: String) async throws {
        var cells: [Cell] = []
        for glass in ["glassSlab", "bentScreen", "realFrost"] {
            for (name, fade) in [("start", 0.0), ("middle", 0.5), ("end", 1)] {
                cells.append(
                    Cell(
                        label: "Focus arrives: \(name)", glass: glass, isFocused: true,
                        isSelected: true, fade: fade))
            }
        }
        try await draw("focus-change", Array(cells.prefix(3)), columns: 3, theme: theme)
        try await draw("terminals-focus-change", Array(cells.suffix(6)), columns: 3, theme: theme)
    }

    /// Real terminals and real empty faces on the real board.
    @Test("Faces", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func faces(_ theme: String) async throws {
        let store = OneResume()
        var parts = CanvasAgentResumes.Parts()
        parts.liveSessionID = { _, _ in nil }
        parts.hasFile = { _, _, _ in true }
        parts.terminals = { [] }
        parts.folder = { _ in "/work" }
        parts.locations = AgentHistoryLocations(
            claudeProjectsDirectory: URL(filePath: "/work"),
            codexHomeDirectory: URL(filePath: "/work"))
        let resumes = CanvasAgentResumes(store: store, parts: parts)
        try await CanvasAgentResumes.$override.withValue(resumes) {
            for glass in AppearanceUnfocusedTerminals.allCases {
                try await faces(theme, glass: glass, resumes: resumes, store: store)
            }
        }
    }

    private actor OneResume: ChatResumeStore {
        private var pointer: ChatResumePointer?
        func resumePointers(boardID: UUID) -> [ChatResumePointer] { pointer.map { [$0] } ?? [] }
        func save(_ pointer: ChatResumePointer) { self.pointer = pointer }
        func removeResumePointer(boardID: UUID, cardID: UUID, program: ChatProgram) {}
        func removeBoard(_ boardID: UUID) {}
    }

    private func faces(
        _ theme: String, glass: AppearanceUnfocusedTerminals, resumes: CanvasAgentResumes,
        store: OneResume
    ) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let mounted = try await MountedCardBoard(
            .init(cards: .stateEdge, focus: .glow, unfocused: glass), count: 7, theme: theme,
            size: CGSize(width: 1360, height: 1000), yarn: pictureYarnLook)
        defer { mounted.close() }
        let board = mounted.board
        let names = [
            "zsh", "Build", "Tests", "Edge routing", "Codex review", "Scratch", "Build log",
        ]
        try board.edit { document in
            for index in document.cards.indices { document.cards[index].title = names[index] }
            document.cards[3].startedBy = .user(.grokBuild)
            document.cards[5].content = .terminal(groupID: TerminalGroupID())
        }
        for (index, card) in board.cards.enumerated() {
            board.setRect(
                CanvasRect(
                    x: 24 + Double(index % 3) * 440, y: 40 + Double(index / 3) * 300,
                    width: 400, height: 250), for: card.id)
        }
        await store.save(
            ChatResumePointer(
                boardID: board.id.rawValue, cardID: board.cards[3].id.rawValue, program: .grokBuild,
                sessionID: "conv-1", folder: "/work", account: ChatResumePointer.defaultAccount,
                savedAt: Date()))
        await resumes.prepare(board: board.id, card: board.cards[3].id, program: .grokBuild)
        #expect(await mounted.settle { board.visibleSize.width > 0 })
        var viewport = CanvasViewport()
        viewport.scale = 1
        board.setViewport(viewport)
        for card in board.cards.prefix(3) + board.cards.suffix(1) {
            mounted.session.startCanvasTerminalCard(card.id, on: board.id)
        }
        #expect(
            await mounted.settle {
                board.cards.prefix(3).allSatisfy {
                    mounted.view($0)?.getTerminal().getCursorLocation().x ?? 0 > 0
                }
            })
        // No prompt of this Mac in a picture.
        for card in board.cards.prefix(3) {
            mounted.view(card)?.feed(text: "\u{1b}[2J\u{1b}[H" + Self.ansi("shell") + "\u{1b}[8m")
        }
        if case .terminal(let id) = board.cards[2].content {
            mounted.view(board.cards[2])?.send(txt: "exit 1\n")
            #expect(
                await mounted.settle {
                    mounted.session.terminal.terminalGroup(id)?.panes.first?.status == .exited
                })
        }
        mounted.view(board.cards[2])?.feed(
            text: "\u{1b}[0m\u{1b}[2J\u{1b}[H" + Self.ansi("shell") + "\u{1b}[?25l")
        if case .terminal(let id) = board.cards[6].content {
            mounted.session.canvasTerminalOwners[id] = CanvasID()
        }
        ChatStartRecords.shared.begin(
            board.cards[4].id, on: board.id, cli: .codex, instruction: nil, chosenLine: nil)
        ChatStartRecords.shared.giveUp(
            board.cards[4].id, reason: "Codex did not start. Its program is not on this Mac.")
        board.focus(board.cards[0].id)
        board.selection = []
        _ = await mounted.settle { false }
        try Self.capture(
            mounted.window, to: folder.appending(path: "faces-\(glass.rawValue)-\(theme).png"))
    }

    // MARK: Drawing

    private static let margin = 40.0

    private func draw(_ sheet: String, _ cells: [Cell], columns: Int, theme name: String)
        async throws
    {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        var cells = cells
        var (x, y, height, width, column) = (Self.margin, Self.margin, 0.0, 0.0, 0)
        for index in cells.indices {
            if column == columns {
                (x, column) = (Self.margin, 0)
                y += height + 50
                height = 0
            }
            cells[index].x = x
            cells[index].y = y
            cells[index].html = Self.html(cells[index].agent ?? "shell")
            x += cells[index].w + Self.margin
            width = max(width, x)
            height = max(height, cells[index].h)
            column += 1
        }
        let size = CGSize(width: width, height: y + height + Self.margin)
        let json = try JSONEncoder().encode(
            Sheet(width: size.width, height: size.height, cells: cells))
        try json.write(to: folder.appending(path: "\(sheet).json"))

        let root = FlippedView(frame: CGRect(origin: .zero, size: size))
        root.color = NSColor(theme.palette.editorBackground)
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.backgroundColor = NSColor(theme.palette.editorBackground)
        window.contentView = root
        defer {
            window.orderOut(nil)
            window.contentView = nil
            CanvasFocusMotion.slowdown = 1
        }
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("card-pictures"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        var boards: [(Cell, CanvasBoardState, CanvasCardID)] = []
        for cell in cells {
            let card = CanvasCard(
                title: cell.title, rect: .init(x: 0, y: 0, width: cell.w, height: cell.h),
                content: .terminal(groupID: TerminalGroupID()))
            var document = CanvasDocument(title: "Cards")
            document.cards = [card]
            let board = CanvasBoardState(document: document)
            if cell.fade == nil { Self.apply(cell, to: board, card.id) }
            let standIns = CanvasCardStandIns([
                card.id: .init(
                    cli: Self.cli(cell.agent), status: Self.status(cell.state), elapsed: cell.time,
                    settings: cell.model, isHovered: cell.isHovered,
                    content: AnyView(CardText(text: Self.text(cell.agent ?? "shell", theme))))
            ])
            let motion = CanvasBoardMotion()
            if cell.moves { motion.cardMoved(isHeld: true) }
            let view = NSHostingView(
                rootView: VStack(alignment: .leading, spacing: 0) {
                    Text(cell.label).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.palette.textMuted)
                        .frame(height: 24, alignment: .top)
                    CanvasCardShell(card: card, board: board, session: session)
                        .frame(width: cell.w, height: cell.h)
                }
                .padding(Self.margin)
                .environment(CanvasInteractionState())
                .environment(motion)
                .environment(standIns)
                .environment(\.canvasCardAppearance, Self.appearance(cell))
                .rafuTheme(theme)
                .rafuTypeScope()
                .environment(\.rafuMotionLevel, .full)
            )
            view.frame = CGRect(
                x: cell.x - Self.margin, y: cell.y - Self.margin - 24,
                width: cell.w + 2 * Self.margin, height: cell.h + 2 * Self.margin + 24)
            root.addSubview(view)
            boards.append((cell, board, card.id))
        }
        root.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let duration = 0.15
        let seconds = 6.0
        CanvasFocusMotion.slowdown = seconds / duration
        for (cell, board, id) in boards {
            guard let fade = cell.fade, fade > 0 else { continue }
            if fade == 1 { CanvasFocusMotion.slowdown = 0.01 }
            Self.apply(cell, to: board, id)
            root.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            CanvasFocusMotion.slowdown = seconds / duration
        }
        let isMotion = cells.contains { $0.fade != nil }
        try await Task.sleep(for: .seconds(isMotion ? seconds / 2 : 0.8))
        try Self.capture(window, to: folder.appending(path: "\(sheet)-\(name).png"))
    }

    private struct Sheet: Encodable {
        let width: Double
        let height: Double
        let cells: [Cell]
    }

    private final class FlippedView: NSView {
        var color = NSColor.clear
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            color.setFill()
            bounds.fill()
        }
    }

    /// The test draws its own views; no picture of the screen is taken.
    private static func capture(_ window: NSWindow, to url: URL) throws {
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    private static func apply(_ cell: Cell, to board: CanvasBoardState, _ id: CanvasCardID) {
        if cell.isSelected { board.selection = [id] }
        if cell.isFocused || cell.isOtherFocused {
            board.focusedCardID = cell.isFocused ? id : CanvasCardID()
            board.contentIsActive = true
        }
    }

    private static func appearance(_ cell: Cell) -> CanvasCardAppearance {
        CanvasCardAppearance(
            cards: AppearanceBoardCards(rawValue: cell.cards)!,
            focus: AppearanceBoardFocus(rawValue: cell.focus)!,
            unfocused: AppearanceUnfocusedTerminals(rawValue: cell.glass)!)
    }

    private static func cli(_ name: String?) -> ConductorCLIID? {
        switch name {
        case "claude": .claudeCode
        case "codex": .codex
        case "agy": .antigravity
        case "grok": .grokBuild
        default: nil
        }
    }

    private static func status(_ name: String) -> AgentCardStatus? {
        switch name {
        case "working": .working
        case "needs": .needsYou(.approval)
        case "unread": .doneUnread
        case "idle": .inactive
        case "failed": .failed
        case "stopped": .stopped
        default: nil
        }
    }

    // MARK: The text of the prototype

    /// Each run is a colour class of the prototype and its text.
    private static let lines: [String: [[(String, String)]]] = [
        "claude": [
            [("a", "⏺"), ("", " Read CanvasEdgeLayer.swift "), ("m", "(698 lines)")],
            [("a", "⏺"), ("", " The activity dot runs on a timeline")],
            [("", "  that exists only in a message.")],
            [("a", "⏺"), ("", " Update(CanvasEdgeLayer.swift)")],
            [("m", "  ⎿ "), ("o", "+12 "), ("m", "−3")],
            [],
            [("v", "✻"), ("", " Stitching… "), ("m", "(4m 12s)")],
        ],
        "codex": [
            [("m", "›"), ("", " review the edge routing change")], [],
            [("i", "•"), ("", " Ran git diff --stat")],
            [("m", "  └ 3 files changed")], [],
            [("i", "•"), ("", " I must run the focused tests")],
            [("", "  before I can confirm the change.")],
        ],
        "agy": [
            [("m", ">"), ("", " sweep docs/references")], [],
            [("o", "✓"), ("", " 4 notes updated")],
            [("m", "  canvas-interaction.md …")], [],
            [("", "Done. Two questions are in the note.")],
        ],
        "grok": [
            [("m", "❯"), ("", " fix the edge routing near frames")], [],
            [("i", "◆"), ("", " Edited CanvasEdgeLayer.swift")],
            [("i", "◆"), ("", " 2 tests pass")], [], [("m", "Session ended.")],
        ],
        "shell": [
            [("o", "rafu "), ("i", "main "), ("m", "❯"), ("", " ./script/test.sh")],
            [("m", "Building for debugging…")],
            [("m", "[412/412] Compiling RafuApp")],
            [("", "Test run with 2 184 tests passed")],
            [("m", "after 41.3 seconds.")],
        ],
    ]

    private static func html(_ name: String) -> String {
        lines[name]!.map { line in
            line.map { part in
                let text = part.1.replacingOccurrences(of: ">", with: "&gt;")
                return part.0.isEmpty ? text : "<span class=\"\(part.0)\">\(text)</span>"
            }.joined()
        }.joined(separator: "\n")
    }

    private static func ansi(_ name: String) -> String {
        let codes = ["o": "32", "i": "34", "m": "90"]
        return lines[name]!.map { line in
            line.map { part in
                codes[part.0].map { "\u{1b}[\($0)m\(part.1)\u{1b}[0m" } ?? part.1
            }.joined()
        }.joined(separator: "\r\n") + "\r\n"
    }

    private static func text(_ name: String, _ theme: RafuTheme) -> AttributedString {
        let palette = theme.palette
        let colors = [
            "a": palette.accent, "m": palette.textMuted, "o": palette.success, "i": palette.info,
            "v": Color(NSColor(rafuHex: theme.ui.violet ?? theme.ui.accent)),
        ]
        var result = AttributedString()
        for (index, line) in lines[name]!.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            for part in line {
                var run = AttributedString(part.1)
                run.foregroundColor = colors[part.0] ?? palette.textPrimary
                result += run
            }
        }
        return result
    }

    private struct CardText: View {
        @Environment(\.rafuTheme) private var theme
        @Environment(\.canvasTerminalOpacity) private var opacity
        let text: AttributedString

        var body: some View {
            Text(text).font(.system(size: 12, design: .monospaced)).lineSpacing(4.5)
                .fixedSize()
                .padding(CanvasCardMetrics.terminalInset)
                .padding(.top, 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // As the live terminal on a card with Real frost.
                .background(theme.palette.editorBackground.opacity(opacity < 1 ? opacity : 0))
        }
    }
}
