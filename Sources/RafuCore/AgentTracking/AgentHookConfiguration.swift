import Foundation

public enum AgentHookConfigurationError: Error, Equatable, Sendable {
    /// The configuration file (or its folder) is a symbolic link.
    case symlinkedConfiguration
    /// The file is not valid JSON or its top level is not an object.
    case unparseableConfiguration
    /// `hooks` or one event's list has an unexpected shape.
    case unexpectedStructure
    case configurationTooLarge
    /// The file changed between the review and the write.
    case changedSinceReview
    /// The app bundle has no hook helper to copy.
    case helperMissing
    /// A read or write failed for another reason (permissions, disk).
    case fileSystemFailure
}

/// Which of Rafu's hook entries a change is about.
public enum AgentHookScope: String, Equatable, Sendable {
    /// The activity entries: one per event, a 1 s timeout, no output.
    case activity
    /// The opt-in answer entry. Claude Code: one `PermissionRequest` entry
    /// whose helper waits for an answer from Up next
    /// (`AgentAnswerChannel.hookTimeoutSeconds`). Antigravity and Grok Build:
    /// one `PreToolUse` entry whose helper never waits (1 s).
    case answers
}

/// A reviewed change to one provider's hook configuration. `after` is the
/// whole new file; `preview` is the exact Rafu entries added or removed.
public struct AgentHookChange: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let provider: AgentHookProvider
    public let scope: AgentHookScope
    public let destination: URL
    public let removing: Bool
    /// The hook command, exactly as written into each entry.
    public let command: String
    public let preview: String
    /// The event names that gain (or lose) a Rafu entry.
    public let changedEvents: [String]
    public let before: Data?
    public let after: Data

    /// Nothing to write: Connect found every entry, or Disconnect found none.
    public var isNoOp: Bool { changedEvents.isEmpty }
}

/// Builds hook configuration changes for Claude Code
/// (`settings.json`), Codex (`hooks.json`), Antigravity
/// (`~/.gemini/config/hooks.json`, named hooks; see
/// `AgentHookAntigravityConfiguration`), and Grok Build (Rafu's own file
/// `~/.grok/hooks/rafu.json`; see `AgentHookGrokConfiguration`).
///
/// The merge appends one Rafu entry per event and never removes, edits, or
/// reorders another hook. Rafu's entries are the `command` hooks whose
/// command starts with the quoted helper path, so Disconnect removes only
/// those. Keys are written sorted; array order is kept.
///
/// Claude Code can also have a second, opt-in `PermissionRequest` entry: the
/// answer entry (`scope: .answers`), whose command ends with `answerFlag`.
/// The activity Connect and the "connected" test never count or replace it.
/// Disconnecting the activity hooks removes it too, because without them
/// Rafu does not drain the spool; the answer Disconnect removes only it.
public enum AgentHookConfiguration {
    public static let maximumConfigurationBytes = 1_048_576
    /// Seconds. The helper exits within 1 s on its own alarm.
    public static let hookTimeoutSeconds = 1
    /// The last helper argument of the answer entry.
    public static let answerFlag = "--answer"
    /// The last helper argument of the `Stop` activity entry of Antigravity
    /// and Grok Build: the helper reads the event first and may print the
    /// message note (`AntigravityMessageNote`, `GrokMessageNote`). The other
    /// activity events keep the plain command.
    public static let messageNoteFlag = "--message-note"
    /// The one event that has an answer entry.
    public static let answerEventName = "PermissionRequest"

    /// The provider's user-level hook file. Honors `CLAUDE_CONFIG_DIR`,
    /// `CODEX_HOME` and `GROK_HOME` as the CLIs do. `identity` selects Grok
    /// Build's file name; the other providers ignore it.
    public static func destination(
        provider: AgentHookProvider, home: URL, environment: [String: String],
        identity: RafuAppIdentity = .current
    ) -> URL {
        func folder(_ key: String, _ fallback: String) -> URL {
            if let value = environment[key], value.hasPrefix("/") {
                return URL(fileURLWithPath: value, isDirectory: true)
            }
            return home.appending(path: fallback, directoryHint: .isDirectory)
        }
        switch provider {
        case .claude: return folder("CLAUDE_CONFIG_DIR", ".claude").appending(path: "settings.json")
        case .codex: return folder("CODEX_HOME", ".codex").appending(path: "hooks.json")
        case .grok:
            return AgentHookGrokConfiguration.destination(
                home: home, environment: environment, identity: identity)
        case .agy:
            return home.appending(path: ".gemini/config", directoryHint: .isDirectory)
                .appending(path: "hooks.json")
        }
    }

