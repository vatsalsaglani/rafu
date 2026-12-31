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
            details:
                "Off: agents can read an Ensemble but cannot change it. Ask: Rafu asks you before each change. Removing, starting processes, typing and opening apps ask each time; for another change you can choose Always for This Ensemble. Allow: agents change the Ensemble with no question, and can also remove items, start processes and type in terminals. Full access, and a start on another account, ask you also in Allow.",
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
                "When Rafu starts Claude Code in an Ensemble terminal, Claude Code asks you to confirm the channel of Rafu, server:rafu (“Loading development channels”). With this on and Agent control set to Allow, Rafu presses Return one time to choose “I am using this for local development” and shows a notice. Rafu never answers another Claude Code question, such as folder trust, new MCP servers or tool permissions. In Ask or Off, you answer.",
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
                "When Rafu starts Antigravity (agy), it asks “Do you trust the contents of this project?”. Rafu presses Return one time to choose “Yes, I trust this folder” and, in an Ensemble, shows a notice. A trusted folder lets Antigravity load hooks, MCP servers and plugins from that folder. This applies to an Agent Terminal tab, and to an Ensemble terminal only while its Agent control is Allow. Rafu never answers for an agy that you type, and never answers another Antigravity question, such as tool permissions.",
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
                "With this on, an agent in an Ensemble can ask to start Codex with full access, or to switch a Codex agent that it started to full access. Codex then runs commands with no approval prompts and no sandbox. Rafu asks you each time, also when Agent control is Allow, and the card shows a Full access badge. A saved Ensemble never starts it again by itself. With this off, Rafu refuses each request. Codex conversations that already have full access keep it when they resume. Rafu does not check a full-access flag that is typed on codex resume, fork, exec or review.",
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
                "Off: Rafu sends no request for any image. Ask: Rafu asks you one time for each Ensemble, before it loads an image. Your yes is for each public https host in that Ensemble; Revoke is under Agent control in its header. Images from a trusted host load with no question. Always allow: images load from each public https host with no question. Only https loads. Rafu always refuses IP addresses, local names and private networks.",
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
                "Images from a trusted host load with no question. A host is exact (images.example.com) or one wildcard on a domain (*.example.com). Only https loads. A host can also come from a prompt. Undo brings back the list before your last change.",
            standard: "Empty",
            keywords: "remote pictures allow list"),
        SettingsRowInfo(
            id: .correctViews,
            title: "Let the agent correct a view",
            oldPlace: "",
            page: .ensemble,
            section: "Views in replies",
            details:
                "An agent can make a mistake in a view, so that Rafu cannot draw it. With this on, Rafu tells the agent at the end of its turn which block and which line is wrong, and why. The agent writes only that block again, and Chat shows the view in the same place. Rafu asks one time for each reply. This uses a small part of the agent’s limit. It works in the terminals of an Ensemble, for Claude Code, Codex and Grok Build with activity tracking on. For Antigravity, and when the second view is wrong too, use Ask to fix below the text.",
            standard: "On",
            keywords: "fix repair wrong broken block hook rich chat",
            isNew: true),
        SettingsRowInfo(
            id: .savedViews,
            title: "Saved views",
            oldPlace: "",
            page: .ensemble,
            section: "Views in replies",
            details:
                "An agent can make a view with tabs, a table, a chart or a form for its reply in Chat. Rafu keeps one private copy of each view on this Mac and deletes it 90 days after its last change, or when you delete the Ensemble. When more than 40 views are saved for one agent, or more than 64 MB for all, the oldest go first. To delete one view, use the menu in its title line. Views in replies in Appearance turns the views off, and deletes nothing.",
            standard: "Empty",
            keywords: "delete remove rich chat tables charts forms storage privacy",
            isNew: true),
        SettingsRowInfo(
            id: .sharedPictureFolders,
            title: "Folders with pictures that Chat always shows",
            oldPlace: "",
            page: .ensemble,
            section: "Pictures in Chat",
            details:
                "Chat shows a picture that an agent shares from the project, from a temporary folder or from these folders at once. For each other folder it asks you, on the picture: Show Picture, or Always Show from the folder. You add a folder only there; an agent cannot add one. A folder counts with the folders in it. Rafu keeps 20 folders at most. It never follows a link to another folder, and it never shows files from hidden folders or from the Library folder.",
            standard: "Empty",
            keywords: "shared files images screenshots allow list trusted folder privacy",
            isNew: true),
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
