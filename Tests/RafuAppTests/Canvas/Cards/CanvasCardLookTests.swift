import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The look of an Ensemble card")
struct CanvasCardLookTests {
    private typealias Look = CanvasCardLook
    private static let slab = CanvasCardAppearance(
        cards: .stateEdge, focus: .glow, unfocused: .glassSlab)

    @Test("No option chosen: no glass, no glow, no dim, no colour line")
    func defaults() {
        let plain = CanvasCardAppearance()
        for status in [AgentCardStatus.working, .done, .stopped, .failed, nil] {
            let look = Look.resolve(plain, card: .init(status: status))
            #expect(look == Look())
        }
        #expect(CanvasCardAppearance(AppearanceValues()) == plain)
        let focused = Look.resolve(plain, card: .init(status: .working, isFocused: true))
        #expect(focused.border == .focused)
        #expect(focused.focusEffect == .none)
    }

    @Test("One border: focus wins, then a wait for the user, then selection")
    func border() {
        func border(_ card: Look.Card, _ cards: AppearanceBoardCards = .quiet) -> Look.Border {
            Look.resolve(.init(cards: cards), card: card).border
        }
        let waits = AgentCardStatus.needsYou(.approval)
        #expect(border(.init(status: waits, isFocused: true, isSelected: true)) == .focused)
        #expect(border(.init(status: waits, isSelected: true)) == .attention)
        #expect(border(.init(status: .working, isSelected: true, isHovering: true)) == .selected)
        #expect(border(.init(status: .working), .stateEdge) == .state)
        #expect(border(.init(status: .working, isHovering: true)) == .hover)
        #expect(border(.init(status: nil), .stateEdge) == .rest)
    }

    @Test("Glass is only on a live terminal without the keyboard, and weaker on a card that waits")
    func glass() {
        func glass(
            _ card: Look.Card, transparency: Bool = false, contrast: Bool = false
        ) -> Look.Glass {
            Look.resolve(
                Self.slab, card: card, reduceTransparency: transparency, increaseContrast: contrast
            ).glass
        }
        #expect(glass(.init(status: .working)) == .slab)
        #expect(glass(.init(status: nil)) == .slab)
        #expect(glass(.init(status: .needsYou(.input))) == .awake)
        #expect(glass(.init(status: .working, isFocused: true)) == .none)
        #expect(glass(.init(isTerminal: false)) == .none)
        #expect(glass(.init(isLive: false)) == .none)
        #expect(glass(.init(status: .working), transparency: true) == .none)
        #expect(glass(.init(status: .working), contrast: true) == .none)
    }