    /// POSIX single-quote quoting: safe for paths with spaces, quotes, `$`,
    /// and backticks. The provider runs the command through `/bin/sh`.
    public static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `'<helper>' <provider> '<spool>'`.
    public static func command(helper: URL, provider: AgentHookProvider, spool: URL) -> String {
        shellQuoted(helper.path) + " " + provider.rawValue + " " + shellQuoted(spool.path)
    }

    /// `'<helper>' claude '<spool>' --answer`: the answer entry's command.
    public static func answerCommand(helper: URL, spool: URL) -> String {
        answerCommand(helper: helper, provider: .claude, spool: spool)
    }

    /// `'<helper>' <provider> '<spool>' --answer`.
    public static func answerCommand(helper: URL, provider: AgentHookProvider, spool: URL)
        -> String
    {
        command(helper: helper, provider: provider, spool: spool) + " " + answerFlag
    }

    /// The activity command of `event` for `provider`. Antigravity's `Stop`
    /// ends with `messageNoteFlag`; every other event is `command(…)`.
    public static func activityCommand(
        helper: URL, provider: AgentHookProvider, spool: URL, event: String
    ) -> String {
        let base = command(helper: helper, provider: provider, spool: spool)
        return usesMessageNote(provider: provider, event: event)
            ? base + " " + messageNoteFlag : base
    }

    /// Whether `event`'s activity entry of `provider` runs the message note
    /// mode: the `Stop` of Antigravity and of Grok Build.
    public static func usesMessageNote(provider: AgentHookProvider, event: String) -> Bool {
        (provider == .agy || provider == .grok) && event == "Stop"
    }

    /// A command that runs Rafu's helper at `helper`, in either mode.
    public static func isRafuCommand(_ command: String, helper: URL) -> Bool {
        command.hasPrefix(shellQuoted(helper.path) + " ")
    }

    /// A Rafu command that runs the helper's answer mode.
    public static func isAnswerCommand(_ command: String, helper: URL) -> Bool {
        isRafuCommand(command, helper: helper) && command.hasSuffix(" " + answerFlag)
    }

    /// The events that `scope` writes for `provider`. Claude Code,
    /// Antigravity and Grok Build have an answer entry.
    public static func eventNames(provider: AgentHookProvider, scope: AgentHookScope)
        -> [String]
    {
        switch scope {
        case .activity: provider.hookEventNames
        case .answers:
            switch provider {
            case .claude: [answerEventName]
            case .agy: [AgentHookAntigravityInput.answerEventName]
            case .grok: [AgentHookGrokInput.answerEventName]
            case .codex: []
            }
        }
    }

    /// Whether `existing` has a Rafu activity entry for every event of
    /// `provider`. The answer entry does not count. `identity` selects
    /// Antigravity's hook name; the other providers ignore it.
    public static func isConnected(
        provider: AgentHookProvider, existing: Data?, helper: URL,
        identity: RafuAppIdentity = .current
    ) -> Bool {
        if provider == .agy {
            return AgentHookAntigravityConfiguration.hasRafuEntries(
                scope: .activity, existing: existing, helper: helper, identity: identity)
        }
        if provider == .grok {
            return AgentHookGrokConfiguration.hasRafuEntries(existing: existing, helper: helper)
        }
        return hasRafuEntries(
            provider: provider, scope: .activity, existing: existing, helper: helper)
    }

    /// The activity state of `provider` in `existing`: not connected,
    /// connected with the entries this Rafu writes, or connected with
    /// entries of an older Rafu (`outdated`). Outdated is an Antigravity
    /// `Stop` entry without `messageNoteFlag`, or Rafu entries for some
    /// events but not all (an older Rafu wrote fewer events). An outdated
    /// entry still reports activity; Connect adds or replaces entries after
    /// a review.
    public static func activityState(
        provider: AgentHookProvider, existing: Data?, helper: URL,
        identity: RafuAppIdentity = .current
    ) -> AgentHookActivityState {
        guard
            isConnected(provider: provider, existing: existing, helper: helper, identity: identity)
        else {
            return hasAnyActivityEntry(
                provider: provider, existing: existing, helper: helper, identity: identity)
                ? .outdated : .notConnected
        }
        switch provider {
        case .agy:
            return AgentHookAntigravityConfiguration.hasCurrentActivityEntries(
                existing: existing, helper: helper, identity: identity)
                ? .connected : .outdated
        case .grok:
            return AgentHookGrokConfiguration.hasCurrentActivityEntries(
                existing: existing, helper: helper)
                ? .connected : .outdated
        case .claude, .codex:
            return .connected
        }
    }

    /// Whether `existing` has Claude Code's answer entry.
    public static func isAnswerConnected(existing: Data?, helper: URL) -> Bool {
        isAnswerConnected(provider: .claude, existing: existing, helper: helper)
    }

