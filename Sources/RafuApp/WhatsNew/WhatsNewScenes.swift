import RafuCore
import SwiftUI

// The pages that the app draws with its own views. The sample window is the one
// of Settings > Appearance: it starts no process and reads no file.

/// The sample Rafu window with the options of a look.
private struct WhatsNewSampleWindow: View {
    @Environment(\.rafuMotionLevel) private var motion
    let state: CustomizePreviewState
    var makeSample: @MainActor () -> PreviewSample = { PreviewSample() }

    var body: some View {
        preview.accessibilityHidden(true)
    }

    private var preview: CustomizeLivePreview {
        var preview = CustomizeLivePreview(look: look, state: .constant(state))
        preview.makeSample = makeSample
        return preview
    }

    private var look: CustomizePreviewLook {
        var look = CustomizePreviewLook()
        look.values = AppearanceLook.rafu.values
        // The sidebar is closed, so the page shows what it speaks about.
        look.values.sidebarPinned = false
        if motion != .full { look.values.motion = motion }
        return look
    }
}

/// The board with its message field. The preview marks the field two times.
struct WhatsNewFieldScene: View {
    let step: Int
    let moves: Bool

    var body: some View {
        WhatsNewSampleWindow(state: state)
    }

    private var state: CustomizePreviewState {
        var state = CustomizePreviewState()
        state.show(.option(.boardMessageField))
        // Each `show` is a new mark, so the mark comes again with the step.
        if moves, step == 1 { state.show(.option(.boardMessageField)) }
        return state
    }
}

struct WhatsNewNoteScene: View {
    private static let state: CustomizePreviewState = {
        var state = CustomizePreviewState()
        state.pick(CustomizePreviewScene.note)
        return state
    }()

    var body: some View { WhatsNewSampleWindow(state: Self.state) }
}

/// The chat with a rich view in the last reply: a chart and a choice.
struct WhatsNewReplyViewsScene: View {
    private static let state: CustomizePreviewState = {
        var state = CustomizePreviewState()
        state.show(.option(.chatReplyViews))
        return state
    }()

    var body: some View {
        WhatsNewSampleWindow(state: Self.state, makeSample: Self.sample)
    }

    static func sample() -> PreviewSample {
        let sample = PreviewSample(lastReply: WhatsNewReplyView.reply)
        if let card = sample.board.focusedCardID {
            WhatsNewReplyView.show(
                at: .init(board: sample.board.id.rawValue, card: card.rawValue),
                session: PreviewText.chatSession)
        }
        return sample
    }
}

/// The cards at their real size, and a light that goes over the glass.
struct WhatsNewGlassScene: View {
    @State private var sweep = -1.0
    let step: Int
    let moves: Bool

    private static let state: CustomizePreviewState = {
        var state = CustomizePreviewState()
        state.show(.option(.boardUnfocusedTerminals))
        return state
    }()

    var body: some View {
        WhatsNewSampleWindow(state: Self.state)
            .overlay {
                GeometryReader { box in
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.16), .clear],
                        startPoint: .init(x: 0, y: 0.4), endPoint: .init(x: 1, y: 0.6)
                    )
                    .frame(width: box.size.width * 0.4)
                    .offset(x: box.size.width * (0.3 + sweep * 0.75))
                }
                .allowsHitTesting(false)
            }
            .onChange(of: moves && step == 0, initial: true) { _, starts in
                guard starts else { return }
                sweep = -1
                withAnimation(.linear(duration: 3.4)) { sweep = 1 }
            }
    }
}

/// The ladder, and the gear lever of Fun mode, in the real model picker.
struct WhatsNewEffortScene: View {
    @Environment(\.rafuTheme) private var theme

    private static let values: ModelPickerValues = {
        let models = [
            ("gpt-6.3-astra", "GPT-6.3-Astra"), ("gpt-6.2-astra", "GPT-6.2-Astra"),
            ("gpt-6.2-sol", "GPT-6.2-Sol"), ("gpt-6.1-terra", "GPT-6.1 Terra"),
            ("gpt-6-luna", "GPT-6-Luna"),
        ]
        let fast = CodexSpeedCatalog.Tier(
            id: "priority", name: "Fast", detail: "2x speed, increased usage")
        let efforts = ["low", "medium", "high", "xhigh", "max", "ultra"]
        return ModelPickerValues(
            rows: models.map {
                ModelPickerRow(id: $0.0, name: $0.1, variants: [.init(id: $0.0, effort: nil)])
            },
            currentModel: "gpt-6.3-astra", currentEffort: "high",
            speeds: CodexSpeedCatalog(
                tiers: Dictionary(uniqueKeysWithValues: models.map { ($0.0, [fast]) }),
                efforts: Dictionary(uniqueKeysWithValues: models.map { ($0.0, efforts) })),
            currentSpeed: .normal)
    }()

