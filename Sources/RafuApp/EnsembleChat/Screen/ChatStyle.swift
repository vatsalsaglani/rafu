import AppKit
import RafuCore
import SwiftUI

/// The colours of the chat for one theme, made one time for the screen, so that
/// no row does colour arithmetic in its body.
nonisolated struct ChatStyle: Equatable, Sendable {
    /// What a tag says.
    enum Tone: Hashable, Sendable {
        case muted
        case warning
        case error
    }

    /// Increase Contrast or Reduce Transparency: no gradient, no wash and no
    /// tinted fill. A solid, thicker line takes their place.
    let isFlat: Bool
    let userBubble: Color
    let userBubbleBorder: Color
    /// Nil when the accent is not readable as text on the bubble.
    let mentionText: Color?
    private let tints: [ConductorCLIID: Color]
    private let otherTint: Color
    private let plainFill: Color
    private let statusText: [StatusKind: Color]
    private let statusMark: [StatusKind: Color]
    private let toneText: [Tone: Color]
    private let toneMark: [Tone: Color]
    /// The tag of a file in a text. The text in it stays the primary text.
    let tagFill: Color
    let tagBorder: Color
    let toolDot: Color
    let rafuDot: Color
    let errorDot: Color
    let subagentDot: Color
    /// A number on a light fill of `subagentDot`.
    let subagentText: Color
    /// The words of a card about a diagram: built, and not built.
    let goodText: Color
    let badText: Color
    /// The quotes of the message in a reply, and the selection there.
    let quoteInk: ChatQuoteInk

    private enum StatusKind: Hashable, Sendable, CaseIterable {
        case working, needsYou, failed, done, quiet

        init(_ status: AgentCardStatus?) {
            self =
                switch status {
                case .working, .background: .working
                case .needsYou: .needsYou
                case .failed: .failed
                case .doneUnread, .done: .done
                case .inactive, .stopped, nil: .quiet
                }
        }
    }

    /// The part of a tint in the fill behind a mark, in a bubble and in a card.
    static let markFill = ChatFill.mark
    static let bubbleFill = ChatFill.bubble
    static let cardFill = ChatFill.card
    static let washFill = ChatFill.wash
    static let washHeight: CGFloat = 160
    static let textContrast = 4.5
    static let tagFillPart = 0.16

    init(theme: RafuTheme, isFlat: Bool) {
        let ui = theme.ui
        let background = ChatTone(hex: ui.editorBackground)
        let text = ChatTone(hex: ui.textPrimary)
        let secondary = ChatTone(hex: ui.textSecondary)
        let accent = ChatTone(hex: ui.accent)
        func mark(_ hex: String) -> ChatTone {
            ChatAgentTint.readable(ChatTone(hex: hex), on: background, text: text)
        }
        func tint(_ cli: ConductorCLIID) -> ChatTone {
            mark(ChatAgentTint.hex(for: cli, ui: ui, isDark: theme.isDark))
        }
        self.isFlat = isFlat
        tints = Dictionary(
            uniqueKeysWithValues: [ConductorCLIID.claudeCode, .codex, .antigravity, .grokBuild]
                .map { ($0, tint($0).color) })
        otherTint = mark(ui.textSecondary).color
        plainFill = theme.palette.elevatedBackground

        let bubble = Self.userBubble(ui: ui)
        userBubble = isFlat ? theme.palette.elevatedBackground : bubble.color
        userBubbleBorder = isFlat ? theme.palette.accent : theme.palette.accent.opacity(0.35)
        let bubbleSurface = isFlat ? ChatTone(hex: ui.elevatedBackground) : bubble
        mentionText =
            accent.contrast(with: bubbleSurface) >= Self.textContrast ? accent.color : nil

        let info = ui.info ?? RafuTheme.defaultInfoHex
        let warning = ui.warning ?? RafuTheme.defaultWarningHex
        let error = ui.error ?? RafuTheme.defaultErrorHex
        let hexes: [StatusKind: String] = [
            .working: info, .needsYou: warning, .failed: error,
            .done: ui.success ?? RafuTheme.defaultSuccessHex, .quiet: ui.textSecondary,
        ]
        statusMark = hexes.mapValues { mark($0).color }
        // The word sits on a light fill of its own colour.
        statusText = hexes.mapValues {
            Self.stateWord(ChatTone(hex: $0), on: background, otherwise: secondary).color
        }
        let tones: [Tone: String] = [
            .muted: ui.textMuted ?? ui.textSecondary, .warning: warning, .error: error,
        ]
        let chip = ChatTone(hex: ui.chipBackground ?? ui.hover ?? ui.selection)
        toneMark = tones.mapValues { mark($0).color }
        // A quiet word stays quiet when it cannot have its own colour.
        let quiet = secondary.contrast(with: chip) >= Self.textContrast ? secondary : text
        toneText = Dictionary(
            uniqueKeysWithValues: tones.map { tone, hex in
                let other = tone == .muted ? quiet : text
                let word = Self.stateWord(ChatTone(hex: hex), on: chip, otherwise: other)
                return (tone, word.color)
            })

        let card = ChatTone(hex: ui.elevatedBackground)
        func word(_ hex: String) -> Color {
            ChatTone(hex: hex).readable(on: card, text: text, minimum: Self.textContrast).color
        }
        goodText = word(ui.success ?? RafuTheme.defaultSuccessHex)
        badText = word(error)
        tagFill = isFlat ? .clear : ChatTone(hex: info).color.opacity(Self.tagFillPart)
        tagBorder = mark(info).color.opacity(isFlat ? 1 : 0.3)
        toolDot = otherTint
        rafuDot = mark(ui.remoteIndicator ?? info).color
        errorDot = mark(error).color
        quoteInk = ChatQuoteInk(ui: ui, isDark: theme.isDark)
        let violet = mark(ui.violet ?? RafuTheme.defaultVioletHex(isDark: theme.isDark))
        subagentDot = violet.color
        subagentText = Self.stateWord(violet, on: background, otherwise: text).color
    }

    /// The colour under the text of the user's own bubble.
    static func userBubble(ui: RafuTheme.UIColors) -> ChatTone {
        // The same value as `RafuThemePalette.accentSoft`, laid on the canvas.
        let soft = ui.accentSoft ?? ui.accent + "24"
        return ChatTone(hex: ui.editorBackground)
            .mixed(with: ChatTone(hex: soft), NSColor(rafuHex: soft).alphaComponent)
    }

    /// `tone` for a word when it is readable as text there and on a fill of its
    /// own colour, else `other`. The glyph and the word stay in both cases.
    static func stateWord(_ tone: ChatTone, on surface: ChatTone, otherwise other: ChatTone)
        -> ChatTone
    {
        let filled = surface.mixed(with: tone, markFill)
        let isReadable =
            min(tone.contrast(with: surface), tone.contrast(with: filled)) >= textContrast
        return isReadable ? tone : other
    }

    func tint(_ cli: ConductorCLIID?) -> Color { cli.flatMap { tints[$0] } ?? otherTint }

    /// A light fill of `tint`, or the plain surface.
    func fill(_ tint: Color, _ part: Double) -> Color {
        isFlat ? plainFill : tint.opacity(part)
    }

    func statusText(_ status: AgentCardStatus?) -> Color {
        statusText[StatusKind(status)] ?? otherTint
    }

    func statusMark(_ status: AgentCardStatus?) -> Color {
        statusMark[StatusKind(status)] ?? otherTint
    }

    func text(_ tone: Tone) -> Color { toneText[tone] ?? otherTint }
    func mark(_ tone: Tone) -> Color { toneMark[tone] ?? otherTint }

    var lineWidth: CGFloat { isFlat ? 1.5 : 1 }

    /// A line from one colour to the other. One solid colour when flat.
    func line(_ first: Color, _ second: Color) -> LinearGradient {
        LinearGradient(
            colors: [first, isFlat ? first : second], startPoint: .topLeading,
            endPoint: .bottomTrailing)
    }
}

