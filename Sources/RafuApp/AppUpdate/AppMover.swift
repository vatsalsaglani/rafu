import Darwin
import Foundation
import OSLog

/// Installs the app bundle in `~/Applications` (a copy, then the source to
/// the Trash when it can go) and starts the new copy after this process
/// exits. The file steps take explicit paths and an injected trash
/// function, so tests run them in a temporary folder.
nonisolated struct AppMover: Sendable {
    enum MoveError: Error, Equatable {
        /// A bundle is at the destination and the user did not confirm that
        /// Rafu may move it to the Trash.
        case destinationExists(URL)
    }

    private var fileManager: FileManager { .default }

    /// True when something is already at `destination`.
    func destinationExists(_ destination: URL) -> Bool {
        fileManager.fileExists(atPath: destination.path(percentEncoded: false))
    }

    /// Creates the parent folder of `destination` (0755) when it is missing,
    /// moves an existing item at `destination` to the Trash only when
    /// `replaceExisting` is true, and then COPIES `source` to `destination`.
    ///
    /// A copy, not a move, for two reasons. A user who starts Rafu from the
    /// mounted disk image runs it from a read-only volume, so a move cannot
    /// remove the source. And a same-volume move keeps the bundle's inodes:
    /// a sync app (for example Google Drive mirroring ~/Downloads) can have
    /// hard-linked them, and Gatekeeper then refuses the moved app with
    /// "external hard link" ("Rafu is damaged"). `FileManager.copyItem`
    /// gives new inodes (an APFS clone on the same volume, a real copy across
    /// volumes) and keeps symbolic links inside frameworks as links.
    ///
    /// After the copy, `clearQuarantine` runs on the new bundle only. The
    /// copy keeps `com.apple.quarantine` from the download, and macOS would
    /// run it from an App Translocation copy again. A failure to clear it
    /// does not undo the copy; the result is false then.
    ///
    /// Last, the source goes to the Trash through `trash`, but only when its
    /// volume is writable (`isReadOnlyVolume`). A failure to trash it is
    /// logged and does not fail the install.
    @discardableResult
    func move(
        source: URL, to destination: URL, replaceExisting: Bool,
        trash: @Sendable (URL) async throws -> Void,
        clearQuarantine: @Sendable (URL) throws -> Void = AppMover.removeQuarantine,
        isReadOnlyVolume: @Sendable (URL) -> Bool = AppMover.isOnReadOnlyVolume
    ) async throws -> Bool {
        let folder = destination.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: folder.path(percentEncoded: false)) {
            try fileManager.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o755])
        }
        if destinationExists(destination) {
            guard replaceExisting else { throw MoveError.destinationExists(destination) }
            try await trash(destination)
        }
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            // Do not leave half a bundle in ~/Applications.
            try? fileManager.removeItem(at: destination)
            throw error
        }
        let cleared: Bool
        do {
            try clearQuarantine(destination)
            cleared = true
        } catch {
            cleared = false
        }
        if isReadOnlyVolume(source) {
            Self.logger.info("Move to Applications: the source is on a read-only volume; kept")
        } else {
            do {
                try await trash(source)
            } catch {
                let failure = error as NSError
                Self.logger.error(
                    """
                    Move to Applications: the source was not moved to the Trash: \
                    domain=\(failure.domain, privacy: .public) code=\(failure.code, privacy: .public) \
                    path=\(source.path(percentEncoded: false), privacy: .private)
                    """)
            }
        }
        return cleared
    }

    private static let logger = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "AppUpdate")

    /// True when `url` is on a read-only volume, such as a mounted disk
    /// image. False when the volume cannot be read: then Rafu tries the
    /// Trash, and a failure there is only logged.
    static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
    }

    static let xattrExecutable = URL(filePath: "/usr/bin/xattr")

    /// `xattr -dr com.apple.quarantine <bundle>`. The path is one argument.
    static func quarantineArguments(for bundleURL: URL) -> [String] {
        ["-dr", "com.apple.quarantine", bundleURL.path(percentEncoded: false)]
    }

    /// Removes the quarantine attribute from the bundle that Rafu just moved.
    /// The user asked for the move, so this is allowed. `xattr` exits with 0
    /// when the attribute is already gone.
    static func removeQuarantine(from bundleURL: URL) throws {
        let process = Process()
        process.executableURL = xattrExecutable
        process.arguments = quarantineArguments(for: bundleURL)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw QuarantineError.xattrFailed }
    }

    enum QuarantineError: Error, Equatable {
        case xattrFailed
    }
}

/// Starts the moved copy after this process exits.
nonisolated enum AppRelauncher {
    /// A fixed script; the process id and the app path are arguments, never
    /// part of the script text. It waits at most 30 seconds for the old
    /// process to exit, then opens the app.
    static let script = """
        pid="$1"; app="$2"; n=0
        while /bin/kill -0 "$pid" 2>/dev/null; do
          n=$((n+1)); [ "$n" -gt 300 ] && break
          /bin/sleep 0.1
        done
        exec /usr/bin/open "$app"
        """

    static let executable = URL(filePath: "/bin/sh")

    static func arguments(processIdentifier: Int32, appURL: URL) -> [String] {
        [
            "-c", script, "rafu-relaunch", String(processIdentifier),
            appURL.path(percentEncoded: false),
        ]
    }

    /// Starts the waiting script. The caller then quits the app.
    static func scheduleRelaunch(of appURL: URL) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments(
            processIdentifier: ProcessInfo.processInfo.processIdentifier, appURL: appURL)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// The original path of an app that macOS runs from an App Translocation
/// copy. Security.framework exports the function but has no public header,
/// so it is looked up at run time; nil when it is not there or fails.
nonisolated enum AppTranslocation {
    private typealias CreateOriginalPath =
        @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?

    static func originalURL(of translocatedURL: URL) -> URL? {
        guard
            let handle = dlopen(
                "/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
            let symbol = dlsym(handle, "SecTranslocateCreateOriginalPathForURL")
        else { return nil }
        let function = unsafeBitCast(symbol, to: CreateOriginalPath.self)
        guard let original = function(translocatedURL as CFURL, nil)?.takeRetainedValue() else {
            return nil
        }
        let url = original as URL
        return url.path(percentEncoded: false).contains("/AppTranslocation/") ? nil : url
    }
}