    /// Whether `existing` has `provider`'s answer entry.
    public static func isAnswerConnected(
        provider: AgentHookProvider, existing: Data?, helper: URL,
        identity: RafuAppIdentity = .current
    ) -> Bool {
        if provider == .agy {
            return AgentHookAntigravityConfiguration.hasRafuEntries(
                scope: .answers, existing: existing, helper: helper, identity: identity)
        }
        if provider == .grok {
            return AgentHookGrokConfiguration.hasAnswerEntry(existing: existing, helper: helper)
        }
        return hasRafuEntries(
            provider: provider, scope: .answers, existing: existing, helper: helper)
    }

    /// Whether any hook command in `existing` runs `helper`, in activity or
    /// answer mode. Unlike `isConnected`, it needs no entry for every event,
    /// so a file written by an older Rafu still counts. `false` for a missing
    /// or unreadable file.
    public static func referencesHelper(
        provider: AgentHookProvider, existing: Data?, helper: URL
    ) -> Bool {
        if provider == .agy {
            return AgentHookAntigravityConfiguration.referencesHelper(
                existing: existing, helper: helper)
        }
        if provider == .grok {
            return AgentHookGrokConfiguration.referencesHelper(existing: existing, helper: helper)
        }
        guard let existing, let document = try? parse(existing),
            let hooks = document["hooks"] as? [String: Any]
        else { return false }
        return hooks.values.contains { value in
            guard let entries = value as? [[String: Any]] else { return false }
            return entries.contains { entry in
                commands(in: entry, provider: provider).contains {
                    isRafuCommand($0, helper: helper)
                }
            }
        }
    }

    /// Whether `existing` has a Rafu activity entry for at least one event
    /// of `provider`. The answer entry does not count.
    static func hasAnyActivityEntry(
        provider: AgentHookProvider, existing: Data?, helper: URL, identity: RafuAppIdentity
    ) -> Bool {
        if provider == .agy {
            return AgentHookAntigravityConfiguration.hasRafuEntries(
                scope: .activity, existing: existing, helper: helper, identity: identity,
                requireAll: false)
        }
        if provider == .grok {
            return AgentHookGrokConfiguration.hasRafuEntries(
                existing: existing, helper: helper, requireAll: false)
        }
        return hasRafuEntries(
            provider: provider, scope: .activity, existing: existing, helper: helper,
            requireAll: false)
    }

    /// Whether `existing` has a Rafu entry of `scope` for every event of the
    /// scope, or with `requireAll: false` for at least one event.
    private static func hasRafuEntries(
        provider: AgentHookProvider, scope: AgentHookScope, existing: Data?, helper: URL,
        requireAll: Bool = true
    ) -> Bool {
        let events = eventNames(provider: provider, scope: scope)
        guard !events.isEmpty, let existing, let document = try? parse(existing),
            let hooks = document["hooks"] as? [String: Any]
        else { return false }
        let hasEntry = { (event: String) -> Bool in
            guard let entries = hooks[event] as? [[String: Any]] else { return false }
            return entries.contains { entry in
                commands(in: entry, provider: provider).contains {
                    belongs($0, to: scope, helper: helper)
                }
            }
        }
        return requireAll ? events.allSatisfy(hasEntry) : events.contains(where: hasEntry)
    }

    /// Whether `command` is a Rafu command of `scope`.
    private static func belongs(_ command: String, to scope: AgentHookScope, helper: URL)
        -> Bool
    {
        switch scope {
        case .activity:
            isRafuCommand(command, helper: helper) && !isAnswerCommand(command, helper: helper)
        case .answers: isAnswerCommand(command, helper: helper)
        }
    }

