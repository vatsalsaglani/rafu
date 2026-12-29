import AppKit
import RafuCore
import SwiftUI

/// Settings ▸ Agents, top: agents, their account profiles and their setup
/// live in the Agents pane of a workspace window. This line and its button
/// prevent a dead end for a person who looks for agents in Settings.
struct AgentsPanePointerSection: View {
    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space3) {
                Text(AgentsPanePointerSection.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Show Agents") { AgentsPaneRouter.showAgentsPane() }
                    .help("Show the Agents pane in a workspace window")
            }
            .settingsAnchor(.agentsPane)
        }
    }

    static let text = "Agents and their accounts are in the Agents pane of a window."
}

/// Settings ▸ Agents ▸ Options: the app-wide preference about profile
/// emails. Profile create, sign-in, check, rename and remove are in the
/// Agents pane. Rafu keeps no secret here and has no field for a key.
struct AgentProfilesSettingsSection: View {
    @AppStorage(AgentProfileEmailPreference.key) private var showsEmail = false

    var body: some View {
        Section {
            Toggle("Show the account email of each profile", isOn: $showsEmail)
                .settingsAnchor(.accountEmail)
        } header: {
            Text("Options").rafuFormHeader()
        } footer: {
            Text(
                "Rafu reads the email from the agent at each check. It is kept in memory only. Agents on the board never see it."
            ).rafuFormFooter()
        }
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
