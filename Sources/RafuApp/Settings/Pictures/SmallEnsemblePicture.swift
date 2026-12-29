import RafuCore
import SwiftUI

/// The picture of the Ensemble page: a small Ensemble, and what the agent
/// asks, what Rafu does and what the user sees. The pointer on a row shows the
/// result before the click.
struct SmallEnsemblePicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @AppStorage(CanvasChannelPromptPreference.key) private var answersChannel = true
    @AppStorage(AntigravityFolderTrustPreference.key) private var trustsAntigravity = true
    @AppStorage(CanvasFullAccessPreference.key) private var allowsFullAccess = false
    let images: RemoteImageTrustModel

    @State private var pick: SmallEnsembleExample.Pick?
    /// The steps that show: 3, or less while they play.
    @State private var step = 3
    /// 0: nothing plays.
    @State private var playSerial = 0

    var body: some View {
        let example = SmallEnsembleExample.shown(
            pick: pick, hovered: preview?.hovered?.row, shownRow: preview?.shownRow,
            changeSerial: preview?.changeSerial ?? 0)
        let settings = SmallEnsembleSettings(
            answersChannel: answersChannel, trustsAntigravity: trustsAntigravity,
            allowsFullAccess: allowsFullAccess, images: images.mode, trustedHosts: images.patterns
        ).previewed(by: preview)
        let description = SmallEnsembleDescription(example, settings: settings)
        SettingsPicture(result: description.result) {
            SmallEnsembleControls(
                example: example, canPlay: !reduceMotion, select: select,
                play: { playSerial += 1 })
        } drawing: {
            SmallEnsembleDrawing(description: description, step: step)
        }
        .onChange(of: description) {
            step = 3
            playSerial = 0
        }
        .task(id: playSerial) {
            guard playSerial > 0 else { return }
            for next in 0...3 {
                step = next
                try? await Task.sleep(for: .milliseconds(600))
                if Task.isCancelled { return }
            }
        }
    }

    private func select(_ example: SmallEnsembleExample) {
        pick = .init(example: example, changeSerial: preview?.changeSerial ?? 0)
    }
}

/// What the agent asks for, the Agent control of the example, and Play.
private struct SmallEnsembleControls: View {
    @Environment(\.rafuTheme) private var theme
    let example: SmallEnsembleExample
    let canPlay: Bool
    let select: (SmallEnsembleExample) -> Void
    let play: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SettingsPictureChoice(
                title: "An agent asks for",
                items: SmallEnsembleScene.allCases.map { .init(raw: $0.rawValue, title: $0.title) },
                selection: example.scene.rawValue
            ) { raw in
                guard let scene = SmallEnsembleScene(rawValue: raw) else { return }
                select(SmallEnsembleExample(scene: scene, control: example.control))
            }
            HStack(spacing: 8) {
                // It keeps its place, so that the picture keeps its height.
                SettingsPictureChoice(
                    title: "This Ensemble is set to",
                    items: CanvasAgentControlMode.allCases.map {
                        .init(raw: $0.rawValue, title: $0.title)
                    }, selection: example.control.rawValue
                ) { raw in
                    guard let control = CanvasAgentControlMode(rawValue: raw) else { return }
                    select(SmallEnsembleExample(scene: example.scene, control: control))
                }
                .opacity(example.scene.usesAgentControl ? 1 : 0)
                .disabled(!example.scene.usesAgentControl)
                .accessibilityHidden(!example.scene.usesAgentControl)
                .overlay(alignment: .leading) {
                    if !example.scene.usesAgentControl {
                        Text("Agent control has no effect on images.")
                            .font(.rafu(11.5))
                            .foregroundStyle(theme.palette.textSecondary)
                            .fixedSize()
                    }
                }
                Spacer(minLength: 0)
                if canPlay {
                    RafuIconButton(
                        "Play the three steps", icon: "play.fill", tooltip: "Play the three steps",
                        size: 24, iconSize: 10, action: play)
                }
            }
        }
    }
}

/// A choice of the example in a picture. It changes no setting. In a narrow
/// window the words go below the title, or into a menu.
struct SettingsPictureChoice: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let items: [AppearanceChoiceItem]
    let selection: String
    let select: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                label
                segments
            }
            VStack(alignment: .leading, spacing: 3) {
                label
                segments
            }
            HStack(spacing: 7) {
                label
                CustomizeMenu(title: title, items: items, selection: selection, select: select)
            }
        }
    }

    private var label: some View {
        Text(title)
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private var segments: some View {
        CustomizeSegments(
            title: title, segments: items.map { CustomizeSegment(id: $0.raw, title: $0.title) },
            selection: selection, select: select)
    }
}

/// Holds the height of the tallest variant. A picture that changes its height
/// moves the rows below the pointer, and the preview then goes on and off.
struct SettingsSteady<Value: Hashable, Content: View>: View {
    let value: Value
    let variants: [Value]
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(variants, id: \.self) { content($0) }
                .hidden()
                .accessibilityHidden(true)
            content(value)
        }
    }
}

