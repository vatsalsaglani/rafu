import RafuCore
import SwiftUI

/// What goes to OpenAI and what stays on this Mac, while the user talks.
struct VoicePathPicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let settings: VoicePathDescription.Settings

    var body: some View {
        let description = VoicePathDescription(shown)
        SettingsPicture(result: "\(description.result) \(description.fact)") {
            VoicePathDrawing(description: description)
        }
    }

    /// The stored values, or the one below the pointer.
    private var shown: VoicePathDescription.Settings {
        guard let preview else { return settings }
        var shown = settings
        shown.engine = preview.choice(.voiceEngine, settings.engine)
        shown.speaksUpdates = preview.flag(.speakUpdates, settings.speaksUpdates)
        shown.sharesTerminals = preview.flag(.shareTerminalOutput, settings.sharesTerminals)
        shown.keepsOrb = preview.flag(.keepOrb, settings.keepsOrb)
        return shown
    }
}

struct VoicePathDrawing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    let description: VoicePathDescription

    private static let all = VoicePathDescription.allSettings.map(VoicePathDescription.init)

    var body: some View {
        let isStacked = !SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale)
        VStack(alignment: .leading, spacing: 7) {
            if isStacked {
                thisMac
                lines
                openAI
            } else {
                HStack(spacing: 7) {
                    thisMac
                    lines
                    openAI
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            SettingsSteady(
                value: description.fact,
                variants: VoicePathDescription.facts
            ) { SettingsPictureFact(text: $0) }
        }
    }

    private var lines: some View {
        VStack(spacing: 4) {
            ForEach(description.lines) { line in
                SettingsSteady(
                    value: line, variants: Self.variants(line.kind)
                ) {
                    VoicePathLine(
                        text: $0.text, state: !$0.goes ? .stays : description.hasKey ? .goes : .idle
                    )
                }
            }
            VoicePathLine(text: VoicePathDescription.key, state: .key)
        }
    }

    private static func variants(_ kind: VoicePathDescription.Kind) -> [VoicePathDescription.Line] {
        Array(Set(all.flatMap(\.lines).filter { $0.kind == kind }))
    }

    private var thisMac: some View {
        VoicePathEnd(symbol: "desktopcomputer", title: "This Mac") {
            // Both states, so that the box keeps its width.
            ZStack(alignment: .top) {
                VoicePathOrb(isAlways: !description.showsOrbAlways).hidden()
                VoicePathOrb(isAlways: description.showsOrbAlways)
            }
        }
    }

    private var openAI: some View {
        VoicePathEnd(symbol: "cloud", title: "OpenAI") {
            // It keeps its place, so that the lines keep their width.
            SettingsMarkView(mark: .needsKey).fixedSize().opacity(description.hasKey ? 0 : 1)
        }
    }
}

private struct VoicePathOrb: View {
    @Environment(\.rafuTheme) private var theme
    let isAlways: Bool

    var body: some View {
        VStack(spacing: 2) {
            Circle()
                .fill(isAlways ? theme.palette.accent : .clear)
                .strokeBorder(theme.palette.accent, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .rafuFrame(width: 10, height: 10)
            Text(isAlways ? "Orb: always" : "Orb: while\nvoice is on")
                .font(.rafu(10.5))
                .foregroundStyle(theme.palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize()
        }
    }
}

/// One fact below a drawing, with an icon.
struct SettingsPictureFact: View {
    @Environment(\.rafuTheme) private var theme
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "info.circle")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VoicePathEnd<Content: View>: View {
    @Environment(\.rafuTheme) private var theme
    let symbol: String
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.rafu(14))
                .foregroundStyle(theme.palette.textSecondary)
            Text(title).font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .fixedSize()
            content
        }
        .padding(6)
        .rafuFrame(minWidth: 84)
        .frame(maxHeight: .infinity)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
    }
}

private struct VoicePathLine: View {
    enum State {
        /// It goes to OpenAI.
        case goes
        /// It goes when there is a key.
        case idle
        case stays
        case key

        var symbol: String {
            switch self {
            case .goes, .idle: "arrow.up.right"
            case .stays: "minus.circle"
            case .key: "lock"
            }
        }
    }

    @Environment(\.rafuTheme) private var theme
    let text: String
    let state: State

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let goes = state == .goes
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: state.symbol)
                .font(.rafu(9.5, weight: .semibold))
                .foregroundStyle(goes ? theme.palette.info : theme.palette.textMuted)
                .rafuFrame(width: 12)
            Text(text)
                .font(.rafu(11.5))
                .foregroundStyle(goes ? theme.palette.textPrimary : theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(EdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(goes ? theme.palette.info.opacity(0.14) : .clear, in: shape)
        .overlay {
            shape.strokeBorder(
                goes ? theme.palette.info.opacity(0.65) : theme.palette.borderSubtle,
                style: StrokeStyle(lineWidth: 1, dash: state == .stays ? [3, 3] : []))
        }
    }
}

/// The money of this month against the limit.
struct VoiceCostPicture: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let meter: VoiceCostMeter
    let month: String
    let limit: Int
    var engine = VoiceEngineKind.gptLive

    var body: some View {
        let description = VoiceCostDescription(
            meter: meter, month: month, limit: preview?.number(.monthlyLimit, limit) ?? limit,
            engine: engine)
        SettingsPicture(result: description.result) {
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { proxy in
                    Capsule().fill(theme.palette.hover)
                    Capsule().fill(
                        description.allowsNewSession ? theme.palette.violet : theme.palette.warning
                    )
                    .frame(width: proxy.size.width * description.share)
                }
                .clipShape(.capsule)
                .overlay { Capsule().strokeBorder(theme.palette.borderSubtle) }
                .rafuFrame(height: 12)
                HStack(spacing: 4) {
                    Text("\(bold(description.costText)) \(description.used)")
                    Spacer(minLength: 8)
                    Text(
                        "limit \(bold("$\(description.limit)"))\(description.limitMinutes.map { " ≈ \($0) min" } ?? "")"
                    )
                }
                .font(.rafu(11.5).monospacedDigit())
                .foregroundStyle(theme.palette.textSecondary)
                SettingsSteady(
                    value: description.fact,
                    variants: [VoiceCostDescription.below, VoiceCostDescription.reached]
                ) { SettingsPictureFact(text: $0) }
            }
        }
    }

    private func bold(_ text: String) -> Text {
        Text(text).fontWeight(.semibold).foregroundStyle(theme.palette.textPrimary)
    }
}