/// The colours of a quoted or selected text in a reply. All text there has the main
/// text colour: a link, a comment in code and a word in code are not readable on
/// each tint.
nonisolated struct ChatQuoteInk: Equatable, Sendable {
    let text: NSColor
    let mark: NSColor
    let hot: NSColor
    let selection: NSColor

    static let standard = ChatQuoteInk(
        text: .textColor, mark: .unemphasizedSelectedTextBackgroundColor,
        hot: .selectedTextBackgroundColor, selection: .selectedTextBackgroundColor)

    private init(text: NSColor, mark: NSColor, hot: NSColor, selection: NSColor) {
        (self.text, self.mark, self.hot, self.selection) = (text, mark, hot, selection)
    }

    init(ui: RafuTheme.UIColors, isDark: Bool) {
        let tones = Self.tones(ui: ui, isDark: isDark)
        self.init(
            text: NSColor(rafuHex: ui.textPrimary), mark: Self.color(tones.mark),
            hot: Self.color(tones.hot), selection: Self.color(tones.selection))
    }

    /// The fills, with less of the tint where the text would not be readable.
    static func tones(ui: RafuTheme.UIColors, isDark: Bool)
        -> (mark: ChatTone, hot: ChatTone, selection: ChatTone)
    {
        let background = ChatTone(hex: ui.editorBackground)
        let text = ChatTone(hex: ui.textPrimary)
        func fill(_ hex: String, _ most: Double) -> ChatTone {
            var part = most
            while part > 0.05 {
                let fill = background.mixed(with: ChatTone(hex: hex), part)
                if text.contrast(with: fill) >= ChatStyle.textContrast { return fill }
                part -= 0.01
            }
            return background
        }
        return (
            fill(ui.accent, isDark ? 0.26 : 0.2), fill(ui.accent, isDark ? 0.46 : 0.36),
            fill(ui.info ?? RafuTheme.defaultInfoHex, isDark ? 0.34 : 0.22)
        )
    }

    private static func color(_ tone: ChatTone) -> NSColor {
        NSColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: 1)
    }
}

