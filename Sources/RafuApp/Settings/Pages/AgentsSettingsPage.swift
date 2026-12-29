import SwiftUI

/// Settings ▸ Agents. Agents, profiles and setup live in the Agents pane of a
/// workspace window; this page keeps the app-wide agent preferences. Each
/// section with a picture owns the preview of that picture.
struct AgentsSettingsPage: View {
    var body: some View {
        SettingsPage(.agents) {
            AgentsPanePointerSection()
            AgentConnectNoticeSettingsSection()
            AgentProfilesSettingsSection()
            AgentHistorySettingsSection()
            AgentSkillSettingsSection()
        }
    }
}

/// The one sentence of each row, for each state.
nonisolated enum AgentsSettingsPresentation {
    static let agentsPane = "They are in the Agents pane of a window, not here."

    static func setupNotices(_ isOn: Bool) -> String {
        isOn ? "One time for each agent." : "No notice. You connect an agent in the Agents pane."
    }

    static let setupNoticesAgain = "Each agent shows its notice one more time."

    /// Why "Show Again" is off. `nil`: there is something to show again.
    static func setupNoticesAgainReason(cardDismissed: Bool, hasShownNotices: Bool) -> String? {
        cardDismissed || hasShownNotices ? nil : "No notice was shown or dismissed."
    }

    static func accountEmail(_ isOn: Bool) -> String? {
        isOn
            ? "When the pointer rests on a profile, and when an agent asks for another account."
            : nil
    }

    static let historyNote =
        "Rafu only reads these conversations, on this Mac. It never changes, uploads or logs them."

    /// `path` with "~" for the home folder.
    static func history(_ isOn: Bool, path: String?, exists: Bool) -> String? {
        guard let path else { return nil }
        if !exists { return "\(path) · Not found" }
        return isOn ? path : nil
    }

    static let agentSkills = "For agents other than Claude Code, Codex and Antigravity."

    /// The folders that one install writes, from the bundled skills.
    static var skillList: String {
        ConductorBundledSkillCatalog.skills.map(\.identifier)
            .formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }
}
