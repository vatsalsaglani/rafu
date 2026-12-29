import SwiftUI

/// Settings ▸ Agents ▸ Setup: the switch for the "agent is not connected"
/// strip in terminals, and the reset of the shown notices. Setup itself is in
/// the Agents pane.
struct AgentConnectNoticeSettingsSection: View {
    @AppStorage(AgentsSetupCardPreference.key) private var setupCardDismissed = false
    @State private var preview = SettingsPreviewModel()
    var store = AgentConnectNoticeStore.shared

    var body: some View {
        SettingsSection(SettingsRowID.setupNotices.info.section) {
            SettingsSwitchRow(
                .setupNotices,
                isOn: Binding(get: { store.enabled }, set: { store.enabled = $0 }),
                text: AgentsSettingsPresentation.setupNotices(store.enabled))
            SettingsRow(
                .setupNoticesAgain, text: AgentsSettingsPresentation.setupNoticesAgain,
                reason: AgentsSettingsPresentation.setupNoticesAgainReason(
                    cardDismissed: setupCardDismissed, hasShownNotices: store.hasShownKeys)
            ) {
                Button("Show Again") {
                    setupCardDismissed = false
                    store.resetShown()
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Show each agent's setup notice one more time")
            }
        } picture: {
            AgentNoticePicture(isOn: store.enabled)
        }
        .environment(preview)
    }
}

/// What a terminal shows when Claude Code starts and is not connected. The
/// strip and its words come from the rules that a real terminal uses.
nonisolated struct AgentNoticeDescription: Equatable, Sendable {
    static let cli = ConductorCLIID.claudeCode
    let notice: AgentConnectNotice?

    init(isOn: Bool) {
        let needs = AgentConnectNoticePolicy.unshownNeeds(
            cli: Self.cli, isEnsemble: true, hasProfile: false, shown: [], enabled: isOn)
        notice = AgentConnectNoticePolicy.decide(
            cli: Self.cli, needs: needs, states: [.activity: .missing, .skills: .missing])
    }

    var fact: String {
        notice == nil
            ? "No strip shows. You can still connect an agent in the Agents pane."
            : "A strip at the top of the terminal. It takes no focus and changes nothing."
    }

    var result: String {
        let start = "\(Self.cli.displayName) starts in a terminal and is not connected."
        return notice.map { "\(start) A strip says: \($0.text)" } ?? "\(start) No strip shows."
    }
}

private struct AgentNoticePicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let isOn: Bool

    var body: some View {
        let description = AgentNoticeDescription(
            isOn: preview?.flag(.setupNotices, isOn) ?? isOn)
        SettingsPicture(result: description.result, fact: description.fact) {
            // The place of the strip stays, so that the rows below do not move.
            ZStack(alignment: .topLeading) {
                AgentNoticeTerminal(notice: AgentNoticeDescription(isOn: true).notice).hidden()
                AgentNoticeTerminal(notice: description.notice)
            }
            .modifier(AgentNoticeTerminalFrame())
        }
    }
}

private struct AgentNoticeTerminal: View {
    @Environment(\.rafuTheme) private var theme
    let notice: AgentConnectNotice?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let notice {
                AgentConnectNoticeBar(cli: notice.cli, text: notice.text) {
                    // Drawn, not real buttons: the picture takes no focus.
                    button(notice.actionTitle)
                    button("Not Now")
                    Image(systemName: "ellipsis.circle").font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
            Text(verbatim: "$ claude\n> _")
                .font(.rafu(11, design: .monospaced))
                .foregroundStyle(theme.palette.textSecondary)
                .padding(EdgeInsets(top: 6, leading: 8, bottom: 7, trailing: 8))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func button(_ title: String) -> some View {
        Text(title)
            .font(.rafu(11, weight: .medium))
            .foregroundStyle(theme.palette.textPrimary)
            .padding(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
            .background(theme.palette.hover, in: .rect(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(theme.palette.borderSubtle)
            }
            .fixedSize()
    }
}

private struct AgentNoticeTerminalFrame: ViewModifier {
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
        content
            .background(theme.palette.appBackground)
            .clipShape(shape)
            .overlay { shape.strokeBorder(theme.palette.borderSubtle) }
    }
}
