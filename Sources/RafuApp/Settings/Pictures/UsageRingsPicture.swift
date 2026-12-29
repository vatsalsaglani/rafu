import RafuCore
import SwiftUI

/// The one picture of Settings ▸ Usage: the rings of an account, a terminal
/// title bar, two profiles, and the Usage list at the notch. It shows the
/// stored values, or the choice under the pointer. The numbers are invented.
///
/// Its height never changes: a taller picture would push the rows away from
/// the pointer, and the preview would switch on and off.
struct UsageRingsPicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let settings: UsageRingsDescription.Settings

    var body: some View {
        let description = UsageRingsDescription(
            preview.map { settings.previewed($0) } ?? settings)
        SettingsPicture(result: description.result) {
            UsageRingsDrawing(description: description).allowsHitTesting(false)
        }
    }
}

struct UsageRingsDrawing: View {
    @Environment(\.settingsIsNarrow) private var isNarrow
    @Environment(\.rafuTypeScale) private var scale
    let description: UsageRingsDescription

    var body: some View {
        let isStacked = !SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale)
        let layout =
            isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 7) {
                UsageRingsAccount(description: description)
                UsageRingsTitleBar(description: description)
                UsageRingsProfiles(accounts: description.accounts)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            UsageRingsNotch(description: description)
                .frame(maxWidth: .infinity)
        }
        // A still picture.
        .environment(\.rafuMotionAllowed, false)
    }
}

/// The rings with their numbers and the pace.
private struct UsageRingsAccount: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuFunMode) private var funMode
    @Environment(\.rafuTypeScale) private var scale
    let description: UsageRingsDescription

    var body: some View {
        let ink = UsageCardInk.settings(
            theme: theme, palette: description.settings.palette,
            increasedContrast: contrast == .increased)
        HStack(spacing: 11) {
            rings(ink).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    UsageProviderMark(id: .claude, size: 14)
                    Text(UsageRingsDescription.name(.claude))
                        .font(.rafu(12.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                    Text("Example")
                        .font(.rafu(10.5))
                        .foregroundStyle(theme.palette.textMuted)
                }
                ForEach(Array(zip(description.cluster?.legend ?? [], description.lines)), id: \.1) {
                    arc, line in
                    HStack(spacing: 5) {
                        Circle().fill(ink.color(for: arc.tone)).rafuFrame(width: 6, height: 6)
                        Text(line).monospacedDigit()
                    }
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                }
                if let pace = description.pace {
                    UsagePaceLine(text: pace.text, warning: pace.warning, compact: true, ink: ink)
                }
            }
            .lineLimit(1)
        }
    }

    @ViewBuilder
    private func rings(_ ink: UsageCardInk) -> some View {
        let arcs = (description.cluster?.arcs ?? []).map {
            RafuProgressRing.Arc(
                fraction: $0.fraction, color: ink.color(for: $0.tone), track: ink.trackColor)
        }
        if funMode {
            UsageRevCounter(arcs: arcs, size: 60 * scale)
        } else {
            RafuProgressRing(
                arcs: arcs, size: 60 * scale, lineWidth: 7 * scale, gap: 2.5 * scale)
        }
    }
}

