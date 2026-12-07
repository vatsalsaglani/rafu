import Foundation

/// The removal of Rafu's old Cursor CLI entries from `~/.cursor/hooks.json`.
///
/// Grok Build took the place of the Cursor CLI. An older Rafu wrote one flat
/// entry for each Cursor event (`{"command": "'<helper>' cursor '<spool>'",
/// "timeout": 1}`). Grok does not run them (Cursor's own entries are off by
/// default in Grok), and the new helper ignores the `cursor` argument, so
/// they are inert. They are removed only inside the reviewed Grok Build
/// Connect, never silently.
///
/// The plan removes each flat entry whose `command` runs this app's helper,
/// and nothing else: `version`, every other entry and every other key stay.
/// The file is not deleted. Each app copy removes only the entries of its own
/// helper.
public enum LegacyCursorHookCleanup {
    /// One reviewed removal. `after` is the whole new file.
    public struct Change: Equatable, Sendable {
        public let destination: URL
        public let before: Data
        public let after: Data
        /// The exact entries removed, as JSON, for the review.
        public let preview: String
        /// The Cursor event names that lose an entry.
        public let changedEvents: [String]
    }

    /// `~/.cursor/hooks.json`.
    public static func destination(home: URL) -> URL {
        home.appending(path: ".cursor", directoryHint: .isDirectory)
            .appending(path: "hooks.json")
    }

    /// Plans the removal for the file bytes `existing`. `nil` when there is
    /// nothing to remove, or when the file is not a JSON object with a
    /// `hooks` object (Rafu then leaves it as it is).
    public static func plan(existing: Data?, helper: URL, destination: URL) -> Change? {
        guard let existing, existing.count <= AgentHookConfiguration.maximumConfigurationBytes,
            var document = try? AgentHookConfiguration.parse(existing),
            var hooks = document["hooks"] as? [String: Any]
        else { return nil }
        var removed: [String: [[String: Any]]] = [:]
        for (event, value) in hooks {
            guard let entries = value as? [[String: Any]] else { continue }
            var kept: [[String: Any]] = []
            var dropped: [[String: Any]] = []
            for entry in entries {
                if let command = entry["command"] as? String, entry["hooks"] == nil,
                    AgentHookConfiguration.isRafuCommand(command, helper: helper)
                {
                    dropped.append(entry)
                } else {
                    kept.append(entry)
                }
            }
            guard !dropped.isEmpty else { continue }
            removed[event] = dropped
            if kept.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = kept
            }
        }
        guard !removed.isEmpty else { return nil }
        document["hooks"] = hooks
        let options: JSONSerialization.WritingOptions = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        guard let after = try? JSONSerialization.data(withJSONObject: document, options: options),
            let preview = try? JSONSerialization.data(
                withJSONObject: ["hooks": removed], options: options)
        else { return nil }
        return Change(
            destination: destination,
            before: existing,
            after: after + Data("\n".utf8),
            preview: String(decoding: preview, as: UTF8.self),
            changedEvents: removed.keys.sorted())
    }

    /// Reads `destination` and plans the removal. `nil` when the file is
    /// absent, is a symbolic link, is too large, or has nothing to remove.
    /// Blocking: call it off the main actor. Writes nothing.
    public static func prepare(destination: URL, helper: URL) -> Change? {
        guard let existing = try? AgentHookInstaller.readConfiguration(at: destination) else {
            return nil
        }
        return plan(existing: existing, helper: helper, destination: destination)
    }

    /// Writes a reviewed removal, only when the file is byte for byte what
    /// was reviewed. Keeps a timestamped backup beside it and the file's
    /// mode, and writes through a temporary file and a rename. Returns the
    /// backup URL. Blocking: call it off the main actor.
    @discardableResult
    public static func apply(_ change: Change, now: Date = Date()) throws -> URL {
        let current = try AgentHookInstaller.readConfiguration(at: change.destination)
        guard current == change.before else {
            throw AgentHookConfigurationError.changedSinceReview
        }
        let fileManager = FileManager.default
        var permissions = 0o600
        if let attributes = try? fileManager.attributesOfItem(atPath: change.destination.path),
            let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue
        {
            permissions = mode & 0o777
        }
        let backup = AgentHookInstaller.backupURL(for: change.destination, at: now)
        guard
            fileManager.createFile(
                atPath: backup.path, contents: change.before,
                attributes: [.posixPermissions: 0o600])
        else { throw AgentHookConfigurationError.fileSystemFailure }
        try AgentHookInstaller.writeReplacing(
            change.after, to: change.destination, permissions: permissions)
        return backup
    }
}
