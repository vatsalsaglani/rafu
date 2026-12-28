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

    @Test("A zoomed-out card keeps its state border, and selection or the keyboard is a ring")
    func zoomedOut() {
        for card in [
            Look.Card(isLive: false, status: .working, isFocused: true),
            Look.Card(isLive: false, status: .working, isSelected: true),
        ] {
            let look = Look.resolve(.init(cards: .stateEdge), card: card)
            #expect(look.border == .state)
            #expect(look.showsRing)
        }
        #expect(!Look.resolve(.init(), card: .init(isLive: false, status: .working)).showsRing)
        #expect(!Look.resolve(.init(), card: .init(isSelected: true)).showsRing)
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
        #expect(glass(.init(status: .needsYou(.input))) == .slab)
        for style in [AppearanceUnfocusedTerminals.glassSlab, .bentScreen, .realFrost] {
            let waits = Look.resolve(
                .init(unfocused: style), card: .init(status: .needsYou(.input)))
            #expect(waits.isAwake)
            #expect(waits.glassStrength < 0.5)
            #expect(!Look.resolve(.init(unfocused: style), card: .init(status: .working)).isAwake)
        }
        #expect(glass(.init(status: .working, isFocused: true)) == .none)
        #expect(glass(.init(isTerminal: false)) == .none)
        #expect(glass(.init(isLive: false)) == .none)
        #expect(glass(.init(status: .working), transparency: true) == .none)
        #expect(glass(.init(status: .working), contrast: true) == .none)
    }

    @Test("Bent and frost: flat with the keyboard, far away, and with the macOS settings")
    func bentAndFrost() {
        for (style, expected) in [
            (AppearanceUnfocusedTerminals.bentScreen, Look.Glass.bent), (.realFrost, .frost),
        ] {
            func glass(_ card: Look.Card, _ transparency: Bool = false, _ contrast: Bool = false)
                -> Look.Glass
            {
                Look.resolve(
                    .init(unfocused: style), card: card, reduceTransparency: transparency,
                    increaseContrast: contrast
                ).glass
            }
            #expect(glass(.init(status: .working)) == expected)
            #expect(glass(.init(status: .working, isFocused: true)) == .none)
            #expect(glass(.init(isTerminal: false)) == .none)
            #expect(glass(.init(isLive: false)) == .none)
            #expect(glass(.init(status: .working), true) == .none)
            #expect(glass(.init(status: .working), false, true) == .none)
        }
    }

    @Test("Frost blurs at rest; a card over a card is solid in both forms")
    func frostForms() {
        func glass(
            _ form: CanvasFrostForm, _ movement: CanvasBoardMovement, over: Bool = false
        ) -> Look.Glass {
            var appearance = CanvasCardAppearance(unfocused: .realFrost)
            appearance.frostForm = form
            return Look.resolve(
                appearance, card: .init(liesOverACard: over, movement: movement)
            ).glass
        }
        #expect(CanvasCardAppearance().frostForm == .atRest)
        #expect(glass(.atRest, .none) == .frost)
        #expect(glass(.atRest, .board) == .movingFrost)
        #expect(glass(.always, .board) == .frost)
        for form in [CanvasFrostForm.atRest, .always] {
            #expect(glass(form, .card) == .movingFrost)
            for movement in [CanvasBoardMovement.none, .board, .card] {
                #expect(glass(form, movement, over: true) == .slab)
            }
        }
        // While it moves the user sees the slab.
        let moving = Look.resolve(
            .init(unfocused: .realFrost), card: .init(movement: .board))
        #expect(moving.slabOpacity == 1)
        #expect(moving.frostOpacity == 0)
    }

    @Test("Only a card in front of another one is solid")
    func overlap() {
        func card(_ x: Double, content: CanvasCardContent? = nil) -> CanvasCard {
            CanvasCard(
                title: "", rect: .init(x: x, y: 0, width: 100, height: 100),
                content: content ?? .terminal(groupID: TerminalGroupID()))
        }
        let cards = [card(0), card(50), card(150), card(400)]
        // The third card starts where the second one ends: they do not overlap.
        #expect(
            cards.map { CanvasCardOverlap.liesOverACard($0, in: cards) }
                == [false, true, false, false])
    }

    @Test("The bow bends the top and the bottom, and leaves the header and the terminal")
    func bow() {
        for (width, height) in [(480.0, 320.0), (380, 200), (260, 160), (900, 900), (300, 1200)] {
            let bow = CanvasCardMetrics.bow(width: width, height: height)
            #expect(bow > 3)
            #expect(bow <= height * 0.034)
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let path = CanvasBentOutline(bow: bow).path(in: rect)
            #expect(path.boundingRect.insetBy(dx: -0.01, dy: -0.01).contains(rect))
            #expect(!path.contains(CGPoint(x: 2, y: 1)))
            #expect(path.contains(CGPoint(x: width / 2, y: 1)))
            // The mark of the agent, and the last button.
            #expect(path.contains(CGPoint(x: 18, y: 8.2)))
            #expect(path.contains(CGPoint(x: width - 18, y: 8.2)))
            // The square corners of the terminal and of a strip below it.
            let end = height - CanvasCardMetrics.bentBodyInset(width: width, height: height)
            #expect(path.contains(CGPoint(x: 0.5, y: end - 0.5)))
            #expect(path.contains(CGPoint(x: width - 0.5, y: end - 0.5)))
            #expect(
                CanvasCardClip(radius: 12, isBent: true).path(in: rect) == Path(rect))
        }
        #expect(CanvasCardMetrics.bow(width: 20, height: 300) == 0)
        #expect(CanvasCardMetrics.terminalInset(.flat) == CanvasCardMetrics.terminalInset)
    }

    @Test("The Fun mode stitch follows the curve of a bent card")
    func bentStitch() throws {
        let flat = CanvasStitchThread.thread(width: 400, middle: 10, radius: 12, bow: 0)
        #expect(flat.boundingRect == CGRect(x: 12, y: 10, width: 376, height: 0))
        let bent = CanvasStitchThread.thread(width: 400, middle: 10, radius: 12, bow: 8)
        #expect(bent.trimmedPath(from: 0, to: 0.0001).boundingRect.minY > 17)
        let middle = try #require(bent.trimmedPath(from: 0, to: 0.5).currentPoint)
        #expect(abs(middle.x - 200) < 1)
        #expect(abs(middle.y - 10) < 0.1)
    }

    @Test("The board says that it moves, and is at rest a short time after the last step")
    @MainActor
    func boardMotion() async {
        let motion = CanvasBoardMotion(restDelay: .milliseconds(30))
        func rest() async {
            for _ in 0..<500 where motion.movement != .none {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        #expect(motion.movement == .none)
        motion.boardMoved()
        #expect(motion.movement == .board)
        await rest()
        #expect(motion.movement == .none)

        motion.cardMoved(isHeld: true)
        #expect(motion.movement == .card)
        // The pointer holds the card still, for longer than the delay.
        try? await Task.sleep(for: .milliseconds(120))
        #expect(motion.movement == .card)
        motion.boardMoved()
        #expect(motion.movement == .card)
        motion.cardMoved(isHeld: false)
        await rest()
        #expect(motion.movement == .none)
        motion.boardMoved()
        motion.stop()
        #expect(motion.movement == .none)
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
                    .init(raw: "bentScreen", title: "Bent screen"),
                    .init(raw: "realFrost", title: "Real frost · experimental"),
                ]))
        var values = AppearanceValues()
        for style in AppearanceUnfocusedTerminals.allCases {
            #expect(field.write(&values, .text(style.rawValue)))
            #expect(values.boardUnfocusedTerminals == style)
        }
        #expect(!field.write(&values, .text("other")))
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
        let deliver = CanvasWaitingMessagesButton.tooltip(count: 1, agent: "Grok", problem: nil)
        #expect(deliver.hasPrefix(AntigravityMessageNudge.badgeText(count: 1)))
        #expect(deliver.contains("Rafu types it only when Grok waits at an empty prompt."))
        let refused = CanvasWaitingMessagesButton.tooltip(
            count: 2, agent: "Grok", problem: "The terminal did not take the line.")
        #expect(
            refused
                == "2 messages wait. Not delivered. The terminal did not take the line. Click to try again."
        )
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

    /// The tints as Core Animation puts them over a bent card, at each place.
    @Test("Bent screen keeps 4.5:1 for each text colour that has it", arguments: themes)
    func bentContrast(_ name: RafuThemeChoice) {
        let theme = theme(name)
        let bent = CanvasBentTint(theme: theme)
        let background = ChatTone(hex: theme.editor.background)
        let white = ChatTone(red: 1, green: 1, blue: 1)
        #expect(bent.rim > 0.1)
        #expect(bent.side > 0.005)
        #expect(bent.center > 0.005)
        let stops = bent.stops(width: 480)
        #expect(stops.map(\.location) == stops.map(\.location).sorted())
        let sides = [(bent.vertical.shadeTone, bent.side), (white, bent.center)]
        let downs = [(white, bent.vertical.light), (bent.vertical.shadeTone, bent.vertical.shade)]
        for hex in CanvasGlassTint.terminalTexts(theme) {
            let text = ChatTone(hex: hex)
            let minimum = min(4.5, text.contrast(with: background)) - 0.001
            for side in sides {
                for down in downs {
                    for step in 0...16 {
                        let (x, y) = (Double(step % 4) / 3, Double(step / 4) / 4)
                        func tinted(_ tone: ChatTone) -> ChatTone {
                            tone.mixed(with: side.0, side.1 * x).mixed(with: down.0, down.1 * y)
                        }
                        #expect(
                            tinted(text).contrast(with: tinted(background)) >= minimum - 0.05,
                            "\(name) \(hex) \(x) \(y)")
                    }
                }
            }
        }
        for hex in [theme.ui.textPrimary, theme.ui.textSecondary] {
            let text = ChatTone(hex: hex)
            let minimum = min(4.5, text.contrast(with: background)) - 0.001
            for surface in [bent.headerTop, bent.vertical.headerBottom] {
                #expect(text.contrast(with: surface) >= minimum)
                #expect(
                    text.contrast(with: surface.mixed(with: white, bent.center)) >= minimum)
                let shaded = surface.mixed(with: bent.vertical.shadeTone, bent.side)
                #expect(text.contrast(with: shaded) >= minimum)
            }
        }
    }

    @Test("Real frost keeps 4.5:1, also for inverse text", arguments: themes)
    func frostContrast(_ name: RafuThemeChoice) {
        let theme = theme(name)
        let frost = CanvasFrostTint(theme: theme)
        // Never less of the card's colour than the prototype, and still see-through.
        #expect(frost.opacity >= (theme.isDark ? 0.5 : 0.58))
        #expect(frost.opacity < 0.9)
        let all = CanvasFrostTint.contrasts(
            theme: theme, opacity: frost.opacity, light: frost.light)
        #expect(all.count >= 6 * 3)
        for (contrast, solid) in all {
            #expect(contrast >= min(4.5, solid) - 0.001, "\(name)")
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