    /// Plans adding (or, with `removing`, deleting) Rafu's entries.
    public static func plan(
        provider: AgentHookProvider,
        destination: URL,
        existing: Data?,
        helper: URL,
        spool: URL,
        removing: Bool,
        scope: AgentHookScope = .activity,
        identity: RafuAppIdentity = .current,
        id: UUID = UUID()
    ) throws -> AgentHookChange {
        if let existing, existing.count > maximumConfigurationBytes {
            throw AgentHookConfigurationError.configurationTooLarge
        }
        if provider == .agy {
            return try AgentHookAntigravityConfiguration.plan(
                destination: destination, existing: existing, helper: helper, spool: spool,
                removing: removing, scope: scope, identity: identity, id: id)
        }
        if provider == .grok {
            return try AgentHookGrokConfiguration.plan(
                destination: destination, existing: existing, helper: helper, spool: spool,
                removing: removing, scope: scope, id: id)
        }
        var document = try existing.map(parse) ?? [:]
        if let hooks = document["hooks"], !(hooks is [String: Any]) {
            throw AgentHookConfigurationError.unexpectedStructure
        }
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        let hookCommand =
            scope == .answers
            ? answerCommand(helper: helper, provider: provider, spool: spool)
            : command(helper: helper, provider: provider, spool: spool)
        let timeout =
            scope == .answers ? AgentAnswerChannel.hookTimeoutSeconds : hookTimeoutSeconds
        var changed: [String] = []
        var previewEntries: [String: [[String: Any]]] = [:]
        for event in eventNames(provider: provider, scope: scope) {
            if let value = hooks[event], !(value is [[String: Any]]) {
                throw AgentHookConfigurationError.unexpectedStructure
            }
            var entries = hooks[event] as? [[String: Any]] ?? []
            let alreadyExact =
                !removing
                && entries.contains { entry in
                    commands(in: entry, provider: provider).contains(hookCommand)
                }
            // Disconnect drops every Rafu command of the scope for this
            // helper (the activity Disconnect also drops the answer entry);
            // Connect drops only stale ones of its own scope (an older spool
            // path) and keeps an exact entry where it is.
            var removed: [[String: Any]] = []
            entries = entries.compactMap { entry in
                let result = without(entry, provider: provider) { candidate in
                    let owned =
                        removing && scope == .activity
                        ? isRafuCommand(candidate, helper: helper)
                        : belongs(candidate, to: scope, helper: helper)
                    return owned && (removing || candidate != hookCommand)
                }
                removed += result.removed
                return result.entry
            }
            let adds = !removing && !alreadyExact
            let added = entry(command: hookCommand, provider: provider, timeout: timeout)
            if adds {
                entries.append(added)
                previewEntries[event] = [added]
            } else if removing, !removed.isEmpty {
                previewEntries[event] = removed
            }
            if !removed.isEmpty || adds { changed.append(event) }
            if entries.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = entries
            }
        }
        if hooks.isEmpty, removing {
            document.removeValue(forKey: "hooks")
        } else {
            document["hooks"] = hooks
        }
        let options: JSONSerialization.WritingOptions = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        let after = try JSONSerialization.data(withJSONObject: document, options: options)
        return AgentHookChange(
            id: id,
            provider: provider,
            scope: scope,
            destination: destination,
            removing: removing,
            command: hookCommand,
            preview: try preview(provider: provider, entries: previewEntries),
            changedEvents: changed,
            before: existing,
            after: after + Data("\n".utf8))
    }

    /// The JSON fragment shown in the review sheet: exactly the entries that
    /// Connect adds or Disconnect removes.
    static func preview(
        provider: AgentHookProvider, entries: [String: [[String: Any]]]
    ) throws -> String {
        let fragment: [String: Any] = ["hooks": entries]
        let data = try JSONSerialization.data(
            withJSONObject: fragment,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ data: Data) throws -> [String: Any] {
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            return [:]
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentHookConfigurationError.unparseableConfiguration
        }
        return object
    }

    private static func entry(command: String, provider: AgentHookProvider, timeout: Int)
        -> [String: Any]
    {
        return ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
    }

    /// The command strings of one event entry.
    private static func commands(in entry: [String: Any], provider: AgentHookProvider)
        -> [String]
    {
        let children = entry["hooks"] as? [[String: Any]] ?? []
        return children.compactMap { child in
            (child["type"] as? String) == "command" ? child["command"] as? String : nil
        }
    }

    /// `entry` without the command hooks `dropping` selects; `nil` when no
    /// hook is left in it. An entry with no matching hook comes back as is.
    /// `removed` holds what was dropped, in the provider's entry shape, for
    /// the review preview.
    private static func without(
        _ entry: [String: Any], provider: AgentHookProvider,
        dropping: (String) -> Bool
    ) -> (entry: [String: Any]?, removed: [[String: Any]]) {
        guard let children = entry["hooks"] as? [[String: Any]] else { return (entry, []) }
        var kept: [[String: Any]] = []
        var dropped: [[String: Any]] = []
        for child in children {
            if (child["type"] as? String) == "command",
                let command = child["command"] as? String, dropping(command)
            {
                dropped.append(child)
            } else {
                kept.append(child)
            }
        }
        if dropped.isEmpty { return (entry, []) }
        let removed: [[String: Any]] = [["hooks": dropped]]
        if kept.isEmpty { return (nil, removed) }
        var copy = entry
        copy["hooks"] = kept
        return (copy, removed)
    }
}

/// One provider's activity hooks, as Rafu reads its hook file.
public enum AgentHookActivityState: Equatable, Sendable {
    case notConnected
    /// Every event has the entry this Rafu writes.
    case connected
    /// Rafu entries of an older Rafu: one has an older form, or only some
    /// events have an entry. Activity still arrives (for the events that
    /// have an entry); the Agents pane offers "Update".
    case outdated

    /// Activity arrives: `connected` or `outdated`.
    public var isConnected: Bool { self != .notConnected }
}
