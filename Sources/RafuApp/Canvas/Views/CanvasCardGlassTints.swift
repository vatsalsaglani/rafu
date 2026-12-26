import SwiftUI

// The tints of Bent screen and Real frost for one theme. They follow the rule
// of the Glass slab (`CanvasGlassTint`): a text colour with a contrast of
// 4.5:1 keeps it, and a colour below that does not get paler.

/// Bent screen: shade at the left and the right side, as on a cylinder.
nonisolated struct CanvasBentTint: Equatable, Sendable {
    /// The light of the header and of the first lines, and the shade of the
    /// last ones. Weaker than on the slab, because the sides add to them.
    let vertical: CanvasGlassTint
    /// The shade at the side edges, where no text is.
    let rim: Double
    /// The most shade where text can be.
    let side: Double
    /// The light down the middle, over the body and behind the header.
    let center: Double
    /// Behind the header at the top edge.
    let headerTop: ChatTone
    /// The dark line along the lower edge.
    let edgeBottom = 0.18

    /// The part of the width that has the shade of one side.
    static let sidePart = 0.15
    /// No text is nearer to a side than this.
    static let margin = 14.0

    init(theme: RafuTheme) {
        let isDark = theme.isDark
        let vertical = CanvasGlassTint(theme: theme, strength: 0.35)
        let white = ChatTone(red: 1, green: 1, blue: 1)
        let background = ChatTone(hex: theme.editor.background)
        let texts = CanvasGlassTint.terminalTexts(theme).map { ChatTone(hex: $0) }
        let headerTexts = [theme.ui.textPrimary, theme.ui.textSecondary].map { ChatTone(hex: $0) }
        let steps = [0, 0.5, 1]

        // In the body the tints lie over the text and its background.
        func bodyKeeps(_ across: ChatTone, _ amount: Double) -> Bool {
            texts.allSatisfy { text in
                let minimum = min(CanvasGlassTint.textContrast, text.contrast(with: background))
                return [(white, vertical.light), (vertical.shadeTone, vertical.shade)].allSatisfy {
                    down, most in
                    steps.allSatisfy { x in
                        steps.allSatisfy { y in
                            func tinted(_ tone: ChatTone) -> ChatTone {
                                tone.mixed(with: across, amount * x).mixed(with: down, most * y)
                            }
                            return tinted(text).contrast(with: tinted(background)) >= minimum
                        }
                    }
                }
            }
        }
        // In the header they lie behind the text, on `surface`.
        func headerKeeps(_ surface: ChatTone, _ across: ChatTone, _ amount: Double) -> Bool {
            headerTexts.allSatisfy { text in
                text.contrast(with: surface.mixed(with: across, amount))
                    >= min(CanvasGlassTint.textContrast, text.contrast(with: background))
            }
        }
        func most(_ wanted: Double, _ keeps: (Double) -> Bool) -> Double {
            (0..<50).lazy.map { wanted * Double(50 - $0) / 50 }.first(where: keeps) ?? 0
        }
        self.vertical = vertical
        rim = isDark ? 0.34 : 0.11
        let light = isDark ? 0.05 : 0.28
        let bottom = vertical.headerBottom
        let shade = most(rim * 0.8) {
            bodyKeeps(vertical.shadeTone, $0) && headerKeeps(bottom, vertical.shadeTone, $0)
        }
        // The same light in both parts: another one shows a line between them.
        let middle = most(light) { bodyKeeps(white, $0) && headerKeeps(bottom, white, $0) }
        let top = most(1) {
            let surface = bottom.mixed(with: vertical.headerTop, $0)
            return headerKeeps(surface, vertical.shadeTone, shade)
                && headerKeeps(surface, white, middle)
        }
        side = shade
        center = middle
        headerTop = bottom.mixed(with: vertical.headerTop, top)
    }

    /// From the left edge to the right edge of a card.
    func stops(width: Double) -> [Gradient.Stop] {
        let shade = vertical.shadeTone.color
        let margin = min(Self.margin / max(width, 1), Self.sidePart * 0.9)
        let text = min(side, rim * (1 - margin / Self.sidePart))
        let left: [Gradient.Stop] = [
            .init(color: shade.opacity(rim), location: 0),
            .init(color: shade.opacity(text), location: margin),
            .init(color: shade.opacity(0), location: Self.sidePart),
            .init(color: .white.opacity(0), location: Self.sidePart),
        ]
        return left + [.init(color: .white.opacity(center), location: 0.5)]
            + left.reversed().map { .init(color: $0.color, location: 1 - $0.location) }
    }
}

/// Real frost: how much of the card's own colour lies over the blurred board.
nonisolated struct CanvasFrostTint: Equatable, Sendable {
    /// The opacity of the card's colour, and of the terminal's own background.
    /// SwiftTerm paints the background of inverse text with it too.
    let opacity: Double
    /// White behind the header, and over the first lines.
    let headerLight: Double
    let light: Double
    let edgeTop: Double
    let edgeSide: Double

    /// The colour behind the card can be this much nearer to white or to black
    /// than the board. Blurred links and dots give at most 0.1. Through a
    /// Frosted window on Strong 28 % of the desktop reaches the board (20 % in a
    /// light theme), and the tint in the blur takes about 40 % of that away.
    static let behind = 0.2

    init(theme: RafuTheme) {
        let isDark = theme.isDark
        headerLight = isDark ? 0.033 : 0.225
        light = min(headerLight, CanvasGlassTint(theme: theme).light * 0.4)
        edgeTop = isDark ? 0.16 : 0.9
        edgeSide = isDark ? 0.048 : 0.27
        // The part of the prototype, or more where the text needs it.
        var opacity = isDark ? 0.50 : 0.58
        while opacity < 1, !Self.isReadable(theme: theme, opacity: opacity, light: light) {
            opacity += 0.01
        }
        self.opacity = min(1, opacity)
    }

    /// What a text is on: `mark` over the board, with the light on both.
    static func contrasts(theme: RafuTheme, opacity: Double, light: Double)
        -> [(contrast: Double, solid: Double)]
    {
        let white = ChatTone(red: 1, green: 1, blue: 1)
        let black = ChatTone(red: 0, green: 0, blue: 0)
        let background = ChatTone(hex: theme.editor.background)
        let texts = (CanvasGlassTint.terminalTexts(theme) + [theme.ui.textPrimary])
            .map { (text: ChatTone(hex: $0), fill: background) }
        // SwiftTerm draws inverse text with the inverted colours, and only the
        // fill has the opacity.
        let inverse = (
            text: ChatTone(hex: theme.editor.foreground).inverted, fill: background.inverted
        )
        var result: [(Double, Double)] = []
        for (text, fill) in texts + [inverse] {
            for board in [
                background, background.mixed(with: white, behind),
                background.mixed(with: black, behind),
            ] {
                for light in [0, light] {
                    let surface = board.mixed(with: fill, opacity).mixed(with: white, light)
                    result.append(
                        (
                            text.mixed(with: white, light).contrast(with: surface),
                            text.contrast(with: fill)
                        ))
                }
            }
        }
        return result
    }

    private static func isReadable(theme: RafuTheme, opacity: Double, light: Double) -> Bool {
        contrasts(theme: theme, opacity: opacity, light: light).allSatisfy {
            $0.contrast >= min(CanvasGlassTint.textContrast, $0.solid)
        }
    }
}

nonisolated extension ChatTone {
    /// The colour that SwiftTerm uses for inverse text.
    var inverted: ChatTone { ChatTone(red: 1 - red, green: 1 - green, blue: 1 - blue) }
}
