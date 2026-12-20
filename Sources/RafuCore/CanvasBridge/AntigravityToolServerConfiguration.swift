import Darwin
import Foundation

/// Rafu's one global tool-server entry for the Antigravity CLI (`agy`).
///
/// `agy` 1.5.20 has no per-launch tool server: `--settings` refuses
/// `mcpServers` and a folder given with `--add-dir` is not read in the
/// interactive screen (docs/references/antigravity-cli.md). So, after a
/// reviewed Connect in Settings, Rafu writes one entry in
/// `~/.gemini/config/mcp_config.json`:
///
///     "rafu": {"args": ["_canvas-mcp", "agy"], "command": "<app>/…/bin/rafu"}
///
/// The entry holds no `env` block and no token. The server it starts is
/// active only when Rafu's own `agy` wrapper started that `agy` in a Rafu
/// Ensemble terminal of the same app variant (`isActive`); everywhere else it
/// is inert: it answers with an empty tool list and opens no socket.
///
/// The merge keeps every other server. Keys are written sorted (the same as
/// the hook merge), so the file's key order is not kept.
public nonisolated enum AntigravityToolServerConfiguration {
    /// The server arguments. An entry with Rafu's name and other arguments is
    /// not Rafu's, and Rafu never changes it.
    public static let arguments = ["_canvas-mcp", "agy"]

    /// The marker that only Rafu's `agy` wrapper sets, and only for an
    /// interactive start with a connected entry.
    public static let attachKey = "RAFU_CANVAS_AGY"

    /// Whether the wrapper passes `--settings` with permission rules for
    /// Rafu's own tools. Unverified that the rules remove `agy`'s question; if
    /// the hand test fails, set this to `false`: `agy` then asks for each Rafu
    /// tool in the terminal. Rafu never writes `agy`'s settings file.
    public static let sendsPermissionRules = true

    /// The tools of the bridge that are not in `CanvasAgentTool`.
    static let messagingToolNames = ["list_connections", "send_message", "receive_messages"]

    public enum Status: Equatable, Sendable {
        case notConnected
        case connected
        /// An entry with Rafu's name and arguments names another program (the
        /// app moved). Settings offers "Update…".
        case stale
    }

    /// One reviewed change of the file.
    public struct Change: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let destination: URL
        public let removing: Bool
        public let entryName: String
        /// The JSON fragment that Connect adds or Disconnect removes.
        public let preview: String
        /// Nothing to write.
        public let isNoOp: Bool
        public let before: Data?
        public let after: Data
    }

    /// `rafu-lightning` for Rafu Lightning, else `rafu`. Two names keep the
    /// two app variants apart in the one shared file.
    public static func entryName(for identity: RafuAppIdentity) -> String {
        identity.isLightning ? "rafu-lightning" : "rafu"
    }

    /// `<home>/.gemini/config/mcp_config.json`.
    public static func destination(home: URL) -> URL {
        home.appending(path: ".gemini", directoryHint: .isDirectory)
            .appending(path: "config", directoryHint: .isDirectory)
            .appending(path: "mcp_config.json")
    }

    // MARK: Status

    public static func status(existing: Data?, cliPath: String, entryName: String) -> Status {
        guard let existing, let document = try? parse(existing),
            let servers = document["mcpServers"] as? [String: Any],
            let entry = servers[entryName] as? [String: Any],
            isRafuEntry(entry)
        else { return .notConnected }
        guard let command = entry["command"] as? String else { return .stale }
        return samePath(command, cliPath) ? .connected : .stale
    }

    /// The status of the file on disk. A read error counts as not connected.
    public static func readStatus(home: URL, cliPath: String, entryName: String) -> Status {
        readStatus(destination: destination(home: home), cliPath: cliPath, entryName: entryName)
    }

    /// The status of the file at `destination`. A read error counts as not
    /// connected.
    public static func readStatus(destination: URL, cliPath: String, entryName: String)
        -> Status
    {
        guard let data = try? AgentHookInstaller.readConfiguration(at: destination) else {
            return .notConnected
        }
        return status(existing: data, cliPath: cliPath, entryName: entryName)
    }

    /// The status of the file at `destination`, or `nil` when Rafu cannot
    /// tell: a symbolic link, a file over the size bound, a file that is not
    /// valid JSON, or a read error. A missing file is `.notConnected`. The
    /// agent connect notice uses it, so it never shows a false alarm.
    public static func readStatusIfKnown(destination: URL, cliPath: String, entryName: String)
        -> Status?
    {
        let existing: Data?
        do {
            existing = try AgentHookInstaller.readConfiguration(at: destination)
        } catch {
            return nil
        }
        if let existing, (try? parse(existing)) == nil { return nil }
        return status(existing: existing, cliPath: cliPath, entryName: entryName)
    }

    // MARK: Entry command (read only)

    /// The `command` of Rafu's entry, only when the entry is exactly the
    /// one that Connect writes: Rafu's arguments, the two keys `args` and
    /// `command`, and a string command. Otherwise nil. Writes nothing. The
    /// repair of a stale bundle path uses it, so an entry that the user
    /// edited is never repaired without a review.
    public static func rafuEntryCommand(existing: Data?, entryName: String) -> String? {
        guard let existing, let document = try? parse(existing),
            let servers = document["mcpServers"] as? [String: Any],
            let entry = servers[entryName] as? [String: Any],
            isRafuEntry(entry), entry.count == 2,
            let command = entry["command"] as? String
        else { return nil }
        return command
    }

    /// Reads the file at `destination` with the same refusals as the
    /// status read (a symbolic link, a file over the size bound), and
    /// returns its bytes and the command of Rafu's exact entry. Nil when
    /// the file is missing, cannot be read, or has no exact entry.
    public static func readRafuEntryCommand(destination: URL, entryName: String)
        -> (existing: Data, command: String)?
    {
        guard let data = try? AgentHookInstaller.readConfiguration(at: destination),
            let command = rafuEntryCommand(existing: data, entryName: entryName)
        else { return nil }
        return (data, command)
    }

    // MARK: Plan, prepare, apply

    /// Builds the change. Writes nothing.
    public static func plan(
        destination: URL, existing: Data?, cliPath: String, entryName: String, removing: Bool,
        id: UUID = UUID()
    ) throws(AgentHookConfigurationError) -> Change {
        if let existing, existing.count > AgentHookConfiguration.maximumConfigurationBytes {
            throw .configurationTooLarge
        }
        var document: [String: Any]
        do {
            document = try existing.map(parse) ?? [:]
        } catch let error as AgentHookConfigurationError {
            throw error
        } catch {
            throw .unparseableConfiguration
        }
        if let servers = document["mcpServers"], !(servers is [String: Any]) {
            throw .unexpectedStructure
        }
        var servers = document["mcpServers"] as? [String: Any] ?? [:]
        let current = servers[entryName]
        if let current {
            // An entry with our name that is not ours: change nothing.
            guard let entry = current as? [String: Any], isRafuEntry(entry) else {
                throw .unexpectedStructure
            }
        }
        let desired: [String: Any] = ["args": arguments, "command": cliPath]
        let isNoOp: Bool
        let previewEntry: [String: Any]
        if removing {
            isNoOp = current == nil
            previewEntry = (current as? [String: Any]) ?? desired
            servers.removeValue(forKey: entryName)
        } else {
            isNoOp = (current as? [String: Any]).map { isExact($0, cliPath: cliPath) } ?? false
            previewEntry = desired
            servers[entryName] = desired
        }
        document["mcpServers"] = servers
        let options: JSONSerialization.WritingOptions = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        do {
            let after = try JSONSerialization.data(withJSONObject: document, options: options)
            let preview = try JSONSerialization.data(
                withJSONObject: ["mcpServers": [entryName: previewEntry]], options: options)
            return Change(
                id: id, destination: destination, removing: removing, entryName: entryName,
                preview: String(decoding: preview, as: UTF8.self), isNoOp: isNoOp,
                before: existing, after: after + Data("\n".utf8))
        } catch {
            throw .unexpectedStructure
        }
    }

    /// Reads the file and builds the change. Writes nothing.
    public static func prepare(
        destination: URL, cliPath: String, entryName: String, removing: Bool
    ) throws(AgentHookConfigurationError) -> Change {
        let existing: Data?
        do {
            existing = try AgentHookInstaller.readConfiguration(at: destination)
        } catch let error as AgentHookConfigurationError {
            throw error
        } catch {
            throw .fileSystemFailure
        }
        return try plan(
            destination: destination, existing: existing, cliPath: cliPath,
            entryName: entryName, removing: removing)
    }

    /// Writes a reviewed change. Refuses when the file changed after the
    /// review. Saves a backup of an existing file first. Returns the backup.
    @discardableResult
    public static func apply(_ change: Change, now: Date = Date())
        throws(AgentHookConfigurationError) -> URL?
    {
        do {
            let current = try AgentHookInstaller.readConfiguration(at: change.destination)
            guard current == change.before else {
                throw AgentHookConfigurationError.changedSinceReview
            }
            guard !change.isNoOp else { return nil }
            let fileManager = FileManager.default
            let folder = change.destination.deletingLastPathComponent()
            if AgentTrackingFileCheck.isSymbolicLink(folder) {
                throw AgentHookConfigurationError.symlinkedConfiguration
            }
            try fileManager.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            var permissions = 0o600
            var backup: URL?
            if let before = change.before {
                let attributes = try? fileManager.attributesOfItem(
                    atPath: change.destination.path)
                if let mode = (attributes?[.posixPermissions] as? NSNumber)?.intValue {
                    permissions = mode & 0o777
                }
                let target = AgentHookInstaller.backupURL(for: change.destination, at: now)
                try AgentHookInstaller.writeReplacing(before, to: target, permissions: 0o600)
                backup = target
            }
            try AgentHookInstaller.writeReplacing(
                change.after, to: change.destination, permissions: permissions)
            return backup
        } catch let error as AgentHookConfigurationError {
            throw error
        } catch {
            throw .fileSystemFailure
        }
    }

    // MARK: Permission rules

    /// `mcp(<entry>/<tool>)` for each tool of Rafu's server, sorted, each once.
    public static func permissionRules(entryName: String) -> [String] {
        let tools = Set(messagingToolNames + CanvasAgentTool.allCases.map(\.rawValue))
        return tools.sorted().map { "mcp(\(entryName)/\($0))" }
    }

    /// `{"permissions":{"allow":[…]}}`, sorted keys, no spaces.
    public static func settingsArgument(entryName: String) -> String {
        let object: [String: Any] = [
            "permissions": ["allow": permissionRules(entryName: entryName)]
        ]
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Active or inert

    /// True only when all three gates hold: the bridge environment is
    /// present, Rafu's `agy` wrapper set the marker, and the terminal's
    /// bridge program is this very executable (so the release entry does
    /// nothing in a Rafu Lightning terminal, and the reverse).
    public static func isActive(environment: [String: String], executablePath: String?) -> Bool {
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/"),
            environment[attachKey] == "1",
            let bridge = environment["RAFU_CANVAS_BRIDGE_CLI"], bridge.hasPrefix("/"),
            let executablePath, executablePath.hasPrefix("/")
        else { return false }
        return samePath(bridge, executablePath)
    }

    /// The absolute path of the running executable, from the loader.
    public static func currentExecutablePath() -> String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Helpers

    private static func parse(_ data: Data) throws -> [String: Any] {
        try AgentHookConfiguration.parse(data)
    }

    private static func isRafuEntry(_ entry: [String: Any]) -> Bool {
        (entry["args"] as? [String]) == arguments
    }

    /// Exactly the entry Connect writes for this path: no other key.
    private static func isExact(_ entry: [String: Any], cliPath: String) -> Bool {
        isRafuEntry(entry) && entry.count == 2 && (entry["command"] as? String) == cliPath
    }

    public static func samePath(_ first: String, _ second: String) -> Bool {
        func normalized(_ path: String) -> String {
            URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        }
        return normalized(first) == normalized(second)
    }
}
