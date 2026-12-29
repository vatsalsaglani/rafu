import RafuCore

/// The rows of Settings ▸ Ensemble.
nonisolated enum SettingsRowsEnsemble {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .agentControl,
            title: "Agent control",
            oldPlace: "(header of each Ensemble)",
            page: .ensemble,
            section: "What agents may do",
            standard: "Ask",
            keywords: "permission off ask allow"),
        SettingsRowInfo(
            id: .channelPrompt,
            title: "Answer Claude Code’s channel question",
            oldTitle: "Confirm Rafu’s development-channel prompt automatically",
            oldPlace: "Ensemble › Claude Code Prompt",
            page: .ensemble,
            section: "What agents may do",
            details:
                "When Rafu starts Claude Code in an Ensemble terminal, Claude asks you to confirm the channel server:rafu. Rafu chooses “I am using this for local development” and shows a notice. Rafu never answers another Claude Code question, such as folder trust, new MCP servers or tool permissions. In Ask or Off, you answer.",
            standard: "On",
            keywords: "mcp server prompt"),
        SettingsRowInfo(
            id: .antigravityTrust,
            title: "Trust the folder when Rafu starts Antigravity",
            oldTitle: "Trust the folder automatically when Rafu starts Antigravity",
            oldPlace: "Ensemble › Antigravity Prompt",
            page: .ensemble,
            section: "What agents may do",
            risk: "Automatic trust",
            details:
                "A trusted folder lets Antigravity load hooks, MCP servers and plugins from that folder. This applies to an Agent Terminal tab, and to an Ensemble terminal only while its Agent control is Allow. Rafu never answers for an agy that you type, and never answers another Antigravity question.",
            standard: "On",
            keywords: "agy security"),
        SettingsRowInfo(
            id: .fullAccess,
            title: CanvasAgentFullAccess.switchName,
            oldPlace: "Ensemble › Full Access Agents",
            page: .ensemble,
            section: "What agents may do",
            risk: "No sandbox",
            details:
                "With full access, Codex runs commands with no approval prompts and no sandbox. Rafu asks also when Agent control is Allow, and the card shows a Full access badge. A saved Ensemble never starts it again by itself. Codex conversations that have full access keep it when they resume. Rafu does not check a full-access flag that you type on codex resume, fork, exec or review.",
            standard: "Off",
            keywords: "sandbox approvals codex security"),
        SettingsRowInfo(
            id: .webImages,
            title: "Images from the web",
            oldPlace: "Ensemble › Images from the web",
            page: .ensemble,
            section: "Images from the web",
            leavesThisMac: "A request to the image host, when an image loads.",
            details:
                "Only https loads. Rafu always refuses IP addresses, local names and private networks.",
            standard: "Ask",
            keywords: "remote pictures host"),
        SettingsRowInfo(
            id: .trustedImageHosts,
            title: "Trusted image hosts",
            oldTitle: "Host field, Add, list, Remove, Undo, Remove All…",
            oldPlace: "Ensemble › Trusted image hosts",
            page: .ensemble,
            section: "Images from the web",
            isAdvanced: true,
            details:
                "A host is exact (images.example.com) or one wildcard on a domain (*.example.com). Only https loads. A host can also come from a prompt.",
            standard: "Empty",
            keywords: "remote pictures allow list"),
        SettingsRowInfo(
            id: .haptics,
            title: "Haptic feedback on the Ensemble",
            oldPlace: "General › Ensemble",
            page: .ensemble,
            section: "Feel",
            details: "Plays only on Force Touch trackpads.",
            standard: "On",
            keywords: "vibration trackpad force touch"),
    ]
}