/// The small board with three cards, the three steps and one more fact.
struct SmallEnsembleDrawing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    let description: SmallEnsembleDescription
    var step = 3

    private static let asked = unique(\.asked)
    private static let rafu = unique(\.rafu)
    private static let user = unique(\.user)
    private static let facts = unique(\.fact)
    private static let cards = Array(Set(SmallEnsembleDescription.all.map(\.card)))

    private static func unique(_ text: KeyPath<SmallEnsembleDescription, String>) -> [String] {
        Array(Set(SmallEnsembleDescription.all.map { $0[keyPath: text] }))
    }

    var body: some View {
        let isStacked = !SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale)
        VStack(alignment: .leading, spacing: 7) {
            board
            let layout =
                isStacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                line(1, description.control == nil ? "The board" : "The agent", description.asked)
                    .modifier(Steps(all: Self.asked, number: 1))
                line(2, "Rafu", description.rafu).modifier(Steps(all: Self.rafu, number: 2))
                line(3, "You", description.user).modifier(Steps(all: Self.user, number: 3))
            }
            SettingsSteady(value: description.fact, variants: Self.facts) { fact in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "info.circle")
                    Text(fact).fixedSize(horizontal: false, vertical: true)
                }
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ number: Int, _ who: String, _ text: String) -> some View {
        SmallEnsembleStep(number: number, who: who, text: text)
            .opacity(step >= number ? 1 : 0)
    }

    /// The hidden steps with each text that this place can have.
    private struct Steps: ViewModifier {
        let all: [String]
        let number: Int

        func body(content: Content) -> some View {
            ZStack(alignment: .topLeading) {
                ForEach(all, id: \.self) {
                    SmallEnsembleStep(number: number, who: " ", text: $0)
                }
                .hidden()
                .accessibilityHidden(true)
                content
            }
        }
    }

    private var board: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 6) {
            SmallEnsembleAgentCard(cli: .claudeCode, line: "plan the release")
            SmallEnsembleAgentCard(cli: .codex, line: "run the tests")
            SettingsSteady(value: step >= 3 ? description.card : .empty, variants: Self.cards) {
                SmallEnsembleThirdCard(card: $0)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(7)
        .background(theme.palette.appBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
    }
}

private struct SmallEnsembleStep: View {
    @Environment(\.rafuTheme) private var theme
    let number: Int
    let who: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(verbatim: "\(number)")
                .font(.rafu(10.5, weight: .semibold))
                .foregroundStyle(theme.palette.appBackground)
                .rafuFrame(width: 16, height: 16)
                .background(theme.palette.success, in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(who).font(.rafu(10.5)).foregroundStyle(theme.palette.textSecondary)
                Text(text).font(.rafu(11.5)).foregroundStyle(theme.palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct SmallEnsembleAgentCard: View {
    @Environment(\.rafuTheme) private var theme
    let cli: ConductorCLIID
    let line: String

    var body: some View {
        SmallEnsembleCard {
            HStack(spacing: 5) {
                AgentIconView(cli: cli, size: 12)
                SmallEnsembleCardTitle(cli.displayName)
            }
            Text(line)
                .font(.rafu(11, design: .monospaced))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SmallEnsembleThirdCard: View {
    @Environment(\.rafuTheme) private var theme
    let card: SmallEnsembleDescription.Card

    var body: some View {
        switch card {
        case .empty:
            SmallEnsembleCard(edge: .dashed) {
                Text("Empty place").font(.rafu(11.5)).foregroundStyle(theme.palette.textMuted)
            }
        case .request:
            SmallEnsembleCard(edge: .new) {
                SmallEnsembleCardTitle("Approve?")
                words("Codex: add note “Release steps”")
            }
        case .note:
            SmallEnsembleCard(edge: .new) {
                SmallEnsembleCardTitle("Note")
                words("Release steps")
            }
        case .terminal(let cli, let isAnswered):
            SmallEnsembleCard(edge: .new) {
                HStack(spacing: 5) {
                    AgentIconView(cli: cli, size: 12)
                    SmallEnsembleCardTitle(cli.displayName)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: isAnswered ? "checkmark" : "questionmark.circle")
                        .font(.rafu(9.5, weight: .semibold))
                    words(isAnswered ? "Answered by Rafu" : "Waits for your answer")
                }
                .foregroundStyle(theme.palette.textPrimary)
            }
        case .fullAccess:
            SmallEnsembleCard(edge: .new) {
                MeetingFlowLayout(spacing: 5, lineSpacing: 2) {
                    HStack(spacing: 5) {
                        AgentIconView(cli: .codex, size: 12)
                        SmallEnsembleCardTitle(ConductorCLIID.codex.displayName)
                    }
                    SettingsMarkView(mark: .risk(CanvasFullAccessBadge.full.text))
                }
                Text("no sandbox")
                    .font(.rafu(11, design: .monospaced))
                    .foregroundStyle(theme.palette.textSecondary)
            }
        case .placeholder: image("Placeholder", symbol: "photo", isLoaded: false)
        case .imageQuestion:
            image(
                "Allow images from the web?", symbol: "questionmark.circle", isLoaded: false)
        case .imageLoaded: image("The image shows", symbol: "photo.fill", isLoaded: true)
        }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(.rafu(11.5)).foregroundStyle(theme.palette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func image(_ text: String, symbol: String, isLoaded: Bool) -> some View {
        SmallEnsembleCard(edge: .new) {
            SmallEnsembleCardTitle("View")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: symbol).font(.rafu(9.5))
                words(text)
            }
            .foregroundStyle(isLoaded ? theme.palette.success : theme.palette.textSecondary)
        }
    }
}

private struct SmallEnsembleCardTitle: View {
    @Environment(\.rafuTheme) private var theme
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.rafu(11.5, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
    }
}

private struct SmallEnsembleCard<Content: View>: View {
    enum Edge { case quiet, new, dashed }

    @Environment(\.rafuTheme) private var theme
    var edge = Edge.quiet
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        VStack(alignment: .leading, spacing: 3) { content }
            .padding(EdgeInsets(top: 5, leading: 7, bottom: 6, trailing: 7))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(edge == .dashed ? .clear : theme.palette.elevatedBackground, in: shape)
            .overlay {
                switch edge {
                case .quiet: shape.strokeBorder(theme.palette.borderSubtle)
                case .new: shape.strokeBorder(theme.palette.accent, lineWidth: 1.5)
                case .dashed:
                    shape.strokeBorder(
                        theme.palette.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
    }
}