/// The title bar of a terminal in an Ensemble, with the real marks.
private struct UsageRingsTitleBar: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let description: UsageRingsDescription

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 6) {
            AgentIconView(cli: .claudeCode, size: 14)
            Text("Claude Code")
                .font(.rafu(11.5, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            Spacer(minLength: 6)
            if description.showsTitleBarRings {
                TerminalTitleUsageRings(
                    value: UsageRingsDescription.Sample.title, layout: description.titleLayout,
                    ink: .settings(
                        theme: theme, palette: description.settings.palette,
                        increasedContrast: contrast == .increased))
            } else {
                Text("no rings")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .rafuFrame(height: 26)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
    }
}

/// Two profiles as the notch, the menu bar and the widgets name them.
private struct UsageRingsProfiles: View {
    @Environment(\.rafuTheme) private var theme
    let accounts: [UsageRingsDescription.Account]

    var body: some View {
        let ink = NotchInk(theme: theme).primary
        HStack(spacing: 5) {
            ForEach(accounts) { account in
                HStack(spacing: 4) {
                    UsageProviderMark(id: account.provider, size: 12, tint: ink)
                    if let icon = account.icon {
                        AgentProfileIconView(icon, size: 11)
                            // On black, the colours of a light theme are too dark.
                            .environment(
                                \.rafuTheme, theme.isDark ? theme : RafuThemeCatalog.indigo)
                    }
                    Text(account.name)
                        .font(.rafu(11))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 7)
                .rafuFrame(height: 20)
                .background(.black, in: .capsule)
                .environment(\.colorScheme, .dark)
            }
        }
    }
}

/// The top of a Mac with the Usage list open: the first providers with their
/// place, and the others in one line.
private struct UsageRingsNotch: View {
    @Environment(\.rafuTheme) private var theme
    let description: UsageRingsDescription

    var body: some View {
        let ink = NotchInk(theme: theme)
        let outline = UnevenRoundedRectangle(
            topLeadingRadius: 9, bottomLeadingRadius: 3, bottomTrailingRadius: 3,
            topTrailingRadius: 9, style: .continuous)
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 0) {
                    Text("Rafu").fontWeight(.bold)
                    Spacer(minLength: 0)
                    Text("Mon 9:41")
                }
                .font(.rafu(10.5))
                .foregroundStyle(theme.palette.textPrimary)
                .padding(.horizontal, 9)
                Rectangle().fill(.black).rafuFrame(width: 84)
            }
            .rafuFrame(height: 20)
            .background(theme.palette.editorBackground)
            VStack(alignment: .leading, spacing: 5) {
                Text("Agent usage")
                    .font(.rafu(10.5, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                chips(ink)
                Text(description.laterLine)
                    .font(.rafu(10.5))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }
            .padding(EdgeInsets(top: 5, leading: 8, bottom: 7, trailing: 8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black, in: .rect(bottomLeadingRadius: 12, bottomTrailingRadius: 12))
            .environment(\.colorScheme, .dark)
            .padding(EdgeInsets(top: 0, leading: 9, bottom: 9, trailing: 9))
        }
        .background(theme.palette.selection)
        .clipShape(outline)
        .padding(EdgeInsets(top: 3, leading: 3, bottom: 0, trailing: 3))
        .background(.black, in: outline)
    }

    /// Always two lines of two, so that the height stays the same.
    private func chips(_ ink: NotchInk) -> some View {
        Grid(horizontalSpacing: 5, verticalSpacing: 5) {
            ForEach(0..<UsageDisplayPolicy.frontLineCap / 2, id: \.self) { row in
                GridRow {
                    ForEach(0..<2, id: \.self) { column in
                        let place = row * 2 + column
                        chip(
                            description.first.indices.contains(place)
                                ? description.first[place] : nil,
                            place: place + 1, ink: ink)
                    }
                }
            }
        }
    }

    private func chip(_ id: UsageProviderID?, place: Int, ink: NotchInk) -> some View {
        HStack(spacing: 5) {
            if let id {
                Text("\(place)").foregroundStyle(ink.muted).monospacedDigit()
                UsageProviderMark(id: id, size: 12, tint: ink.primary)
                Text(UsageRingsDescription.name(id))
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .font(.rafu(11))
        .padding(.horizontal, 5)
        .rafuFrame(height: 20)
        .background(Color.white.opacity(id == nil ? 0.04 : 0.1), in: .rect(cornerRadius: 6))
    }
}

/// The icon of a provider: the agent icon, or a gauge.
struct UsageProviderMark: View {
    @Environment(\.rafuTheme) private var theme
    let id: UsageProviderID
    let size: CGFloat
    /// `nil`: the quiet colour of agent icons.
    var tint: Color?

    var body: some View {
        Group {
            if let cli = Self.cli(id) {
                AgentIconView(cli: cli, size: size, tint: tint)
            } else if id == .cursor {
                FileIconView(
                    icon: ConductorCLIIcons.cursorEditor, size: size, isAgentMark: true, tint: tint)
            } else {
                Image(systemName: "gauge.medium")
                    .font(.rafu(size * 0.8))
                    .foregroundStyle(tint ?? theme.palette.textSecondary)
                    .rafuFrame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    /// The same agents as on a usage card.
    nonisolated static func cli(_ id: UsageProviderID) -> ConductorCLIID? {
        switch id {
        case .claude: .claudeCode
        case .codex: .codex
        case .openCode: .openCode
        case .cline: .cline
        case .kimi: .kimi
        case .geminiCLI: .geminiCLI
        case .grokBuild: .grokBuild
        case .antigravity: .antigravity
        default: nil
        }
    }
}
