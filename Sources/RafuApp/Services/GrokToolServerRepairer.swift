import Foundation
import OSLog
import RafuCore

/// Re-points the `command` of Rafu's Grok Build tool entry
/// (`<grok home>/config.toml`, `[mcp_servers.rafu]` or `rafu-lightning`) at
/// the bundle that runs, with the rules of `BundledCLIPathRepairPolicy`. It
/// changes only the exact block that a reviewed Connect wrote, and only when
/// its command names a Rafu bundle that is gone or temporary. It never
/// creates a block or a file. It writes only through `plan` and `apply`
/// (backup, file mode kept, no symbolic link, refusal when the file changed
/// after the read). A block that the user or Grok changed keeps the reviewed
/// "Update…" path in the Agents pane. The model is
/// `AntigravityToolServerRepairer`.
nonisolated struct GrokToolServerRepairer: Sendable {
    let source: URL
    let destination: URL
    /// The entry name: `rafu` or `rafu-lightning`. Each app copy reads only
    /// its own name.
    let identity: RafuAppIdentity
    let homeDirectory: URL

    init(
        source: URL = CLIInstaller().source,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        destination: URL? = nil,
        identity: RafuAppIdentity = .current
    ) {
        self.source = source
        self.homeDirectory = homeDirectory
        self.destination =
            destination
            ?? GrokToolServerConfiguration.destination(
                home: homeDirectory, environment: environment)
        self.identity = identity
    }

    private static let logger = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "CLI")

    @concurrent
    @discardableResult
    func repairIfNeeded() async -> BundledCLIPathRepairPolicy.Decision {
        let fileManager = FileManager.default
        let entryName = GrokToolServerConfiguration.entryName(for: identity)
        let targetPath = source.path(percentEncoded: false)
        let entry = GrokToolServerConfiguration.readRafuEntryCommand(
            destination: destination, entryName: entryName)
        let decision = BundledCLIPathRepairPolicy.decision(
            linkDestination: entry?.command,
            destinationExists: entry.map { fileManager.fileExists(atPath: $0.command) } ?? false,
            newTargetPath: targetPath,
            newTargetIsExecutable: fileManager.isExecutableFile(atPath: targetPath),
            homeDirectory: homeDirectory.path(percentEncoded: false))
        guard decision == .repoint, let entry else {
            Self.logger.info("Grok Build tool entry: \(decision.logName, privacy: .public)")
            return decision
        }
        do {
            let change = try GrokToolServerConfiguration.plan(
                destination: destination, existing: entry.existing, cliPath: targetPath,
                entryName: entryName, removing: false)
            try GrokToolServerConfiguration.apply(change)
        } catch {
            Self.logger.error(
                "Grok Build tool entry: not repaired (\(String(describing: error), privacy: .public))"
            )
            return .leave(.failed)
        }
        Self.logger.info("Grok Build tool entry: repoint")
        return .repoint
    }
}
