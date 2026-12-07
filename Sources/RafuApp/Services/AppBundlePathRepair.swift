import Foundation
import RafuCore

/// The one entry point for the repair of the stored paths into the app
/// bundle, at launch and right after "Move and Restart". Three places hold
/// such a path: the `rafu` terminal link (`CLILinkRepairer`), the Antigravity
/// tool entry (`AntigravityToolServerRepairer`) and the Grok Build tool entry
/// (`GrokToolServerRepairer`). Hook entries name the installed helper copy
/// outside the bundle, and the tool servers of Ensemble terminals get the
/// path at each start, so they need no repair.
nonisolated enum AppBundlePathRepair {
    struct Result: Equatable, Sendable {
        let link: BundledCLIPathRepairPolicy.Decision
        let toolEntry: BundledCLIPathRepairPolicy.Decision
        let grokToolEntry: BundledCLIPathRepairPolicy.Decision
    }

    /// The link repair, then the two entry repairs, one after the other.
    /// Never throws and shows no UI.
    @discardableResult
    static func run(
        bundledCLI: URL = CLIInstaller().source,
        binDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".local/bin", directoryHint: .isDirectory),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        identity: RafuAppIdentity = .current
    ) async -> Result {
        let link = await CLILinkRepairer(
            source: bundledCLI, binDirectory: binDirectory, identity: identity,
            homeDirectory: homeDirectory
        ).repairIfNeeded()
        let toolEntry = await AntigravityToolServerRepairer(
            source: bundledCLI, homeDirectory: homeDirectory, identity: identity
        ).repairIfNeeded()
        let grokToolEntry = await GrokToolServerRepairer(
            source: bundledCLI, homeDirectory: homeDirectory, environment: environment,
            identity: identity
        ).repairIfNeeded()
        return Result(link: link, toolEntry: toolEntry, grokToolEntry: grokToolEntry)
    }

    /// Runs the repair off the main actor. After a repair of a tool entry,
    /// reads that agent's files again, so the Agents pane does not show
    /// "Needs update" for an entry that is correct again.
    @MainActor
    static func runAtLaunch() {
        Task(priority: .utility) {
            let result = await run()
            if result.toolEntry == .repoint {
                _ = await AgentIntegrationStatusStore.shared.refresh(
                    .antigravity, includeTools: true)
            }
            if result.grokToolEntry == .repoint {
                _ = await AgentIntegrationStatusStore.shared.refresh(
                    .grokBuild, includeTools: true)
            }
        }
    }
}
