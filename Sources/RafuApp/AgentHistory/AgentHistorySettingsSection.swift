import AppKit
import RafuCore
import SwiftUI

/// Settings ▸ Agents ▸ Agent History: which providers the History navigator
/// reads, and the folders it reads them from. A change rescans only if the
/// index was already loaded; Settings alone never starts a scan.
struct AgentHistorySettingsSection: View {
    @AppStorage(AgentHistoryStore.showsClaudeCodeKey) private var showsClaudeCode = true
    @AppStorage(AgentHistoryStore.showsCodexKey) private var showsCodex = true
    @AppStorage(AgentHistoryStore.showsAntigravityKey) private var showsAntigravity = true
    @AppStorage(AgentHistoryStore.showsGrokBuildKey) private var showsGrokBuild = true
    @State private var missing: Set<SettingsRowID> = []

    private let locations = AgentHistoryLocations.resolve()

    var body: some View {
        SettingsSection(
            SettingsRowID.historyClaudeCode.info.section,
            note: AgentsSettingsPresentation.historyNote
        ) {
            row(.historyClaudeCode, isOn: $showsClaudeCode)
            row(.historyCodex, isOn: $showsCodex)
            row(.historyAntigravity, isOn: $showsAntigravity)
            row(.historyGrokBuild, isOn: $showsGrokBuild)
        }
        .onSettingsPageShown(findFolders)
        .onChange(of: showsClaudeCode) { _, _ in rescanIfLoaded() }
        .onChange(of: showsCodex) { _, _ in rescanIfLoaded() }
        .onChange(of: showsAntigravity) { _, _ in rescanIfLoaded() }
        .onChange(of: showsGrokBuild) { _, _ in rescanIfLoaded() }
    }

    private func row(_ id: SettingsRowID, isOn: Binding<Bool>) -> some View {
        let folder = folder(id)
        let exists = !missing.contains(id)
        return SettingsSwitchRow(
            id, isOn: isOn,
            text: AgentsSettingsPresentation.history(
                isOn.wrappedValue,
                path: folder.map {
                    AgentHistoryPath.abbreviated($0.path, home: NSHomeDirectory())
                }, exists: exists)
        ) {
            if let folder {
                RafuIconButton(
                    "Show the \(id.title) folder in Finder", icon: "folder",
                    tooltip: exists ? "Show in Finder" : "This folder was not found", size: 24,
                    iconSize: 13
                ) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                .disabled(!exists)
            }
        }
    }

    private func folder(_ id: SettingsRowID) -> URL? {
        switch id {
        case .historyClaudeCode: locations.claudeProjectsDirectory
        case .historyCodex: locations.codexSessionsDirectory
        case .historyAntigravity: locations.antigravityDirectory
        case .historyGrokBuild: locations.grokDirectory
        default: nil
        }
    }

    private func findFolders() {
        let rows: [SettingsRowID] = [
            .historyClaudeCode, .historyCodex, .historyAntigravity, .historyGrokBuild,
        ]
        missing = Set(rows.filter { folder($0).map(Self.isFolder) == false })
    }

    private func rescanIfLoaded() {
        let store = AgentHistoryStore.shared
        guard store.phase != .idle else { return }
        store.refresh()
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