    var body: some View {
        WhatsNewFit {
            HStack(alignment: .center, spacing: 22) {
                picker(.ladder)
                picker(.gearLever)
            }
        }
    }

    private func picker(_ style: EffortControlStyle) -> some View {
        RafuModelPickerPopover(
            content: .init(
                headline: "Restarts and keeps the conversation", tint: theme.palette.info,
                values: Self.values), takesFocus: false
        ) { _ in }
        .environment(\.effortControlStyle, style)
        .environment(\.rafuMotionAllowed, false)
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .whatsNewCard(theme.palette.elevatedBackground, cornerRadius: 10, isDark: theme.isDark)
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(theme.palette.borderSubtle)
        }
    }
}

/// Fits a drawing in its box, at most a quarter larger than it is.
private struct WhatsNewFit<Content: View>: View {
    @State private var size = CGSize.zero
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { box in
            content
                .fixedSize()
                .onGeometryChange(for: CGSize.self) {
                    $0.size
                } action: {
                    size = $0
                }
                .scaleEffect(scale(in: box.size))
                .position(x: box.size.width / 2, y: box.size.height / 2)
        }
    }

    private func scale(in box: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        return max(0.1, min(1.25, box.width / size.width, box.height / size.height))
    }
}

/// The mascot of Up next on a terminal card, in its three moods.
struct WhatsNewMascotScene: View {
    @Environment(\.rafuTheme) private var theme
    let step: Int
    let moves: Bool

    private static let size: CGFloat = 150
    private static let states: [(RafuMascotState, String)] = [
        (.init(mood: .working, label: "Agents are running", replyID: nil), "Working"),
        (.init(mood: .needsYou, label: "An agent needs you", replyID: nil), "Needs you"),
        (
            .init(mood: .replyReady, label: "An agent has a reply ready", replyID: UUID()),
            "Reply ready"
        ),
    ]

    var body: some View {
        let (state, word) = Self.states[min(max(step, 0), Self.states.count - 1)]
        VStack(spacing: 0) {
            RafuMascotYarnView(state: state, size: Self.size)
                .environment(\.rafuMotionAllowed, moves)
                // The ground of the drawing is above its lower edge.
                .padding(
                    .bottom,
                    -Self.size * RafuMascotYarnRenderer.groundInset
                        / RafuMascotGeometry.designSize
                )
                .zIndex(1)
            card(word)
        }
        .frame(width: 480)
        .padding(.top, 8)
    }

    private func card(_ word: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Astra review").font(.rafu(13, weight: .semibold))
                Spacer(minLength: 0)
                Text(word)
                    .font(.rafu(11, weight: .medium))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            Text(
                """
                › review the edge routing change

                • Ran git diff --stat
                  3 files changed, 41 insertions(+)
                """
            )
            .font(.rafu(12, design: .monospaced))
            .lineSpacing(5)
        }
        .foregroundStyle(theme.palette.textPrimary)
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 14, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .whatsNewCard(theme.palette.editorBackground, cornerRadius: 12, isDark: theme.isDark)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(theme.palette.accent, lineWidth: 1.5)
        }
    }
}

/// Moss, Slate and Chalk in their own colours.
struct WhatsNewThemesScene: View {
    @Environment(\.rafuTheme) private var current
    private static let themes = [
        RafuThemeCatalog.moss, RafuThemeCatalog.slate, RafuThemeCatalog.chalk,
    ]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Self.themes, id: \.name) { swatch($0) }
        }
    }

    private func swatch(_ theme: RafuTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(theme.name)
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            VStack(alignment: .leading, spacing: 5) {
                line(color(theme, "comment"), 0.55)
                line(theme.palette.accent, 0.38)
                line(color(theme, "string"), 0.72)
                line(color(theme, "type"), 0.48)
                line(theme.palette.textPrimary.opacity(0.7), 0.64)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette.editorBackground, in: .rect(cornerRadius: 6))
        }
        .padding(10)
        .aspectRatio(1.25, contentMode: .fit)
        .frame(maxWidth: 210)
        .whatsNewCard(theme.palette.appBackground, cornerRadius: 9, isDark: current.isDark)
    }

    private func color(_ theme: RafuTheme, _ token: String) -> Color {
        theme.syntax[token]?.color.map { Color(rafuHex: $0) } ?? theme.palette.textPrimary
    }

    /// `part` of the width of the code box (about 174 pt).
    private func line(_ color: Color, _ part: CGFloat) -> some View {
        Capsule().fill(color).frame(width: 174 * part, height: 5)
    }
}

extension View {
    /// The surface of a card with its shadow. Only the shape has the shadow: a
    /// `.shadow` on the card draws one behind each text and box in it too.
    fileprivate func whatsNewCard(
        _ color: Color, cornerRadius: CGFloat, isDark: Bool
    ) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(color)
                .shadow(color: .black.opacity(isDark ? 0.45 : 0.2), radius: 14, y: 8)
        }
    }
}
