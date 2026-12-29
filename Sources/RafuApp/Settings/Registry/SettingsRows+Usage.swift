/// The rows of Settings ▸ Usage.
nonisolated enum SettingsRowsUsage {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .ringMode,
            title: "Rings show",
            oldPlace: "Usage › Display",
            page: .usage,
            section: "Rings",
            details: "Warnings follow the used share in both modes.",
            standard: "Used",
            keywords: "remaining used percent"),
        SettingsRowInfo(
            id: .ringColours,
            title: "Ring colours",
            oldTitle: "Ring colors",
            oldPlace: "Usage › Display",
            page: .usage,
            section: "Rings",
            details: "Warning symbols and text keep their colours.",
            standard: "Colour",
            keywords: "monochrome"),
        SettingsRowInfo(
            id: .titleBarRings,
            title: "Rings in terminal title bars",
            oldTitle: "Show usage rings in terminal title bars",
            oldPlace: "Usage › Display",
            page: .usage,
            section: "Rings",
            details:
                "One ring is the share of this terminal in the 5-hour tokens of its account (an estimate for this Mac). Two rings are the 5-hour and weekly limits of the account, always the used share. The marks show only when a number exists. With them off, Show Usage in the menu of the terminal still works.",
            standard: "On",
            keywords: "limits"),
        SettingsRowInfo(
            id: .profileNames,
            title: "Profile names outside Settings",
            oldTitle: "Show profile names in the notch, the menu bar and widgets",
            oldPlace: "Usage › Display",
            page: .usage,
            section: "Rings",
            details: "An email never shows there.",
            standard: "On",
            keywords: "privacy"),
        SettingsRowInfo(
            id: .notchOrder,
            title: "Order at the notch",
            oldTitle: "Notch Strip Order (drag list)",
            oldPlace: "Usage › Notch Strip Order",
            page: .usage,
            section: "Order at the notch",
            details:
                "The other providers come after them. When a provider has no data, the next one takes its place. The one ring in the Dynamic Island and in the menu bar shows the limit that is nearest to its end, of these 4 and of the agent profiles.",
            keywords: "drag order"),
        SettingsRowInfo(
            id: .usageProviders,
            title: "Providers",
            oldTitle:
                "One row for each provider: switch, state, Connect / Disconnect, usage card, profile accounts with Connect and Check Sign-In, What Rafu reads, API key (Save, Test, Remove), browser import (Browser, Import, Remove)",
            oldPlace: "Usage › Providers",
            page: .usage,
            section: "Providers",
            leavesThisMac:
                "Read-only usage requests, only to the provider that you connect or give a key or a session (for example api.anthropic.com, chatgpt.com). What Rafu reads, in each row, names the server.",
            details:
                "Never message or prompt content. API keys that you save and imported cookie headers are only in the Keychain of Rafu. A test or a browser import runs only when you ask. Usage also refreshes a short time after an agent turn ends, and each few minutes while the menu bar item or the companion shows.",
            keywords: "connect limits tokens api key"),
    ]
}
