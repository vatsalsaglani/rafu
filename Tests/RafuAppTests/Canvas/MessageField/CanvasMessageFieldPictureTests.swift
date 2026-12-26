import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_FIELD_PICS=<folder>` draws the real board view
/// with the cards of the prototype (`docs/plans/look-and-feel/board.html`).
/// Each agent is a sample; no terminal and no program starts.
@Suite("Pictures of the message field", .serialized)
@MainActor
struct CanvasMessageFieldPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_FIELD_PICS"]
    private nonisolated static let themes = ["indigo", "khadi"]

    private static let size = CGSize(width: 1200, height: 760)
    private static let full: CanvasCardAppearance = .init(
        cards: .stateEdge, focus: .glow, unfocused: .flat, showsMessageField: true,
        showsMascot: true)

    private struct Lines: View {
        let lines: [String]
        var strip: CanvasApprovalStripContent?
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced)).lineSpacing(4.5)
                    .fixedSize()
                    .padding(CanvasCardMetrics.terminalInset)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let strip { CanvasApprovalStripBar(content: strip, openTerminal: {}) }
            }
        }
    }

    private static func agents(codex: AgentCardStatus = .needsYou(.approval))
        -> [MountedFieldBoard.Agent]
    {
        let request = CanvasAgentRequest(kind: .command, command: "swift test --filter CanvasEdge")
        let strip = CanvasApprovalStripContent.resolve(
            request: request, decision: nil, asks: true,
            columns: CanvasApprovalStripContent.columns(cardWidth: 380))
        return [
            .init(
                name: "Rafu orb redesign", cli: .claudeCode, status: .working,
                rect: .init(x: 40, y: 60, width: 440, height: 300), elapsed: "4m",
                settings: "Fable 5.2 · high",
                content: AnyView(
                    Lines(lines: [
                        "⏺ Read CanvasEdgeLayer.swift (698 lines)",
                        "⏺ The activity dot runs on a timeline that",
                        "  exists only while a message travels.", "",
                        "✻ Stitching… (4m 12s · ↑ 8.1k tokens)",
                    ]))),
            .init(
                name: "Astra review", cli: .codex, status: codex,
                rect: .init(x: 604, y: 70, width: 380, height: 292),
                settings: "gpt-6.3-astra · medium",
                content: AnyView(
                    Lines(
                        lines: [
                            "› review the edge routing change", "", "• Ran git diff --stat",
                            "  └ 3 files changed, 41 insertions(+)", "",
                            "• I must run the focused tests",
                        ], strip: codex == .needsYou(.approval) ? strip : nil))),
            .init(
                name: "Edge routing", cli: .grokBuild, status: .stopped,
                rect: .init(x: 1064, y: 70, width: 280, height: 292)),
            .init(
                name: "Docs sweep", cli: .antigravity, status: .doneUnread,
                rect: .init(x: 40, y: 470, width: 400, height: 250), elapsed: "12m",
                settings: "Gemini 3 Pro",
                content: AnyView(
                    Lines(lines: ["> sweep docs/references for old names", "", "✓ 4 notes updated"])
                )
            ),
        ]
    }

    private static let extra = [
        CanvasCard(
            title: "Plan", rect: .init(x: 520, y: 480, width: 230, height: 240),
            content: .note(snapshot: "- [x] Card header icons\n- [ ] Floating message field"))
    ]

    private func mount(
        _ theme: String, _ look: CanvasCardAppearance = full, scale: Double = 0.75,
        codex: AgentCardStatus = .needsYou(.approval), empty: Bool = false,
        motion: RafuMotionLevel = .full, size: CGSize = size
    ) async -> MountedFieldBoard {
        let mounted = MountedFieldBoard(
            look, empty ? [] : Self.agents(codex: codex), extra: empty ? [] : Self.extra,
            theme: theme, size: size, standsIn: true, motion: motion)
        if let card = mounted.board.cards.first, !empty {
            mounted.conversations.fixture(card.id).settings = ChatAgentSettings(
                program: .claudeCode, model: "fable", effort: "high")
        }
        await mounted.rest()
        var viewport = CanvasViewport()
        viewport.scale = scale
        viewport.x = scale < 0.25 ? 460 : 15
        viewport.y = scale < 0.25 ? 220 : 30
        mounted.board.setViewport(viewport)
        await mounted.rest()
        return mounted
    }

    private func save(_ mounted: MountedFieldBoard, _ name: String) throws {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try #require(mounted.bitmap().representation(using: .png, properties: [:]))
        try data.write(to: folder.appending(path: "\(name).png"))
    }

    @Test("The field and the mascot", .enabled(if: folder != nil), arguments: themes)
    func field(_ theme: String) async throws {
        for (name, index, codex) in [
            ("fit", 0, AgentCardStatus.done), ("asks", 1, .needsYou(.approval)),
            ("stopped", 2, .done), ("done", 3, .done),
        ] {
            let mounted = await mount(theme, codex: codex, motion: .calm)
            defer { mounted.close() }
            let card = mounted.board.cards[index].id
            mounted.model.open(card)
            mounted.field.address(card)
            await mounted.rest()
            if name == "fit" { try save(mounted, "fit-\(theme)") }
            try save(mounted, "\(name)-\(theme)")
        }
    }

    @Test("The list of the agents", .enabled(if: folder != nil), arguments: themes)
    func menu(_ theme: String) async throws {
        let mounted = await mount(theme, codex: .needsYou(.approval), motion: .calm)
        defer { mounted.close() }
        mounted.model.open(mounted.board.cards[0].id)
        mounted.field.address(mounted.board.cards[0].id)
        await mounted.rest()
        mounted.field.isMenuOpen = true
        await mounted.rest()
        try save(mounted, "menu-\(theme)")
    }

    @Test("Far zoom", .enabled(if: folder != nil), arguments: themes)
    func far(_ theme: String) async throws {
        for (name, scale) in [("far", 0.18), ("farther", 0.1)] {
            let mounted = await mount(theme, scale: scale, motion: .calm)
            defer { mounted.close() }
            mounted.model.open(mounted.board.cards[0].id)
            mounted.field.address(mounted.board.cards[0].id)
            await mounted.rest()
            try save(mounted, "\(name)-\(theme)")
        }
    }

    @Test("Empty Ensembles", .enabled(if: folder != nil), arguments: themes)
    func empty(_ theme: String) async throws {
        for (name, state, field) in [
            ("pocket", AppearanceBoardEmptyState.pocket, true), ("thread", .thread, true),
            ("pocket-no-field", .pocket, false), ("plain", .plain, false),
        ] {
            var look = Self.full
            look.emptyState = state
            look.showsMessageField = field
            let mounted = await mount(theme, look, scale: 1, empty: true, motion: .calm)
            defer { mounted.close() }
            try save(mounted, "\(name)-\(theme)")
        }
    }

    @Test("A walk: start, middle, end", .enabled(if: folder != nil), arguments: themes)
    func walk(_ theme: String) async throws {
        CanvasMascotLayer.slowdown = 8
        defer { CanvasMascotLayer.slowdown = 1 }
        let mounted = await mount(theme, codex: .done)
        defer { mounted.close() }
        mounted.model.open(mounted.board.cards[0].id)
        mounted.field.address(mounted.board.cards[0].id)
        // Six seconds in all.
        for (name, wait) in [("start", 400), ("middle", 2_400), ("end", 4_500)] {
            try await Task.sleep(for: .milliseconds(wait))
            try save(mounted, "walk-\(name)-\(theme)")
        }
    }
}
