import AppKit
import RafuCore
import SwiftUI

/// Settings ▸ Agents, top: agents, their account profiles and their setup
/// live in the Agents pane of a workspace window. This line and its button
/// prevent a dead end for a person who looks for agents in Settings.
struct AgentsPanePointerSection: View {
    var body: some View {
        SettingsSection("") {
            SettingsRow(.agentsPane, text: AgentsSettingsPresentation.agentsPane) {
                Button("Show Agents") { AgentsPaneRouter.showAgentsPane() }
                    .buttonStyle(RafuProminentButtonStyle(compact: true))
                    .help("Show the Agents pane in a workspace window")
            }
        }
    }
}

/// Settings ▸ Agents ▸ Accounts: the app-wide preference about profile
/// emails. Profile create, sign-in, check, rename and remove are in the
/// Agents pane. Rafu keeps no secret here and has no field for a key.
struct AgentProfilesSettingsSection: View {
    @AppStorage(AgentProfileEmailPreference.key) private var showsEmail = false
    @State private var preview = SettingsPreviewModel()

    var body: some View {
        SettingsSection(SettingsRowID.accountEmail.info.section, picturePlace: .beside) {
            SettingsSwitchRow(
                .accountEmail, isOn: $showsEmail,
                text: AgentsSettingsPresentation.accountEmail(showsEmail))
        } picture: {
            AgentEmailPicture(isOn: showsEmail)
        }
        .environment(preview)
    }
}

/// An invented profile, as a row of the Agents pane with its tooltip.
nonisolated struct AgentEmailDescription: Equatable, Sendable {
    static let name = "Work"
    static let kind = AgentProfileKind.claude
    static let home = "/Users/sample"
    static let folder = "/Users/sample/.claude-work"
    static let sampleEmail = "r.okafor@example.com"
    static let checked = Date(timeIntervalSinceReferenceDate: 0)
    static let state = AgentProfileCheckState.checked(
        AgentProfileStatus(state: .signedIn, email: sampleEmail), at: checked)

    /// The same choice as a row of the Agents pane.
    let email: String?

    init(isOn: Bool) { email = isOn ? Self.state.status?.email : nil }

    var tooltip: String {
        AgentProfileStatusPresentation.tooltip(
            Self.state, kind: Self.kind, folder: Self.folder, home: Self.home, email: email,
            expectedSignIn: nil, now: Self.checked)
    }

    var result: String {
        "The pointer rests on the profile \(Self.name). "
            + (email.map { "Its tooltip shows the email \($0)." }
                ?? "Its tooltip shows no email.")
    }
}

private struct AgentEmailPicture: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let isOn: Bool

    var body: some View {
        let description = AgentEmailDescription(isOn: preview?.flag(.accountEmail, isOn) ?? isOn)
        SettingsPicture(result: description.result) {
            VStack(alignment: .leading, spacing: 4) {
                AgentProfileRow(
                    name: AgentEmailDescription.name, kind: AgentEmailDescription.kind,
                    icon: .fallback, folderPath: AgentEmailDescription.folder,
                    state: AgentEmailDescription.state, email: description.email,
                    home: AgentEmailDescription.home, style: .compact, showsPrimaryAction: false,
                    perform: { _ in })
                ZStack(alignment: .topLeading) {
                    tooltip(AgentEmailDescription(isOn: true).tooltip).hidden()
                    tooltip(description.tooltip)
                }
                .padding(.leading, 24)
            }
            .allowsHitTesting(false)
        }
    }

    private func tooltip(_ text: String) -> some View {
        Text(text)
            .font(.rafu(11))
            .foregroundStyle(theme.palette.textPrimary)
            .padding(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
            .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 3))
            .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(theme.palette.borderSubtle) }
    }
}

/// What a profile changes today, and what it does not change yet. The
/// Agents pane shows it as the help of its profile rows.
nonisolated enum AgentProfileScopeCopy {
    static let changes =
        "Changes: the account of Claude Code and Codex in Ensemble terminal nodes, and Rafu's tools in those agents."
    static let doesNotChange =
        "Does not change yet: activity tracking and Up next for that profile, Agent History, Usage, skills installed by Rafu, the Agent Terminal sheet, Meetings. These use your default account."
}
