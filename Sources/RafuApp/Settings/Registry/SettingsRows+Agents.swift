/// The rows of Settings ▸ Agents.
nonisolated enum SettingsRowsAgents {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .agentsPane,
            title: "Agents, accounts and setup",
            oldTitle: "Agents and their accounts are in the Agents pane of a window.",
            oldPlace: "Agents › (top)",
            page: .agents,
            section: "",
            keywords: "profiles accounts sign in"),
        SettingsRowInfo(
            id: .setupNotices,
            title: "Tell me when an agent is not connected",
            oldTitle: "Show a notice when an agent is not connected",
            oldPlace: "Agents › Setup notices",
            page: .agents,
            section: "Setup",
            details:
                "When an agent starts in a Rafu terminal and is not connected, Rafu shows one strip in that terminal, one time for each agent. To check, Rafu reads the configuration and skill files of that agent when it starts, until its notice was shown. The notice changes nothing. Connect opens the review in the Agents pane.",
            standard: "On",
            keywords: "connect hooks"),
        SettingsRowInfo(
            id: .setupNoticesAgain,
            title: "Show the notices again",
            oldTitle: "Show Setup Notices Again",
            oldPlace: "Agents › Setup notices",
            page: .agents,
            section: "Setup",
            keywords: "reset connect"),
        SettingsRowInfo(
            id: .accountEmail,
            title: "Show the account email of each profile",
            oldPlace: "Agents › Options",
            page: .agents,
            section: "Accounts",
            details:
                "Rafu reads the email from the agent at each check. It is kept in memory only. Agents on the board never see it.",
            standard: "Off",
            keywords: "account privacy"),
        SettingsRowInfo(
            id: .historyClaudeCode,
            title: "Claude Code",
            oldTitle: "Show Claude Code history + Claude Code folder",
            oldPlace: "Agents › Agent History",
            page: .agents,
            section: "Agent History",
            details: "Set CLAUDE_CONFIG_DIR before you open Rafu to use another folder.",
            standard: "On",
            keywords: "transcripts conversations"),
        SettingsRowInfo(
            id: .historyCodex,
            title: "Codex",
            oldTitle: "Show Codex history + Codex folder",
            oldPlace: "Agents › Agent History",
            page: .agents,
            section: "Agent History",
            details: "Set CODEX_HOME before you open Rafu to use another folder.",
            standard: "On",
            keywords: "transcripts conversations"),
        SettingsRowInfo(
            id: .historyAntigravity,
            title: "Antigravity",
            oldTitle: "Show Antigravity history + Antigravity folder",
            oldPlace: "Agents › Agent History",
            page: .agents,
            section: "Agent History",
            details: "Antigravity has no folder setting.",
            standard: "On",
            keywords: "transcripts conversations agy"),
        SettingsRowInfo(
            id: .historyGrokBuild,
            title: "Grok Build",
            oldTitle: "Show Grok Build history + Grok Build folder",
            oldPlace: "Agents › Agent History",
            page: .agents,
            section: "Agent History",
            details: "Set GROK_HOME before you open Rafu to use another folder.",
            standard: "On",
            keywords: "transcripts conversations"),
        SettingsRowInfo(
            id: .agentSkills,
            title: "Rafu skills for another agent",
            oldTitle:
                "rafu-ensemble, rafu-view, json-render-swift-use, rafu-meetings / Install to Folder…",
            oldPlace: "Ensemble › Agent Skill",
            page: .agents,
            section: "Skills",
            isAdvanced: true,
            details:
                "One install writes four skills: rafu-ensemble, rafu-view, json-render-swift-use (the view spec language, Apache-2.0) and rafu-meetings. They teach an agent to use an Ensemble: read the board, start and link another agent, delegate work, share notes, draw and export diagrams, open and check apps, and show native views. Claude Code reads them in ~/.claude/skills, Codex in ~/.codex/skills, Antigravity in ~/.gemini/config/skills. For these three, Connect in the Setup of the agent in the Agents pane installs the skills, and shows Needs update after a Rafu update. For another agent, choose its skills folder: Rafu does not guess it. Rafu asks before it replaces a file. Install again after a Rafu update.",
            keywords: "skill install folder"),
    ]
}
