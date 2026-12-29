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
                "One ring is the share of this terminal in the 5-hour tokens of its account (an estimate for this Mac). Two rings are the 5-hour and weekly limits of the account. The marks show only when a number exists.",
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
                "When connected: read-only usage requests to the provider (for example api.anthropic.com, chatgpt.com).",
            details:
                "Never message or prompt content. API keys and imported cookie headers are only in the Keychain of Rafu. A test or a browser import runs only when you ask. Usage also refreshes a short time after an agent turn ends, and each few minutes while the menu bar item or the companion shows.",
            keywords: "connect limits tokens api key"),
    ]
}
