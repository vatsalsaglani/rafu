import AppKit
import RafuCore
import SwiftUI

/// The mixed colours of a card for one theme. Made one time for each theme,
/// so that a card does no colour arithmetic in its body.
nonisolated struct CanvasCardPalette: Equatable, Sendable {
    let isDark: Bool
    let restBorder: Color
    let hoverBorder: Color
    let accent: Color
    /// The colour of a card that waits for the user. The warning colour of the
    /// theme; where that is too near to the accent (the focus colour), with
    /// more of the error colour in it.
    let attention: Color
    let attentionBorder: Color
    let attentionFill: Color
    let glass: CanvasGlassTint
    let bent: CanvasBentTint
    let frost: CanvasFrostTint
    let strip: CanvasApprovalInk
    private let tints: [ConductorCLIID: ChatTone]
    private let base: Base

    private struct Base: Equatable, Sendable {
        let accent, border, strong, secondary, working, attention, failed, done, quiet: ChatTone
    }

    init(theme: RafuTheme) {
        let ui = theme.ui
        let background = ChatTone(hex: ui.editorBackground)
        let text = ChatTone(hex: ui.textPrimary)
        let border = ChatTone(hex: ui.borderSubtle)
        let strong = ChatTone(hex: ui.borderStrong ?? ui.textSecondary)
        let accent = ChatTone(hex: ui.accent)
        func mark(_ hex: String) -> ChatTone {
            ChatTone(hex: hex).readable(on: background, text: text)
        }
        let error = mark(ui.error ?? RafuTheme.defaultErrorHex)
        let attention = Self.distinct(
            mark(ui.warning ?? RafuTheme.defaultWarningHex), from: accent, toward: error)
        isDark = theme.isDark
        self.accent = accent.color
        restBorder = border.mixed(with: strong, 0.26).color
        hoverBorder = border.mixed(with: strong, 0.60).color
        self.attention = attention.color
        attentionBorder = border.mixed(with: attention, 0.70).color
        attentionFill = attention.color.opacity(0.20)
        glass = CanvasGlassTint(theme: theme)
        bent = CanvasBentTint(theme: theme)
        frost = CanvasFrostTint(theme: theme)
        frostFill = background.color.opacity(frost.opacity)
        strip = CanvasApprovalInk(ui: ui, attention: attention)
        base = Base(
            accent: accent, border: border, strong: strong,
            secondary: mark(ui.textSecondary), working: mark(ui.info ?? RafuTheme.defaultInfoHex),
            attention: attention, failed: error,
            done: mark(ui.success ?? RafuTheme.defaultSuccessHex),
            quiet: mark(ui.textMuted ?? ui.textSecondary))
        // The same colours as in the chat.
        tints = Dictionary(
            uniqueKeysWithValues: [ConductorCLIID.claudeCode, .codex, .antigravity, .grokBuild]
                .map { ($0, mark(ChatAgentTint.hex(for: $0, ui: ui, isDark: theme.isDark))) })
    }

    /// The card's own colour over the blur of Real frost.
    let frostFill: Color

    func agent(_ cli: ConductorCLIID?) -> Color { agentTone(cli).color }

    func state(_ status: AgentCardStatus) -> Color { stateTone(status).color }

    func border(of status: AgentCardStatus?, isStateFace: Bool = false) -> Color {
        base.border
            .mixed(with: status.map(stateTone) ?? base.strong, isStateFace ? 0.70 : 0.30).color
    }

    /// The border of a card with the glow: the accent, with some of the agent.
    func glowBorder(_ cli: ConductorCLIID?) -> Color {
        guard cli != nil else { return accent }
        return agentTone(cli).mixed(with: base.accent, 0.82).color
    }

    func haloBorder(_ cli: ConductorCLIID?) -> Color {
        base.border.mixed(with: agentTone(cli), 0.60).color
    }

    /// The second colour of the state line, which goes to nothing at the right.
    func edgeMiddle(_ status: AgentCardStatus, _ cli: ConductorCLIID?) -> Color {
        stateTone(status).mixed(with: agentTone(cli), 0.45).color
    }

    private func agentTone(_ cli: ConductorCLIID?) -> ChatTone {
        cli.flatMap { tints[$0] } ?? base.secondary
    }

    private func stateTone(_ status: AgentCardStatus) -> ChatTone {
        switch status {
        case .working, .background: base.working
        case .needsYou: base.attention
        case .failed: base.failed
        case .doneUnread, .done: base.done
        case .inactive, .stopped: base.quiet
        }
    }

    // MARK: Distance of two colours

    /// Two colours this far from each other (CIE 1976) read as two colours,
    /// also as thin lines on two cards.
    static let distinctDistance = 22.0

    static func distinct(_ tone: ChatTone, from other: ChatTone, toward target: ChatTone)
        -> ChatTone
    {
        for step in 0...10 {
            let mixed = tone.mixed(with: target, Double(step) / 10)
            if mixed.distance(to: other) >= distinctDistance { return mixed }
        }
        return target
    }

    // MARK: Cache

    private struct Key: Hashable {
        let colors: [String?]
        let isDark: Bool
    }
    @MainActor private static var cache: [Key: CanvasCardPalette] = [:]

    @MainActor static func of(_ theme: RafuTheme) -> CanvasCardPalette {
        let ui = theme.ui
        let key = Key(
            colors: [
                ui.appBackground, ui.editorBackground, ui.elevatedBackground, ui.textPrimary,
                ui.textSecondary, ui.textMuted, ui.accent, ui.borderSubtle, ui.borderStrong,
                ui.error, ui.warning, ui.info, ui.success, ui.remoteIndicator, ui.violet,
                theme.editor.background, theme.editor.foreground, theme.git?.modified,
                theme.git?.conflict,
            ], isDark: theme.isDark)
        if let cached = cache[key] { return cached }
        // A person who edits a theme makes many palettes.
        if cache.count >= 24 { cache.removeAll() }
        let palette = CanvasCardPalette(theme: theme)
        cache[key] = palette
        return palette
    }
}

