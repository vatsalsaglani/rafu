import SwiftUI

/// What each effort control gets from the picker, and what it reports.
struct EffortControlInput {
    let levels: EffortLevels
    let tint: Color
    /// False when a key made the last change: then nothing moves.
    let isPointerChange: Bool
    /// The pointer is on a stop and did not let go yet. Nil: on no stop, so the
    /// effort of now shows again.
    let preview: (String?) -> Void
    /// The pointer let go on a stop.
    let choose: (String) -> Void
    /// Return on the control. Nil: the control takes no focus.
    let commit: (() -> Void)?

    func motion(_ reduceMotion: Bool, _ animation: Animation = RafuMotion.gaugeFill)
        -> Animation?
    {
        isPointerChange ? RafuMotion.resolve(animation, reduceMotion: reduceMotion) : nil
    }
}

extension View {
    /// One element for VoiceOver and for Full Keyboard Access. The arrow keys go
    /// up to the picker: Up and Down for the model, Left and Right for the
    /// effort, for each control.
    func effortControlElement(_ input: EffortControlInput, cornerRadius: CGFloat) -> some View {
        modifier(EffortControlElement(input: input, cornerRadius: cornerRadius))
    }

    /// A drag over the stops. It shows a stop at once and applies it when the
    /// pointer lets go, because a change can restart the agent.
    func effortStopDrag(
        _ input: EffortControlInput, isDragging: Binding<Bool>, stop: @escaping (CGPoint) -> Int?
    ) -> some View {
        modifier(EffortStopDrag(input: input, isDragging: isDragging, stop: stop))
    }
}

private struct EffortControlElement: ViewModifier {
    let input: EffortControlInput
    let cornerRadius: CGFloat
    @Environment(\.rafuTheme) private var theme
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        let levels = input.levels
        content
            .accessibilityElement()
            .accessibilityLabel("Effort")
            .accessibilityValue(levels.word)
            .accessibilityHint(levels.isEnabled ? "Press to apply" : "")
            .accessibilityAdjustableAction { direction in
                guard let stop = levels.stop(movedBy: direction == .increment ? 1 : -1)
                else { return }
                input.preview(stop)
            }
            .accessibilityAction { if let chosen = levels.chosen { input.choose(chosen) } }
            // `.activate`: only with "Keyboard navigation" on, as for a button.
            .focusable(input.commit != nil && levels.isEnabled, interactions: .activate)
            .focused($isFocused)
            .focusEffectDisabled()
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
                    .strokeBorder(isFocused ? theme.palette.focusRing : .clear, lineWidth: 1.5)
                    .padding(-2)
                    .allowsHitTesting(false)
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let commit = input.commit else { return .ignored }
                commit()
                return .handled
            }
    }
}

private struct EffortStopDrag: ViewModifier {
    let input: EffortControlInput
    @Binding var isDragging: Bool
    let stop: (CGPoint) -> Int?
    @State private var detent = EffortDetent()

    func body(content: Content) -> some View {
        let stops = input.levels.stops
        content
            .effortPointer(
                EffortPointer(
                    moved: { _, location in
                        guard let index = stop(location), stops.indices.contains(index)
                        else { return }
                        isDragging = true
                        if detent.enter(index) { RafuHaptics.effortStop() }
                        if stops[index] != input.levels.chosen { input.preview(stops[index]) }
                    },
                    ended: { location in
                        end()
                        guard let index = stop(location), stops.indices.contains(index)
                        else { return }
                        input.choose(stops[index])
                    }, stopped: end))
    }

    private func end() {
        isDragging = false
        detent.reset()
    }
}

extension RafuHaptics {
    /// One tick when a slider or a lever enters a stop.
    static func effortStop() { alignment(channel: "effort") }
}

// MARK: - Shared parts

/// "Effort", the word of the level, a hint and Auto, on one line.
struct EffortHeader: View {
    let input: EffortControlInput
    var hint: String?
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text("Effort").foregroundStyle(theme.palette.textSecondary)
            if !input.levels.isAuto {
                Text(input.levels.word)
                    .fontWeight(.semibold)
                    .foregroundStyle(EffortHeader.wordColor(input, theme))
            }
            Spacer(minLength: 4)
            if let hint {
                Text(hint)
                    .font(.rafu(10))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
            if input.levels.hasAuto { EffortAutoButton(input: input) }
        }
        .font(.rafu(11))
        .rafuFrame(height: 16)
    }

    static func wordColor(_ input: EffortControlInput, _ theme: RafuTheme) -> Color {
        input.levels.isWordDim
            ? theme.palette.textSecondary
            : theme.palette.textPrimary.mix(with: input.tint, by: 0.45)
    }
}

/// The program picks the effort (Claude Code).
struct EffortAutoButton: View {
    let input: EffortControlInput
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let isOn = input.levels.isAuto
        Button("Auto") { input.choose("auto") }
            .buttonStyle(RafuPressButtonStyle(cornerRadius: 4))
            .foregroundStyle(isOn ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 6)
            .background(Capsule().fill(input.tint.opacity(isOn ? 0.32 : 0)))
            .overlay(Capsule().strokeBorder(theme.palette.borderSubtle))
            .accessibilityLabel(EffortLevels.spokenName("auto"))
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The edge of the picker in Fun mode: from the agent's colour to the accent.
struct EffortFunEdge: View {
    let tint: Color
    /// False in the live preview, which gives the picker its own corners.
    let isInPopover: Bool
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let cornerRadius {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: tint.opacity(0.85), location: 0),
                            .init(color: theme.palette.borderStrong.opacity(0.4), location: 0.45),
                            .init(color: theme.palette.accent.opacity(0.8), location: 1),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The corners of a macOS 27 popover, measured on 27.3. An older system has
    /// others, and an edge that misses the corners looks broken, so it has none.
    private var cornerRadius: CGFloat? {
        guard isInPopover else { return 10 }
        if #available(macOS 27, *) { return 20 }
        return nil
    }
}

/// The frame of Rail and Ladder: a line at the left, "Effort" at the top.
struct EffortColumn<Content: View>: View {
    let input: EffortControlInput
    let width: CGFloat
    @ViewBuilder var content: Content
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 3) {
            Text("Effort")
                .font(.rafu(10))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(height: 12)
                .accessibilityHidden(true)
            content
            if input.levels.hasAuto { EffortAutoButton(input: input).font(.rafu(11)) }
        }
        .padding(.bottom, 8)
        .rafuFrame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(
                    contrast == .increased
                        ? theme.palette.borderStrong : theme.palette.borderSubtle
                )
                .frame(width: 1)
        }
    }
}
