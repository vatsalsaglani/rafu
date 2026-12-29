import SwiftUI

/// Settings ▸ Agents. Agents, profiles and setup live in the Agents pane of a
/// workspace window; this page keeps the app-wide agent preferences.
struct AgentsSettingsPage: View {
    var body: some View {
        SettingsPage(.agents) {
            SettingsFormSections {
                AgentsPanePointerSection()
                AgentConnectNoticeSettingsSection()
                AgentProfilesSettingsSection()
                AgentHistorySettingsSection()
                AgentSkillSettingsSection()
            }
        }
    }
}
