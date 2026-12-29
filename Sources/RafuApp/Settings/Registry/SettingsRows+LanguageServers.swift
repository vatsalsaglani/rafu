/// The rows of Settings ▸ Language Servers.
nonisolated enum SettingsRowsLanguageServers {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .languageServers,
            title: "Servers",
            oldTitle:
                "Table: Server, Languages, Status, Size, Action (Install…, Update, Uninstall, Cancel) + refresh",
            oldPlace: "Language Servers › Curated Servers",
            page: .languageServers,
            section: "Servers",
            leavesThisMac: "A download from the server’s host when you install.",
            details:
                "Rafu downloads and runs a server only when you install it, and only for a workspace that you trust.",
            keywords: "lsp install"),
        SettingsRowInfo(
            id: .serverPack,
            title: "Web & Python (Node-hosted)",
            oldTitle: "Install Pack…",
            oldPlace: "Language Servers › Packs",
            page: .languageServers,
            section: "More",
            keywords: "pyright typescript"),
        SettingsRowInfo(
            id: .trustedWorkspaces,
            title: "Workspaces that you trust",
            oldTitle: "Workspace Trust list / Revoke",
            oldPlace: "Language Servers › Workspace Trust",
            page: .languageServers,
            section: "More",
            applies: "Next time the workspace opens",
            details:
                "After Revoke, a server that runs for that workspace continues until it is idle or the workspace opens again.",
            keywords: "revoke"),
        SettingsRowInfo(
            id: .customServer,
            title: "Custom server",
            oldTitle:
                "Add Custom Server… (ID, name, language IDs, arguments; download or local binary)",
            oldPlace: "Language Servers › Custom Servers",
            page: .languageServers,
            section: "More",
            isAdvanced: true,
            keywords: "lsp binary"),
    ]
}