    @Test("Spotlight dims the other cards, never one that waits for the user")
    func spotlight() {
        let appearance = CanvasCardAppearance(focus: .spotlight)
        #expect(
            Look.resolve(appearance, card: .init(status: .working, isFocused: true)).focusEffect
                == .halo)
        #expect(
            Look.resolve(appearance, card: .init(status: .done, isAnotherCardFocused: true))
                .isDimmed)
        #expect(!Look.resolve(appearance, card: .init(status: .done)).isDimmed)
        let waits = Look.Card(status: .needsYou(.approval), isAnotherCardFocused: true)
        #expect(!Look.resolve(appearance, card: waits).isDimmed)
        let done = Look.Card(status: .done, isAnotherCardFocused: true)
        #expect(!Look.resolve(appearance, card: done, increaseContrast: true).isDimmed)
    }

    @Test("State edge drops the word only when nothing asks for the user")
    func words() {
        func word(_ status: AgentCardStatus, _ cards: AppearanceBoardCards) -> Bool {
            Look.resolve(.init(cards: cards), card: .init(status: status)).showsStateWord
        }
        for status in [AgentCardStatus.working, .done, .doneUnread, .inactive, .stopped] {
            #expect(word(status, .quiet))
            #expect(!word(status, .stateEdge))
            // The glyph then has the state: an arc or a symbol.
            #expect(status == .working || status.symbolName != nil)
        }
        for status in [AgentCardStatus.needsYou(.approval), .needsYou(.input), .failed] {
            #expect(word(status, .stateEdge))
        }
        let contrast = Look.resolve(
            Self.slab, card: .init(status: .working), increaseContrast: true)
        #expect(contrast.showsStateEdge)
        #expect(!contrast.tintsHeader)
    }

    @Test("The model shows on a wide card, and with the pointer on a narrower one")
    func modelText() {
        func text(_ width: Double, _ scale: Double = 1, _ active: Bool = false)
            -> CanvasCardMetrics.ModelText
        { CanvasCardMetrics.modelText(width: width, scale: scale, isActive: active) }
        #expect(text(480) == .shown)
        #expect(text(340) == .reserved)
        #expect(text(340, 1, true) == .shown)
        #expect(text(260, 1, true) == .absent)
        #expect(text(480, 0.5) == .absent)
    }

    @Test("A key press shows a focus change at once; Calm and Off have no fade")
    func motion() {
        #expect(CanvasFocusMotion.resolve(.full, duration: 0.14, isKeyboard: false) != nil)
        #expect(CanvasFocusMotion.resolve(.full, duration: 0.14, isKeyboard: true) == nil)
        #expect(CanvasFocusMotion.resolve(.calm, duration: 0.14, isKeyboard: false) == nil)
        #expect(CanvasFocusMotion.resolve(.off, duration: 0.14, isKeyboard: false) == nil)
    }

    @Test("The page offers and stores only the values that are built")
    func builtValues() {
        let field = AppearanceOption.boardUnfocusedTerminals.field
        #expect(
            field.kind
                == .choice([
                    .init(raw: "flat", title: "Flat"),
                    .init(raw: "glassSlab", title: "Glass slab"),
                ]))
        var values = AppearanceValues()
        #expect(field.write(&values, .text("glassSlab")))
        #expect(!field.write(&values, .text("bentScreen")))
        #expect(!field.write(&values, .text("realFrost")))
        #expect(values.boardUnfocusedTerminals == .glassSlab)
        #expect(AppearanceBoardFocus.built == AppearanceBoardFocus.allCases)
    }

    @Test("A shell shows a glyph for its state, with the number of a failed exit")
    func shellState() {
        typealias Mark = CanvasShellStateMark.Mark
        #expect(Mark.resolve(status: .live, exitCode: nil) == nil)
        #expect(Mark.resolve(status: .stopped, exitCode: nil) == Mark(symbol: "stop.circle"))
        #expect(Mark.resolve(status: .exited, exitCode: 0) == Mark(symbol: "xmark.circle"))
        #expect(
            Mark.resolve(status: .exited, exitCode: 130)
                == Mark(symbol: "xmark.circle", code: "130"))
        for (status, code) in [(0, 0), (768, 3), (9, 137)] as [(Int32, Int32)] {
            #expect(WorkspaceTerminalController.exitCode(waitStatus: status) == code)
        }
        #expect(CanvasTerminalCard.exitedText(code: 1) == "Shell exited, exit code 1")
        #expect(CanvasTerminalCard.exitedText(code: nil) == "Shell exited")
    }

    @Test("The start button is one word; the full access of a Codex conversation stays on it")
    func startWords() {
        func word(_ cli: ConductorCLIID, resumes: Bool, full: Bool = false) -> String {
            CanvasAgentStartText.shortTitle(resumes: resumes, cli: cli, hasFullAccess: full)
        }
        #expect(word(.claudeCode, resumes: true) == "Resume")
        #expect(word(.claudeCode, resumes: false) == "Start")
        #expect(word(.codex, resumes: true, full: true) == "Resume (Full access)")
        #expect(word(.codex, resumes: false, full: true) == "Start")
    }

    @Test("The waiting messages keep their number and their reason in the tooltip")
    @MainActor
    func messagesTooltip() {
        let deliver = CanvasWaitingMessagesButton.tooltip(count: 1, agent: "Grok", fails: false)
        #expect(deliver.hasPrefix(AntigravityMessageNudge.badgeText(count: 1)))
        #expect(deliver.contains("Rafu types it only when Grok waits at an empty prompt."))
        #expect(
            CanvasWaitingMessagesButton.tooltip(count: 2, agent: "Grok", fails: true)
                .contains("Open the terminal"))
    }
}

