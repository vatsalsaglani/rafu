import Foundation
import RafuCore

/// The one entry point for the repair of the stored paths into the app
/// bundle, at launch and right after "Move and Restart". Two places hold
/// such a path: the `rafu` terminal link (`CLILinkRepairer`) and the
/// Antigravity tool entry (`AntigravityToolServerRepairer`). Hook entries
/// name the installed helper copy outside the bundle, and the tool servers
/// of Ensemble terminals get the path at each start, so they need no repair.
nonisolated enum AppBundlePathRepair {
    struct Result: Equatable, Sendable {
        let link: BundledCLIPathRepairPolicy.Decision
        let toolEntry: BundledCLIPathRepairPolicy.Decision
    }

    /// The link repair, then the entry repair, one after the other. Never
    /// throws and shows no UI.
    @discardableResult
    static func run(
        bundledCLI: URL = CLIInstaller().source,
        binDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".local/bin", directoryHint: .isDirectory),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        identity: RafuAppIdentity = .current
    ) async -> Result {
        let link = await CLILinkRepairer(
            source: bundledCLI, binDirectory: binDirectory, identity: identity,
            homeDirectory: homeDirectory
        ).repairIfNeeded()
        let toolEntry = await AntigravityToolServerRepairer(
            source: bundledCLI, homeDirectory: homeDirectory, identity: identity
        ).repairIfNeeded()
        return Result(link: link, toolEntry: toolEntry)
    }

    /// Runs the repair off the main actor. After a repair of the tool
    /// entry, reads the Antigravity files again, so the Agents pane does
    /// not show "Needs update" for an entry that is correct again.
    @MainActor
    static func runAtLaunch() {
        Task(priority: .utility) {
            let result = await run()
            guard result.toolEntry == .repoint else { return }
            _ = await AgentIntegrationStatusStore.shared.refresh(.antigravity, includeTools: true)
        }
    }
}