/// The tints of the glass slab.
///
/// The header is drawn by SwiftUI, so its light is behind the text. The text
/// of a terminal is in an opaque view, so the light and the shade lie over it,
/// and each has a limit: a text colour with a contrast of 4.5:1 keeps it, and
/// a colour below that does not get paler.
nonisolated struct CanvasGlassTint: Equatable, Sendable {
    /// Behind the header, from the top edge to the body.
    let headerTop: ChatTone
    let headerBottom: ChatTone
    /// White over the top of the body.
    let light: Double
    /// `shadeTone` over the bottom of the body, where text can be.
    let shade: Double
    let shadeTone: ChatTone
    /// The shade in the last points at the edges, where no text is.
    let rim: Double
    /// The fine light line at the top edge, and the rest of that line.
    let edgeTop: Double
    let edgeSide: Double

    static let textContrast = 4.5

    /// `strength` below 1 leaves room for another tint over the same text.
    init(theme: RafuTheme, strength: Double = 1) {
        let ui = theme.ui
        let isDark = theme.isDark
        let white = ChatTone(red: 1, green: 1, blue: 1)
        let background = ChatTone(hex: theme.editor.background)
        let texts = Self.terminalTexts(theme).map { ChatTone(hex: $0) }
        shadeTone =
            isDark
            ? ChatTone(red: 0, green: 0, blue: 0)
            : ChatTone(red: 70 / 255, green: 55 / 255, blue: 25 / 255)
        light =
            strength
            * Self.limit(isDark ? 0.14 : 0.28, of: white, texts: texts, background: background)
        shade =
            strength
            * Self.limit(
                isDark ? 0.24 : 0.09, of: shadeTone, texts: texts, background: background)
        rim = isDark ? 0.36 : 0.17
        edgeTop = isDark ? 0.20 : 1
        edgeSide = isDark ? 0.045 : 0.22
        // The header text is above its light, so it does not get paler, but
        // its background gets lighter.
        let headerTexts = [ui.textPrimary, ui.textSecondary].map { ChatTone(hex: $0) }
        func strongest(_ part: Double, of surface: (Double) -> ChatTone) -> ChatTone {
            var part = part
            while part > 0.001,
                headerTexts.contains(where: {
                    $0.contrast(with: surface(part))
                        < min(Self.textContrast, $0.contrast(with: background))
                })
            {
                part *= 0.9
            }
            return surface(part > 0.001 ? part : 0)
        }
        let bottom = strongest(light) { background.mixed(with: white, $0) }
        let slab = isDark ? ChatTone(hex: ui.elevatedBackground).mixed(with: white, 0.19) : white
        headerBottom = bottom
        headerTop = strongest(1) { bottom.mixed(with: slab, $0) }
    }

    /// The colours that a program writes normal text with.
    static func terminalTexts(_ theme: RafuTheme) -> [String] {
        let ui = theme.ui
        return [
            theme.editor.foreground, ui.textMuted, ui.textSecondary, ui.error, ui.success,
            ui.warning, theme.git?.modified, ui.info, theme.git?.conflict, ui.remoteIndicator,
        ].compactMap(\.self)
    }

    /// The largest part of `tint`, at most `wanted`, that keeps each text
    /// readable when it lies over the text and its background.
    static func limit(
        _ wanted: Double, of tint: ChatTone, texts: [ChatTone], background: ChatTone
    ) -> Double {
        let steps = 100
        var kept = 0.0
        for step in 1...steps {
            let part = wanted * Double(step) / Double(steps)
            let surface = background.mixed(with: tint, part)
            let isReadable = texts.allSatisfy {
                $0.mixed(with: tint, part).contrast(with: surface)
                    >= min(textContrast, $0.contrast(with: background))
            }
            guard isReadable else { return kept }
            kept = part
        }
        return kept
    }
}

nonisolated extension ChatTone {
    /// The CIE 1976 distance of two colours.
    func distance(to other: ChatTone) -> Double {
        let (a, b) = (lab, other.lab)
        return
            ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1)
            + (a.2 - b.2) * (a.2 - b.2)).squareRoot()
    }

    private var lab: (Double, Double, Double) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        func part(_ value: Double) -> Double {
            value > 0.008856 ? cbrt(value) : 7.787 * value + 16 / 116
        }
        let (r, g, b) = (linear(red), linear(green), linear(blue))
        let x = part((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505)
        let y = part(0.2126 * r + 0.7152 * g + 0.0722 * b)
        let z = part((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089)
        return (116 * y - 16, 500 * (x - y), 200 * (y - z))
    }
}