@Suite("The colours of an Ensemble card in each theme")
@MainActor
struct CanvasCardPaletteTests {
    nonisolated static let themes = RafuThemeChoice.allCases.filter { $0 != .system }

    private func theme(_ name: RafuThemeChoice) -> RafuTheme {
        RafuThemeCatalog.resolved(choice: name, systemScheme: .dark)
    }

    @Test("Glass keeps 4.5:1 for each text colour that has it", arguments: themes)
    func glassContrast(_ name: RafuThemeChoice) {
        let theme = theme(name)
        let glass = CanvasGlassTint(theme: theme)
        let background = ChatTone(hex: theme.editor.background)
        let white = ChatTone(red: 1, green: 1, blue: 1)
        #expect(glass.light > 0.02)
        #expect(glass.shade > 0.02)
        for hex in CanvasGlassTint.terminalTexts(theme) {
            let text = ChatTone(hex: hex)
            let minimum = min(4.5, text.contrast(with: background)) - 0.001
            for (tint, part) in [(white, glass.light), (glass.shadeTone, glass.shade)] {
                for step in 1...4 {
                    let part = part * Double(step) / 4
                    #expect(
                        text.mixed(with: tint, part)
                            .contrast(with: background.mixed(with: tint, part)) >= minimum,
                        "\(name) \(hex) \(part)")
                }
            }
        }
        for hex in [theme.ui.textPrimary, theme.ui.textSecondary] {
            let text = ChatTone(hex: hex)
            let minimum = min(4.5, text.contrast(with: background)) - 0.001
            #expect(text.contrast(with: glass.headerTop) >= minimum)
            #expect(text.contrast(with: glass.headerBottom) >= minimum)
        }
    }

    @Test("Amber is far from the focus colour, and reads on the card", arguments: themes)
    func attention(_ name: RafuThemeChoice) {
        let theme = theme(name)
        let palette = CanvasCardPalette.of(theme)
        let amber = tone(palette.attention)
        let accent = ChatTone(hex: theme.ui.accent)
        #expect(amber.distance(to: accent) >= CanvasCardPalette.distinctDistance - 0.5)
        #expect(amber.contrast(with: ChatTone(hex: theme.ui.editorBackground)) >= 3)
        #expect(tone(palette.attentionBorder).distance(to: accent) >= 16)
    }

    @Test("Each state colour is a readable mark on the card", arguments: themes)
    func stateMarks(_ name: RafuThemeChoice) {
        let theme = theme(name)
        let palette = CanvasCardPalette.of(theme)
        let background = ChatTone(hex: theme.ui.editorBackground)
        for status in [
            AgentCardStatus.working, .needsYou(.input), .failed, .doneUnread, .done, .inactive,
            .stopped,
        ] {
            #expect(tone(palette.state(status)).contrast(with: background) >= 2.95)
        }
        for cli in [ConductorCLIID.claudeCode, .codex, .antigravity, .grokBuild] {
            #expect(tone(palette.agent(cli)).contrast(with: background) >= 2.95)
        }
        #expect(CanvasCardPalette.of(theme) == palette)
    }

    private func tone(_ color: Color) -> ChatTone {
        let value = NSColor(color).usingColorSpace(.sRGB)!
        return ChatTone(
            red: value.redComponent, green: value.greenComponent, blue: value.blueComponent)
    }
}
