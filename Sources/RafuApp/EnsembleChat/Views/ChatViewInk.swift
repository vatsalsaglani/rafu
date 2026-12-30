import RafuCore
import SwiftUI

/// The colours of a view in a reply, for one theme, look and agent program.
/// Each text colour is readable (4.5:1) on each surface that the view can have,
/// also in a theme of a user: a colour that is not gets closer to the text
/// colour in small steps.
nonisolated struct ChatViewInk: Equatable, Sendable {
    static let textContrast = 4.5

    /// The surface below the head and at the top edge. They differ in Tint only.
    let surface: ChatTone
    let surfaceTop: ChatTone
    let border: ChatTone
    let borderWidth: CGFloat
    /// The thin line between rows, and behind a bar.
    let line: ChatTone
    let track: ChatTone
    let strongLine: ChatTone
    let hover: ChatTone
    let option: ChatTone
    let optionMarked: ChatTone
    let rowRecommended: ChatTone
    /// A field or a box of segments: a quiet part of the surface. The part that
    /// is on, and the line round both.
    let control: ChatTone
    let controlOn: ChatTone
    let controlLine: ChatTone

    let text: ChatTone
    let secondary: ChatTone
    let good: ChatTone
    let bad: ChatTone
    let warning: ChatTone
    let info: ChatTone
    let accent: ChatTone
    /// The agent: its mark, its stripe, and a word in its colour.
    let agent: ChatTone
    /// A letter on a fill of `agent`.
    let onAgent: ChatTone
    let bar: ChatTone
    /// No tinted fill: Increase Contrast or Reduce Transparency.
    let isFlat: Bool

    /// All that a text can have behind it.
    var textSurfaces: [ChatTone] {
        [surface, surfaceTop, hover, option, optionMarked, rowRecommended, control]
    }

    init(_ key: Key) {
        let background = ChatTone(hex: key.editor)
        let text = ChatTone(hex: key.text)
        let tint = ChatAgentTint.readable(
            ChatTone(hex: key.agent), on: background, text: text)
        let accent = ChatTone(hex: key.accent)
        let isFlat = key.isFlat
        func part(_ part: Double) -> Double { isFlat ? 0 : part }

        let surface: ChatTone
        switch key.look {
        case .flat: surface = background
        case .card: surface = ChatTone(hex: key.elevated)
        case .tint: surface = background.mixed(with: tint, part(0.08))
        }
        let surfaceTop = key.look == .tint ? surface.mixed(with: tint, part(0.09)) : surface
        let line = ChatTone(hex: key.border)
        let hover = ChatTone(hex: key.hover)
        let option = surface.mixed(with: text, part(0.03))
        let optionMarked = surface.mixed(with: tint, part(0.13))
        let rowRecommended = surface.mixed(with: accent, part(0.09))
        let control = surface.mixed(with: text, part(0.05))
        let surfaces = [
            surface, surfaceTop, hover, option, optionMarked, rowRecommended, control,
        ]

        func readable(_ tone: ChatTone) -> ChatTone {
            for step in 0..<50 {
                let mixed = tone.mixed(with: text, Double(step) / 50)
                if surfaces.allSatisfy({ mixed.contrast(with: $0) >= Self.textContrast }) {
                    return mixed
                }
            }
            return text
        }

        self.isFlat = isFlat
        self.surface = surface
        self.surfaceTop = surfaceTop
        self.line = line
        self.hover = hover
        self.option = option
        self.optionMarked = optionMarked
        self.rowRecommended = rowRecommended
        self.control = control
        controlOn = surface.mixed(with: text, 0.18)
        controlLine = isFlat ? ChatTone(hex: key.strongBorder) : surface.mixed(with: text, 0.14)
        track = hover
        strongLine = ChatTone(hex: key.strongBorder)
        borderWidth = isFlat ? 1.5 : 1
        border =
            key.look == .tint
            ? surface.mixed(with: tint, isFlat ? 1 : 0.26) : (isFlat ? strongLine : line)
        self.text = text
        secondary = readable(ChatTone(hex: key.secondary))
        good = readable(ChatTone(hex: key.good))
        bad = readable(ChatTone(hex: key.bad))
        warning = readable(ChatTone(hex: key.warning))
        info = readable(ChatTone(hex: key.info))
        self.accent = readable(accent)
        agent = tint
        bar = background.mixed(with: tint, 0.62)
        let black = ChatTone(red: 0, green: 0, blue: 0)
        let white = ChatTone(red: 1, green: 1, blue: 1)
        onAgent =
            background.contrast(with: tint) >= Self.textContrast
            ? background
            : (black.contrast(with: tint) >= white.contrast(with: tint) ? black : white)
    }

    /// The fill of a card on the surface.
    var cardFill: Color { isFlat ? .clear : text.color.opacity(0.025) }

    /// A light fill of a colour with words in the text colour on it.
    func chipFill(_ tone: ChatTone) -> ChatTone { surface.mixed(with: tone, isFlat ? 0 : 0.15) }
    func chipBorder(_ tone: ChatTone) -> ChatTone { surface.mixed(with: tone, isFlat ? 1 : 0.42) }

    /// The colours of the theme that the ink comes from.
    struct Key: Hashable, Sendable {
        let editor, elevated, text, secondary, accent, border, strongBorder, hover: String
        let good, bad, warning, info, agent: String
        let look: ChatViewLook
        let isFlat: Bool

        init(theme: RafuTheme, look: ChatViewLook, program: ConductorCLIID?, isFlat: Bool) {
            let ui = theme.ui
            editor = ui.editorBackground
            elevated = ui.elevatedBackground
            text = ui.textPrimary
            secondary = ui.textSecondary
            accent = ui.accent
            border = ui.borderSubtle
            strongBorder = ui.borderStrong ?? ui.borderSubtle
            hover = ui.hover ?? ui.selection
            good = ui.success ?? RafuTheme.defaultSuccessHex
            bad = ui.error ?? RafuTheme.defaultErrorHex
            warning = ui.warning ?? RafuTheme.defaultWarningHex
            info = ui.info ?? RafuTheme.defaultInfoHex
            agent =
                program.map { ChatAgentTint.hex(for: $0, ui: ui, isDark: theme.isDark) }
                ?? ui.textSecondary
            self.look = look
            self.isFlat = isFlat
        }
    }
}

/// One ink for each look, so that no row does colour arithmetic in its body.
@MainActor
enum ChatViewInkCache {
    private static var inks: [ChatViewInk.Key: ChatViewInk] = [:]

    static func ink(_ key: ChatViewInk.Key) -> ChatViewInk {
        if let ink = inks[key] { return ink }
        if inks.count >= 48 { inks.removeAll() }
        let ink = ChatViewInk(key)
        inks[key] = ink
        return ink
    }
}
