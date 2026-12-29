import Foundation
import RafuCore

/// What the surface of a slip and of the sheet is made of. Pure.
nonisolated enum CanvasReplyGlass {
    enum Form: Equatable, Sendable {
        /// The glass of macOS 26 and later.
        case apple
        /// A SwiftUI material with a fill in the colour of the theme.
        case material
        case solid
    }

    struct Facts: Equatable, Sendable {
        var hasAppleGlass = true
        var reduceTransparency = false
        var increaseContrast = false
        var movement = CanvasBoardMovement.none
        var mode = CanvasReplyMode.flow
    }

    /// The form of the app for Flow. Change it only here: `.material` when the
    /// glass does not show the terminals behind it or does not follow the shape,
    /// and `.solid` when no blur is wanted.
    static let standard = Form.apple

    static func resolve(_ facts: Facts, standard: Form = standard) -> Form {
        guard standard != .solid, !facts.reduceTransparency, !facts.increaseContrast,
            facts.movement == .none
        else { return .solid }
        // Slips are the quiet choice on each version of macOS.
        guard standard == .apple, facts.hasAppleGlass, facts.mode == .flow else {
            return .material
        }
        return .apple
    }
}

/// The colour in the glass, and the colours of the words on it.
///
/// It starts with the parts of the prototype. The part of the surface colour goes
/// up until the words keep a contrast of 4.5:1 above each colour of `behind(_:)`.
/// The blur and the light of the system glass are not in this calculation.
nonisolated struct CanvasReplyTint: Equatable, Sendable {
    static let textContrast = 4.5
    /// How much of a mark (a link, a border, a line of text) the blur leaves, and
    /// how far the board can be from its own colour. The rule of Real frost.
    static let behindPart = CanvasFrostTint.behind

    let surface: ChatTone
    /// The colour of the agent, or of the state for a question and a problem.
    let agent: ChatTone
    let surfacePart: Double
    let agentPart: Double
    let text: ChatTone
    /// The one line of a slip, the time and the small words.
    let smallText: ChatTone

    init(
        theme: RafuTheme, agent: ConductorCLIID?, edge: CanvasReplySurface.Edge = .agent,
        mode: CanvasReplyMode = .flow
    ) {
        let ui = theme.ui
        let isDark = theme.isDark
        surface = ChatTone(hex: ui.elevatedBackground)
        text = ChatTone(hex: ui.textPrimary)
        smallText = ChatTone(hex: ui.textSecondary).mixed(with: text, 0.75)
        self.agent =
            switch edge {
            case .agent: Self.tone(of: agent, theme: theme)
            case .pair: surface
            case .question: ChatTone(hex: ui.warning ?? RafuTheme.defaultWarningHex)
            case .problem: ChatTone(hex: ui.error ?? RafuTheme.defaultErrorHex)
            }
        let wanted: Double
        switch mode {
        case .flow:
            wanted = isDark ? 0.24 : 0.22
            agentPart = edge == .pair ? 0 : isDark ? 0.09 : 0.07
        case .slips:
            wanted = isDark ? 0.60 : 0.66
            agentPart = 0
        }
        let behind = Self.behind(theme)
        var part = wanted
        while part < 1,
            !Self.isReadable(
                [text, smallText], on: surface, part: part, tint: (self.agent, agentPart),
                behind: behind)
        {
            part += 0.01
        }
        surfacePart = min(part, 1)
    }

    // MARK: Cache

    private struct Key: Hashable {
        let colors: [String?]
        let isDark: Bool
        let agent: ConductorCLIID?
        let edge: CanvasReplySurface.Edge
        let mode: CanvasReplyMode
    }
    @MainActor private static var cache: [Key: CanvasReplyTint] = [:]

    /// The look at the contrast is too much work for a view body.
    @MainActor static func of(
        _ theme: RafuTheme, agent: ConductorCLIID?, edge: CanvasReplySurface.Edge = .agent,
        mode: CanvasReplyMode
    ) -> CanvasReplyTint {
        let ui = theme.ui
        let key = Key(
            colors: [
                ui.appBackground, ui.editorBackground, ui.elevatedBackground, ui.cardBackground,
                ui.hover, ui.selection, ui.chipBackground, ui.textPrimary, ui.textSecondary,
                ui.accent, ui.borderStrong, ui.error, ui.warning, ui.success, ui.info,
                ui.remoteIndicator, ui.violet,
            ] + [theme.editor.background] + CanvasGlassTint.terminalTexts(theme),
            isDark: theme.isDark, agent: agent, edge: edge, mode: mode)
        if let cached = cache[key] { return cached }
        // A person who edits a theme makes many tints.
        if cache.count >= 64 { cache.removeAll() }
        let tint = CanvasReplyTint(theme: theme, agent: agent, edge: edge, mode: mode)
        cache[key] = tint
        return tint
    }

    /// The two fills as one: the surface colour, and the agent colour over it.
    var fill: (tone: ChatTone, opacity: Double) {
        let opacity = 1 - (1 - surfacePart) * (1 - agentPart)
        guard opacity > 0 else { return (surface, 0) }
        return (surface.mixed(with: agent, agentPart / opacity), opacity)
    }

    /// What the words are on when `board` is behind the glass.
    func background(over board: ChatTone) -> ChatTone {
        Self.background(over: board, surface, surfacePart, (agent, agentPart))
    }

    /// The colours of the theme that can be behind: each surface, and each surface
    /// with the rest of a mark in it.
    static func behind(_ theme: RafuTheme) -> [ChatTone] {
        let ui = theme.ui
        let surfaces = [
            ui.appBackground, theme.editor.background, ui.editorBackground, ui.elevatedBackground,
            ui.cardBackground, ui.hover, ui.selection, ui.chipBackground,
        ].compactMap(\.self).map { ChatTone(hex: $0) }
        let marks =
            ([
                ui.textPrimary, ui.accent, ui.borderStrong, ui.error, ui.warning, ui.success,
                ui.info,
            ].compactMap(\.self)
            + CanvasGlassTint.terminalTexts(theme)).map { ChatTone(hex: $0) }
            + [ConductorCLIID.claudeCode, .codex, .antigravity, .grokBuild]
            .map { tone(of: $0, theme: theme) }
            + [ChatTone(red: 1, green: 1, blue: 1), ChatTone(red: 0, green: 0, blue: 0)]
        return surfaces
            + surfaces.flatMap { surface in
                marks.map { surface.mixed(with: $0, behindPart) }
            }
    }

    private static func tone(of cli: ConductorCLIID?, theme: RafuTheme) -> ChatTone {
        let ui = theme.ui
        return ChatTone(
            hex: cli.map { ChatAgentTint.hex(for: $0, ui: ui, isDark: theme.isDark) }
                ?? ui.textSecondary)
    }

    private static func background(
        over board: ChatTone, _ surface: ChatTone, _ part: Double,
        _ tint: (tone: ChatTone, part: Double)
    ) -> ChatTone {
        board.mixed(with: surface, part).mixed(with: tint.tone, tint.part)
    }

    /// A text that has less contrast on the solid surface needs no more than that.
    private static func isReadable(
        _ texts: [ChatTone], on surface: ChatTone, part: Double,
        tint: (tone: ChatTone, part: Double), behind: [ChatTone]
    ) -> Bool {
        texts.allSatisfy { text in
            let solid = text.contrast(with: background(over: surface, surface, 1, tint))
            let minimum = min(textContrast, solid)
            return behind.allSatisfy {
                text.contrast(with: background(over: $0, surface, part, tint)) >= minimum
            }
        }
    }
}