extension EnvironmentValues {
    /// Set by `chatStyled()` at the root of the chat.
    @Entry var chatStyle = ChatStyle(theme: RafuThemeCatalog.indigo, isFlat: false)
}

extension View {
    /// Gives the chat its colours for the theme and the accessibility settings.
    func chatStyled() -> some View { modifier(ChatStyleScope()) }
}

private struct ChatStyleScope: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.environment(
            \.chatStyle,
            ChatStyle(theme: theme, isFlat: contrast == .increased || reduceTransparency))
    }
}

// MARK: Parts

/// The mark of an agent in the colour of its program.
struct ChatAgentMark: View {
    let cli: ConductorCLIID
    let size: CGFloat
    @Environment(\.chatStyle) private var style

    var body: some View {
        AgentIconView(cli: cli, size: size, tint: style.tint(cli)).accessibilityHidden(true)
    }
}

/// A short word in a capsule. It always has its word, and a glyph when it has a
/// meaning, so colour is not the only sign.
struct ChatTag: View {
    let text: String
    var symbol: String?
    var tone: ChatStyle.Tone = .muted
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(style.mark(tone))
            }
            Text(text).fontWeight(.medium).foregroundStyle(style.text(tone))
        }
        .font(.rafu(11))
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule(style: .circular).fill(theme.palette.chipBackground))
        .overlay(
            Capsule(style: .circular).strokeBorder(style.mark(tone).opacity(style.isFlat ? 1 : 0.4))
        )
        .fixedSize()
    }
}
