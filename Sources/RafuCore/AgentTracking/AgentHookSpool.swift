import Foundation

/// Where agent tracking keeps its files, below the app identity's own
/// Application Support folder (`RafuAppIdentity.applicationSupportRoot`):
///
/// - `AgentTracking/spool/`: one JSON file per hook event (0700 directory,
///   0600 files). The helper writes; the app reads and deletes.
/// - `AgentTracking/bin/rafu-agent-events`: the hook helper copied out of the
///   app bundle on Connect, so hook commands survive an app move or update.
public struct AgentTrackingPaths: Equatable, Sendable {
    public static let helperName = "rafu-agent-events"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public init(
        identity: RafuAppIdentity,
        baseDirectory: URL = RafuAppIdentity.defaultApplicationSupportBaseDirectory
    ) {
        root = identity.applicationSupportRoot(baseDirectory: baseDirectory)
            .appending(path: "AgentTracking", directoryHint: .isDirectory)
    }

    public var spool: URL { root.appending(path: "spool", directoryHint: .isDirectory) }

    /// `AgentTracking/answers/`: the private channel back to a waiting helper
    /// (0700 directory, 0600 files). See `AgentAnswerChannel`.
    public var answers: URL { Self.answersDirectory(forSpool: spool) }

    /// The answers folder that belongs to `spool`: its sibling. The helper
    /// derives it from its spool argument, so the two app identities never
    /// share an answer channel.
    public static func answersDirectory(forSpool spool: URL) -> URL {
        spool.deletingLastPathComponent().appending(path: "answers", directoryHint: .isDirectory)
    }

    /// `AgentTracking/answers-antigravity/`: holds only the watch lock of
    /// Antigravity's answer mode (`AgentAnswerWatchLock`). Rafu holds it
    /// while it can answer `agy` requests; the helper writes a `PreToolUse`
    /// event (with its command) only while it is held. No answer file is
    /// ever written there: an `agy` answer is a key press. Separate from
    /// `answers`, so Claude Code's helpers never wait for an `agy` watch.
    public var antigravityAnswers: URL { Self.antigravityAnswersDirectory(forSpool: spool) }

    /// The Antigravity watch-lock folder that belongs to `spool`.
    public static func antigravityAnswersDirectory(forSpool spool: URL) -> URL {
        spool.deletingLastPathComponent()
            .appending(path: "answers-antigravity", directoryHint: .isDirectory)
    }

    /// `AgentTracking/answers-grok/`: holds only the watch lock of Grok
    /// Build's answer mode, as `antigravityAnswers` does for Antigravity.
    /// Rafu holds it while it can answer `grok` requests; the helper writes
    /// a `PreToolUse` event (with its request summary) only while it is
    /// held. A `grok` answer is a key press: no answer file is written.
    public var grokAnswers: URL { Self.grokAnswersDirectory(forSpool: spool) }

    /// The Grok Build watch-lock folder that belongs to `spool`.
    public static func grokAnswersDirectory(forSpool spool: URL) -> URL {
        spool.deletingLastPathComponent()
            .appending(path: "answers-grok", directoryHint: .isDirectory)
    }

    /// `AgentTracking/messages-antigravity/`: one empty marker file for each
    /// Ensemble terminal whose Antigravity agent has Ensemble messages that
    /// wait (0700 directory, 0600 files; `AntigravityMessageNote`). The
    /// bridge writes a marker; the `Stop` hook helper deletes it once and
    /// tells `agy` that messages wait.
    public var antigravityMessageNotes: URL {
        Self.antigravityMessageNotesDirectory(forSpool: spool)
    }

    /// The Antigravity message marker folder that belongs to `spool`: its
    /// sibling, so the two app identities never share a marker.
    public static func antigravityMessageNotesDirectory(forSpool spool: URL) -> URL {
        spool.deletingLastPathComponent()
            .appending(path: "messages-antigravity", directoryHint: .isDirectory)
    }

    /// `AgentTracking/wait-antigravity/`: one empty arm marker for each
    /// Ensemble terminal whose Antigravity agent has no message waiter
    /// (`rafu-wait-messages`). Same rules as `antigravityMessageNotes`; the
    /// `Stop` hook helper deletes it once and asks `agy` to start a waiter.
    public static func antigravityWaitNotesDirectory(forSpool spool: URL) -> URL {
        spool.deletingLastPathComponent()
            .appending(path: "wait-antigravity", directoryHint: .isDirectory)
    }

    /// The app identity whose Application Support folder holds `spool`
    /// (`…/Rafu Lightning/AgentTracking/spool` is Rafu Lightning). Every
    /// other path reads as the release app. The hook helper uses it to name
    /// the tool server entry of its own app.
    public static func identity(forSpool spool: URL) -> RafuAppIdentity {
        let folder = spool.standardizedFileURL.deletingLastPathComponent()
            .deletingLastPathComponent().lastPathComponent
        return folder == RafuAppIdentity.lightning.applicationSupportDirectory
            ? .lightning : .release
    }

