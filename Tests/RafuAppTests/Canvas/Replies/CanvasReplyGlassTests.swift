import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Replies on the board: the glass")
@MainActor
struct CanvasReplyGlassTests {
    private nonisolated static let themes = RafuThemeChoice.allCases.filter { $0 != .system }

    @Test("Which surface a fact gives")
    func forms() {
        typealias Facts = CanvasReplyGlass.Facts
        let table: [(Facts, CanvasReplyGlass.Form, CanvasReplyGlass.Form)] = [
            (Facts(), .apple, .apple),
            (Facts(hasAppleGlass: false), .apple, .material),
            (Facts(mode: .slips), .apple, .material),
            (Facts(), .material, .material),
            (Facts(), .solid, .solid),
            (Facts(reduceTransparency: true), .apple, .solid),
            (Facts(increaseContrast: true), .apple, .solid),
            (Facts(movement: .board), .apple, .solid),
            (Facts(movement: .card), .apple, .solid),
            (Facts(hasAppleGlass: false, movement: .board), .material, .solid),
            (Facts(reduceTransparency: true, mode: .slips), .material, .solid),
        ]
        for (facts, standard, form) in table {
            #expect(CanvasReplyGlass.resolve(facts, standard: standard) == form, "\(facts)")
        }
        #expect(CanvasReplyGlass.standard == .apple)
    }

    /// The words above each surface of the theme, and above the rest of a mark
    /// that the blur leaves. A text that has less contrast on the solid surface
    /// needs only what it has there.
    @Test(
        "The words keep 4.5:1 above the board in each theme", arguments: themes,
        [CanvasReplyMode.flow, .slips])
    func contrast(choice: RafuThemeChoice, mode: CanvasReplyMode) throws {
        let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
        let palette = theme.palette
        let surfaces = try [
            palette.appBackground, palette.editorBackground, palette.elevatedBackground,
            palette.cardBackground, palette.selection, palette.hover, palette.chipBackground,
        ].map(tone)
        let marks =
            try [palette.accent, palette.error, palette.warning, palette.success, palette.info]
            .map(tone)
            + [ChatTone(red: 1, green: 1, blue: 1), ChatTone(red: 0, green: 0, blue: 0)]
        let boards =
            surfaces + surfaces.flatMap { surface in marks.map { surface.mixed(with: $0, 0.2) } }
        let agents: [ConductorCLIID?] = [nil, .claudeCode, .codex, .antigravity, .grokBuild]
        let tints =
            agents.map { CanvasReplyTint(theme: theme, agent: $0, mode: mode) }
            + [CanvasReplySurface.Edge.pair, .question, .problem].map {
                CanvasReplyTint(theme: theme, agent: nil, edge: $0, mode: mode)
            }
        for tint in tints {
            for (name, text) in [("text", tint.text), ("small text", tint.smallText)] {
                let solid = text.contrast(
                    with: tint.surface.mixed(with: tint.agent, tint.agentPart))
                let worst = try #require(
                    boards.map { text.contrast(with: tint.background(over: $0)) }.min())
                #expect(
                    worst >= min(4.5, solid) - 0.01,
                    "\(theme.name), \(mode), \(name): \(worst):1 of \(solid):1")
                #expect(solid >= 4.5, "\(theme.name), \(name): \(solid):1 on the solid surface")
            }
        }
    }

    @Test(
        "The glass stays glass, and the tint starts at the parts of the prototype",
        arguments: themes)
    func parts(choice: RafuThemeChoice) {
        let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
        let flow = CanvasReplyTint(theme: theme, agent: .codex)
        #expect(flow.surfacePart >= (theme.isDark ? 0.24 : 0.22))
        #expect(flow.surfacePart < 0.9, "\(theme.name): \(flow.surfacePart)")
        #expect(flow.agentPart == (theme.isDark ? 0.09 : 0.07))
        let slips = CanvasReplyTint(theme: theme, agent: .codex, mode: .slips)
        #expect(slips.surfacePart >= (theme.isDark ? 0.60 : 0.66))
        #expect(slips.agentPart == 0)

        // One fill gives the same colour as the two.
        let board = ChatTone(hex: theme.ui.appBackground)
        let one = board.mixed(with: flow.fill.tone, flow.fill.opacity)
        #expect(one.distance(to: flow.background(over: board)) < 0.01)
    }

    private func tone(_ color: Color) throws -> ChatTone {
        let color = try #require(NSColor(color).usingColorSpace(.sRGB))
        try #require(color.alphaComponent == 1)
        return ChatTone(
            red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
    }
}
