import Darwin
import Foundation
import OSLog
import RafuCore

/// Whether Rafu may re-point a recorded path to its bundled `rafu` command
/// (a link destination, or the command of the Antigravity tool entry) at
/// the bundle that runs now. Pure, so each rule is tested without files.
///
/// Rafu re-points only a path that names a Rafu bundle that is gone or
/// temporary (Downloads, the Desktop, App Translocation), and only to a
/// permanent bundle. A path to a different installed copy that exists is
/// left alone: the copy that the user linked wins.
nonisolated enum BundledCLIPathRepairPolicy {
    enum Reason: Equatable, Sendable {
        /// The running bundle is a temporary App Translocation copy.
        case temporaryRunningCopy
        /// The running bundle has no executable `rafu` command.
        case missingBundledCLI
        /// No symbolic link (or no exact Rafu entry) at the recorded place.
        case notALink
        /// The recorded path is not a bundled Rafu command.
        case notARafuLink
        case alreadyCurrent
        /// The recorded path names a different installed copy that exists.
        case otherInstalledCopy
        /// The repair was due but did not happen (a file error, or the
        /// file changed during the repair).
        case failed
    }

    enum Decision: Equatable, Sendable {
        case repoint
        case leave(Reason)

        /// The decision name for the log. Holds no path.
        var logName: String {
            switch self {
            case .repoint: "repoint"
            case .leave(let reason): "leave (\(reason))"
            }
        }
    }

    /// The `.app` bundle path of a bundled Rafu command, or nil when `path`
    /// is not an absolute `…/<name>.app/Contents/SharedSupport/bin/rafu`.
    static func bundlePath(ofBundledCLI path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let components = (path as NSString).standardizingPath.split(
            separator: "/", omittingEmptySubsequences: true)
        guard components.count >= 5 else { return nil }
        let tail = components.suffix(4).map(String.init)
        guard tail == ["Contents", "SharedSupport", "bin", "rafu"] else { return nil }
        let bundle = components[components.count - 5]
        guard bundle.hasSuffix(".app"), bundle.count > ".app".count else { return nil }
        return "/" + components.dropLast(4).joined(separator: "/")
    }

    /// Rules 1 to 8, in this order. `linkDestination` is the recorded path,
    /// or nil when there is no link (or no exact entry).
    static func decision(
        linkDestination: String?, destinationExists: Bool, newTargetPath: String,
        newTargetIsExecutable: Bool, homeDirectory: String
    ) -> Decision {
        // 1. A translocated runner is temporary and read-only.
        if newTargetPath.contains("/AppTranslocation/") { return .leave(.temporaryRunningCopy) }
        // 2.
        guard newTargetIsExecutable else { return .leave(.missingBundledCLI) }
        // 3. Never create a link.
        guard let linkDestination else { return .leave(.notALink) }
        // 4.
        guard let oldBundle = bundlePath(ofBundledCLI: linkDestination),
            let newBundle = bundlePath(ofBundledCLI: newTargetPath)
        else { return .leave(.notARafuLink) }
        // 5.
        if standardized(linkDestination) == standardized(newTargetPath) {
            return .leave(.alreadyCurrent)
        }
        // 6. A broken link.
        guard destinationExists else { return .repoint }
        // 7. A temporary old copy, and a permanent runner.
        let oldIsTemporary =
            AppLocationPolicy.moveReason(bundlePath: oldBundle, homeDirectory: homeDirectory)
            != nil
        let newIsTemporary =
            AppLocationPolicy.moveReason(bundlePath: newBundle, homeDirectory: homeDirectory)
            != nil
        if oldIsTemporary, !newIsTemporary { return .repoint }
        // 8. The copy that the user linked wins.
        return .leave(.otherInstalledCopy)
    }

    private static func standardized(_ path: String) -> String {
        (path as NSString).standardizingPath
    }
}

/// Re-points `~/.local/bin/rafu` (or `rafu-lightning`) at the bundle that
/// runs, when the link is broken or names a temporary copy. It never creates
/// the link and never changes a regular file, a directory or a link that is
/// not Rafu's. Never throws and shows no UI.
nonisolated struct CLILinkRepairer: Sendable {
    let source: URL
    let binDirectory: URL
    /// The link name: `rafu` or `rafu-lightning`. Each app copy reads only
    /// its own name.
    let identity: RafuAppIdentity
    let homeDirectory: URL

    init(
        source: URL = CLIInstaller().source,
        binDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".local/bin", directoryHint: .isDirectory),
        identity: RafuAppIdentity = .current,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.source = source
        self.binDirectory = binDirectory
        self.identity = identity
        self.homeDirectory = homeDirectory
    }

    private static let logger = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "CLI")

    @concurrent
    @discardableResult
    func repairIfNeeded() async -> BundledCLIPathRepairPolicy.Decision {
        let fileManager = FileManager.default
        let link = binDirectory.appending(path: identity.cliName)
        let linkPath = link.path(percentEncoded: false)
        let targetPath = source.path(percentEncoded: false)
        // Does not follow the link; throws for a missing item or a regular
        // file or a directory.
        let destination = try? fileManager.destinationOfSymbolicLink(atPath: linkPath)
        let decision = BundledCLIPathRepairPolicy.decision(
            linkDestination: destination,
            destinationExists: destination.map { fileManager.fileExists(atPath: $0) } ?? false,
            newTargetPath: targetPath,
            newTargetIsExecutable: fileManager.isExecutableFile(atPath: targetPath),
            homeDirectory: homeDirectory.path(percentEncoded: false))
        guard decision == .repoint, let destination else {
            Self.logger.info("Command link: \(decision.logName, privacy: .public)")
            return decision
        }
        let result = repoint(linkPath: linkPath, expected: destination, targetPath: targetPath)
        Self.logger.info("Command link: \(result.logName, privacy: .public)")
        return result
    }

    /// Makes a new link beside the old one, checks that the old one did not
    /// change, then renames the new link over it (atomic; the rename
    /// replaces the link itself, not its target).
    private func repoint(linkPath: String, expected: String, targetPath: String)
        -> BundledCLIPathRepairPolicy.Decision
    {
        let fileManager = FileManager.default
        let temporary = binDirectory.appending(
            path: ".\(identity.cliName).\(UUID().uuidString).tmp"
        )
        .path(percentEncoded: false)
        do {
            try fileManager.createSymbolicLink(atPath: temporary, withDestinationPath: targetPath)
        } catch {
            Self.logger.error("Command link: the new link was not made")
            return .leave(.failed)
        }
        guard (try? fileManager.destinationOfSymbolicLink(atPath: linkPath)) == expected else {
            try? fileManager.removeItem(atPath: temporary)
            Self.logger.info("Command link: changed during the repair")
            return .leave(.failed)
        }
        guard Darwin.rename(temporary, linkPath) == 0 else {
            let code = errno
            try? fileManager.removeItem(atPath: temporary)
            Self.logger.error("Command link: rename failed, errno \(code, privacy: .public)")
            return .leave(.failed)
        }
        return .repoint
    }
}
