import SwiftUI

/// The three steps before a language server runs, with what is ready now.
/// `InstalledServerResolver` has the same rule: a server must be on this Mac
/// and the user must trust it in a workspace.
nonisolated struct LanguageServerDescription: Hashable, Sendable {
    let ready: Set<String>
    let trustedWorkspaces: Set<String>
    /// The servers that are ready and trusted in some workspace.
    let canRun: Set<String>

    init(
        rows: [LanguageServersCatalogModel.CatalogRowState],
        approvals: [WorkspaceTrustSettingsModel.TrustApprovalRow]
    ) {
        let ready = Set(rows.filter { $0.installState.isReady }.map(\.id))
        self.ready = ready
        trustedWorkspaces = Set(approvals.map(\.workspaceKey))
        canRun = ready.intersection(approvals.map(\.serverID))
    }

    var steps: [SettingsChainStep] {
        [
            SettingsChainStep(
                title: "1. You install", text: "Rafu downloads the server",
                state: ready.isEmpty ? "No server yet" : "\(Self.servers(ready.count)) ready",
                isReady: !ready.isEmpty),
            SettingsChainStep(
                title: "2. You trust a workspace", text: "Rafu asks in that window",
                state: trustedWorkspaces.isEmpty
                    ? "No workspace yet"
                    : trustedWorkspaces.count == 1
                        ? "1 workspace" : "\(trustedWorkspaces.count) workspaces",
                isReady: !trustedWorkspaces.isEmpty),
            SettingsChainStep(
                title: "3. The server runs",
                text: "only for that workspace, and stops when idle",
                state: canRun.isEmpty
                    ? "No server can run" : "\(Self.servers(canRun.count)) can run",
                isReady: !canRun.isEmpty),
        ]
    }

    var result: String {
        steps.map(\.words).joined(separator: ". ") + ". No server runs without the first two steps."
    }

    private static func servers(_ count: Int) -> String {
        count == 1 ? "1 server" : "\(count) servers"
    }
}

nonisolated extension LanguageServersCatalogModel.InstallState {
    /// The server is on this Mac.
    var isReady: Bool {
        switch self {
        case .installed, .availableViaToolchain: true
        case .notInstalled, .unavailableToolchain, .prerequisiteMissing: false
        }
    }
}

struct LanguageServerPicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let rows: [LanguageServersCatalogModel.CatalogRowState]
    let approvals: [WorkspaceTrustSettingsModel.TrustApprovalRow]

    var body: some View {
        let shown = Self.shown(rows: rows, approvals: approvals, hovered: preview?.hovered)
        let description = LanguageServerDescription(rows: shown.rows, approvals: shown.approvals)
        SettingsPicture(result: description.result) {
            SettingsChainDrawing(steps: description.steps)
        }
    }

    /// The state after the button below the pointer: a server is installed or
    /// uninstalled, or an approval is revoked.
    static func shown(
        rows: [LanguageServersCatalogModel.CatalogRowState],
        approvals: [WorkspaceTrustSettingsModel.TrustApprovalRow],
        hovered: SettingsPreviewModel.Hover?
    ) -> (
        rows: [LanguageServersCatalogModel.CatalogRowState],
        approvals: [WorkspaceTrustSettingsModel.TrustApprovalRow]
    ) {
        guard let hovered, case .choice(let id) = hovered.value else { return (rows, approvals) }
        var rows = rows
        switch hovered.row {
        case .trustedWorkspaces:
            return (rows, approvals.filter { $0.id != id })
        case .languageServers, .customServer:
            for index in rows.indices where rows[index].id == id {
                rows[index].installState =
                    rows[index].installState.isReady
                    ? .notInstalled : .installed(version: "")
            }
        case .serverPack:
            let members = ServerPack.all.first { $0.id == id }?.serverIDs ?? []
            for index in rows.indices where members.contains(rows[index].id) {
                rows[index].installState = .installed(version: "")
            }
        default: break
        }
        return (rows, approvals)
    }
}