    public var helper: URL {
        root.appending(path: "bin", directoryHint: .isDirectory)
            .appending(path: Self.helperName, directoryHint: .notDirectory)
    }

    /// The helper accepts only a spool argument of this shape, so a mistyped
    /// hook command cannot make it write somewhere else.
    public static func isSpoolDirectory(_ url: URL) -> Bool {
        let components = url.standardizedFileURL.pathComponents
        return url.path.hasPrefix("/") && components.count >= 3
            && components.suffix(2) == ["AgentTracking", "spool"]
    }
}

public enum AgentHookSpoolError: Error, Equatable, Sendable {
    case symlinkedDirectory
    case spoolFull
    case eventTooLarge
}

/// The spool file format and its bounds. The helper calls `write`; the app
/// calls `drain`. Both sides use only file-system calls, so both are tested on
/// any platform.
public enum AgentHookSpool {
    /// The largest spool file, in bytes. A Claude permission request (answer
    /// mode) carries up to 2 KiB of command text, or up to 4 KiB of file
    /// change body and a path, and JSON may double each. 64 KiB holds the
    /// worst case with room to spare.
    public static let maximumFileBytes = 65_536
    /// The helper stops writing when the spool holds this many files (the app
    /// is not running or not draining).
    public static let maximumFiles = 2_048
    /// At most this many files are read per drain, oldest first.
    public static let drainLimit = 256

    /// Writes `event` as `<id>.json` (0600) into `directory` (0700). The file
    /// is created under a hidden temporary name and renamed into place, so
    /// the app never reads a partial file.
    public static func write(_ event: AgentHookEvent, to directory: URL) throws {
        let fileManager = FileManager.default
        try requireRealDirectoryPath(directory)
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        guard try fileManager.contentsOfDirectory(atPath: directory.path).count < maximumFiles
        else { throw AgentHookSpoolError.spoolFull }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(event)
        guard data.count <= maximumFileBytes else { throw AgentHookSpoolError.eventTooLarge }
        let name = event.id.uuidString + ".json"
        let temporary = directory.appending(path: "." + name + ".tmp")
        guard
            fileManager.createFile(
                atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        do {
            try fileManager.moveItem(at: temporary, to: directory.appending(path: name))
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
    }

    /// Reads at most `limit` spool files, oldest first by modification date,
    /// and deletes each file it read, valid or not. Returns the valid events
    /// sorted by event time. A missing spool gives an empty result.
    public static func drain(directory: URL, limit: Int = drainLimit) throws -> [AgentHookEvent] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        try requireRealDirectoryPath(directory)
        let keys: [URLResourceKey] = [
            .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
        ]
        let candidates = try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "json" }
        .map { url in (url, try? url.resourceValues(forKeys: Set(keys))) }
        .sorted { lhs, rhs in
            let left = lhs.1?.contentModificationDate ?? .distantPast
            let right = rhs.1?.contentModificationDate ?? .distantPast
            return left == right
                ? lhs.0.lastPathComponent < rhs.0.lastPathComponent : left < right
        }
        .prefix(max(0, limit))
        var events: [AgentHookEvent] = []
        let decoder = JSONDecoder()
        for (url, values) in candidates {
            defer { try? fileManager.removeItem(at: url) }
            guard values?.isSymbolicLink != true, values?.isRegularFile == true,
                (values?.fileSize ?? Int.max) <= maximumFileBytes,
                let data = try? Data(contentsOf: url),
                let event = try? decoder.decode(AgentHookEvent.self, from: data),
                event.schemaVersion == AgentHookEvent.currentSchemaVersion
            else { continue }
            events.append(event)
        }
        return events.sorted { lhs, rhs in
            lhs.time == rhs.time ? lhs.id.uuidString < rhs.id.uuidString : lhs.time < rhs.time
        }
    }

    /// Refuses a spool (or its `AgentTracking` parent) that is a symbolic
    /// link. Only these two components are checked: system paths such as
    /// `/var` on macOS are links themselves.
    static func requireRealDirectoryPath(_ directory: URL) throws {
        if AgentTrackingFileCheck.isSymbolicLink(directory)
            || AgentTrackingFileCheck.isSymbolicLink(directory.deletingLastPathComponent())
        {
            throw AgentHookSpoolError.symlinkedDirectory
        }
    }
}

/// `lstat`-style checks that never follow the final link.
enum AgentTrackingFileCheck {
    static func isSymbolicLink(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return false
        }
        return (attributes[.type] as? FileAttributeType) == .typeSymbolicLink
    }
}
