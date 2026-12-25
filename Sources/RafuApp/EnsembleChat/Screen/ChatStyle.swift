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
    let toolDot: Color
    let rafuDot: Color
    let errorDot: Color
    let subagentDot: Color

    private enum StatusKind: Hashable, Sendable, CaseIterable {
        case working, needsYou, failed, done, quiet

        init(_ status: AgentCardStatus?) {
            self =
                switch status {
                case .working: .working
                case .needsYou: .needsYou
                case .failed: .failed
                case .doneUnread, .done: .done
                case .inactive, .stopped, nil: .quiet
                }
        }
    }

    /// The part of a tint in the fill behind a mark, in a bubble and in a card.
    static let markFill = 0.14
    static let bubbleFill = 0.10
    static let cardFill = 0.08
    static let washFill = 0.06
    static let washHeight: CGFloat = 160
    static let textContrast = 4.5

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

        toolDot = otherTint
        rafuDot = mark(ui.remoteIndicator ?? info).color
        errorDot = mark(error).color
        subagentDot =
            mark(ui.violet ?? RafuTheme.defaultVioletHex(isDark: theme.isDark)).color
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
        .font(.system(size: 11))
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

/// Whether the chat may move now.
nonisolated enum ChatMotion {
    static func isOn(reduceMotion: Bool, motionAllowed: Bool) -> Bool {
        !reduceMotion && motionAllowed
    }
}

extension View {
    /// Fades a change of `value` in 0.2 s, when motion is on.
    func chatFade(on value: some Equatable) -> some View {
        modifier(ChatValueMotion(value: value, animation: .easeOut(duration: 0.2)))
    }

    func chatMotion(_ animation: Animation, on value: some Equatable) -> some View {
        modifier(ChatValueMotion(value: value, animation: animation))
    }

    /// Brings in a row that came while the user looks. It moves no other row.
    func chatRise(isNew: Bool, arrived: @escaping () -> Void) -> some View {
        modifier(ChatRise(isNew: isNew, arrived: arrived))
    }
}

private struct ChatValueMotion<Value: Equatable>: ViewModifier {
    let value: Value
    let animation: Animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        content.animation(
            ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
                ? animation : nil, value: value)
    }
}

private struct ChatRise: ViewModifier {
    let arrived: () -> Void
    @State private var isShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    init(isNew: Bool, arrived: @escaping () -> Void) {
        self.arrived = arrived
        _isShown = State(initialValue: !isNew)
    }

    func body(content: Content) -> some View {
        let isOn = ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
        content
            .opacity(isShown || !isOn ? 1 : 0)
            .offset(y: isShown || !isOn ? 0 : 6)
            .onAppear {
                guard !isShown else { return }
                if isOn {
                    withAnimation(.easeOut(duration: 0.26)) { isShown = true }
                } else {
                    isShown = true
                }
                arrived()
            }
    }
}
