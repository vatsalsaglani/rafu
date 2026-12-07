import Foundation

/// Rafu's own Grok Build hook file: `<grok home>/hooks/rafu.json` (Rafu
/// Lightning: `rafu-lightning.json`). `<grok home>` is `GROK_HOME` when it is
/// an absolute path, else `~/.grok` (Grok's configuration guide). Grok loads
/// every `~/.grok/hooks/*.json` after folder trust.
///
/// The file is Rafu's, so Connect and Disconnect change nothing of the user.
/// Connect writes `{"hooks":{<event>:[{"hooks":[<handler>]}]}}`; Disconnect
/// writes `{}` (Grok's guide: "To remove a file's hooks, delete the file or
/// write `{}` to it"). When the file holds anything that Rafu did not write,
/// it stays: the merge goes by event, and only Rafu's handlers are removed.
///
/// A handler is Rafu's when its `command` is this app's helper path and its
/// first `args` value is `grok`. With `args` Grok starts the program with no
/// shell (Grok's hook guide, `args`), so a path with spaces or quotes needs
/// no quoting, and the user's login shell plays no part.
///
/// The opt-in answer entry (`scope: .answers`) is one more `PreToolUse`
/// handler in the same file, whose last argument is `--answer`. The activity
/// Connect never counts or replaces it; the activity Disconnect removes it
/// too, because without the activity hooks Rafu does not drain the spool.
public enum AgentHookGrokConfiguration {
    /// The helper's first argument for Grok Build.
    static let providerArgument = AgentHookProvider.grok.rawValue
    /// Seconds. The helper exits within 1 s on its own alarm.
    static let activityTimeoutSeconds = 1
    /// Seconds for the `Stop` handler, which runs the message note mode. The
    /// timeout is 2 from the first version, so the turn-end note needs no
    /// second Connect.
    static let stopTimeoutSeconds = 2

    /// `GROK_HOME` when it is an absolute path, else `<home>/.grok`.
    public static func grokHome(home: URL, environment: [String: String]) -> URL {
        if let value = environment["GROK_HOME"], value.hasPrefix("/") {
            return URL(fileURLWithPath: value, isDirectory: true)
        }
        return home.appending(path: ".grok", directoryHint: .isDirectory)
    }

    /// The file name of this app variant: `rafu.json` or
    /// `rafu-lightning.json`.
    public static func fileName(identity: RafuAppIdentity) -> String {
        identity.cliName + ".json"
    }

    /// `<grok home>/hooks/<entry>.json`.
    public static func destination(
        home: URL, environment: [String: String], identity: RafuAppIdentity
    ) -> URL {
        grokHome(home: home, environment: environment)
            .appending(path: "hooks", directoryHint: .isDirectory)
            .appending(path: fileName(identity: identity))
    }

    /// The `args` of `event`'s handler: `["grok", <spool>]`, and the message
    /// note flag for the activity `Stop`, or the answer flag for the answer
    /// entry.
    static func arguments(spool: URL, event: String, scope: AgentHookScope = .activity)
        -> [String]
    {
        var arguments = [providerArgument, spool.path]
        if scope == .answers {
            arguments.append(AgentHookConfiguration.answerFlag)
        } else if AgentHookConfiguration.usesMessageNote(provider: .grok, event: event) {
            arguments.append(AgentHookConfiguration.messageNoteFlag)
        }
        return arguments
    }

    static func timeout(event: String, scope: AgentHookScope = .activity) -> Int {
        scope == .activity && AgentHookConfiguration.usesMessageNote(provider: .grok, event: event)
            ? stopTimeoutSeconds : activityTimeoutSeconds
    }

    /// One handler, exactly as Connect writes it.
    static func handler(
        helper: URL, spool: URL, event: String, scope: AgentHookScope = .activity
    ) -> [String: Any] {
        [
            "type": "command", "command": helper.path,
            "args": arguments(spool: spool, event: event, scope: scope),
            "timeout": timeout(event: event, scope: scope),
        ]
    }

    /// Whether `handler` is Rafu's answer handler at `helper`, in any form.
    static func isAnswerHandler(_ handler: [String: Any], helper: URL) -> Bool {
        isRafuHandler(handler, helper: helper)
            && (handler["args"] as? [String])?.last == AgentHookConfiguration.answerFlag
    }

    /// Whether `handler` is a Rafu handler of `scope`.
    static func belongs(_ handler: [String: Any], to scope: AgentHookScope, helper: URL) -> Bool {
        switch scope {
        case .activity:
            isRafuHandler(handler, helper: helper) && !isAnswerHandler(handler, helper: helper)
        case .answers: isAnswerHandler(handler, helper: helper)
        }
    }

    /// Whether `handler` is a handler of Rafu's helper at `helper`, in any
    /// form (an older spool path, timeout or flag included).
    static func isRafuHandler(_ handler: [String: Any], helper: URL) -> Bool {
        let type = handler["type"] as? String
        guard type == nil || type == "command",
            handler["command"] as? String == helper.path,
            let arguments = handler["args"] as? [String]
        else { return false }
        return arguments.first == providerArgument
    }

    /// Whether `handler` has the form this Rafu writes for `event`. The spool
    /// path is not compared: `plan` replaces an older spool path.
    static func isCurrentHandler(_ handler: [String: Any], helper: URL, event: String) -> Bool {
        guard belongs(handler, to: .activity, helper: helper),
            let arguments = handler["args"] as? [String],
            (handler["timeout"] as? NSNumber)?.intValue == timeout(event: event)
        else { return false }
        let wantsNote = AgentHookConfiguration.usesMessageNote(provider: .grok, event: event)
        return arguments.count == (wantsNote ? 3 : 2)
            && (!wantsNote || arguments.last == AgentHookConfiguration.messageNoteFlag)
    }

    /// Plans Connect (or, with `removing`, Disconnect) of the activity hooks
    /// or of the answer entry (`scope`).
    static func plan(
        destination: URL,
        existing: Data?,
        helper: URL,
        spool: URL,
        removing: Bool,
        scope: AgentHookScope,
        id: UUID
    ) throws -> AgentHookChange {
        var document = try existing.map(AgentHookConfiguration.parse) ?? [:]
        if let hooks = document["hooks"], !(hooks is [String: Any]) {
            throw AgentHookConfigurationError.unexpectedStructure
        }
        var hooks = document["hooks"] as? [String: Any] ?? [:]
        var changed: [String] = []
        var previewEntries: [String: [[String: Any]]] = [:]
        let events = AgentHookConfiguration.eventNames(provider: .grok, scope: scope)
        for event in events {
            if let value = hooks[event], !(value is [[String: Any]]) {
                throw AgentHookConfigurationError.unexpectedStructure
            }
            let wanted = handler(helper: helper, spool: spool, event: event, scope: scope)
            var entries = hooks[event] as? [[String: Any]] ?? []
            let alreadyExact =
                !removing
                && entries.contains { entry in
                    handlers(in: entry).contains {
                        NSDictionary(dictionary: $0).isEqual(to: wanted)
                    }
                }
            var removed: [[String: Any]] = []
            // Disconnect drops every Rafu handler of the scope (the activity
            // Disconnect also drops the answer entry); Connect drops only
            // stale ones of its own scope and keeps an exact one where it is.
            entries = entries.compactMap { entry in
                let result = without(entry) { candidate in
                    let owned =
                        removing && scope == .activity
                        ? isRafuHandler(candidate, helper: helper)
                        : belongs(candidate, to: scope, helper: helper)
                    return owned
                        && (removing || !NSDictionary(dictionary: candidate).isEqual(to: wanted))
                }
                removed += result.removed
                return result.entry
            }
            let adds = !removing && !alreadyExact
            if adds {
                let group: [String: Any] = ["hooks": [wanted]]
                entries.append(group)
                previewEntries[event] = [group]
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
        if hooks.isEmpty {
            document.removeValue(forKey: "hooks")
        } else {
            document["hooks"] = hooks
        }
        let options: JSONSerialization.WritingOptions = [
            .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
        ]
        let after =
            document.isEmpty
            ? Data("{}".utf8)
            : try JSONSerialization.data(withJSONObject: document, options: options)
        let preview = try JSONSerialization.data(
            withJSONObject: ["hooks": previewEntries], options: options)
        return AgentHookChange(
            id: id,
            provider: .grok,
            scope: scope,
            destination: destination,
            removing: removing,
            command: scope == .answers
                ? AgentHookConfiguration.answerCommand(
                    helper: helper, provider: .grok, spool: spool)
                : AgentHookConfiguration.command(helper: helper, provider: .grok, spool: spool),
            preview: String(decoding: preview, as: UTF8.self),
            changedEvents: changed,
            before: existing,
            after: after + Data("\n".utf8))
    }

    /// Whether `existing` has a Rafu handler for every activity event, or
    /// with `requireAll: false` for at least one event.
    static func hasRafuEntries(existing: Data?, helper: URL, requireAll: Bool = true) -> Bool {
        hasEntries(existing: existing, requireAll: requireAll) { handler, _ in
            belongs(handler, to: .activity, helper: helper)
        }
    }

    /// Whether `existing` has Rafu's answer entry (`PreToolUse`, any spool).
    static func hasAnswerEntry(existing: Data?, helper: URL) -> Bool {
        guard let existing, let document = try? AgentHookConfiguration.parse(existing),
            let hooks = document["hooks"] as? [String: Any]
        else { return false }
        return AgentHookConfiguration.eventNames(provider: .grok, scope: .answers).allSatisfy {
            event in
            guard let entries = hooks[event] as? [[String: Any]] else { return false }
            return entries.contains { entry in
                handlers(in: entry).contains { isAnswerHandler($0, helper: helper) }
            }
        }
    }

    /// Whether every activity event has a handler in the form this Rafu
    /// writes.
    static func hasCurrentActivityEntries(existing: Data?, helper: URL) -> Bool {
        hasEntries(existing: existing, requireAll: true) { handler, event in
            isCurrentHandler(handler, helper: helper, event: event)
        }
    }

    /// Whether any handler of any event runs `helper` as Grok Build's.
    static func referencesHelper(existing: Data?, helper: URL) -> Bool {
        guard let existing, let document = try? AgentHookConfiguration.parse(existing),
            let hooks = document["hooks"] as? [String: Any]
        else { return false }
        return hooks.values.contains { value in
            guard let entries = value as? [[String: Any]] else { return false }
            return entries.contains { entry in
                handlers(in: entry).contains { isRafuHandler($0, helper: helper) }
            }
        }
    }

    private static func hasEntries(
        existing: Data?, requireAll: Bool, matches: ([String: Any], String) -> Bool
    ) -> Bool {
        let events = AgentHookConfiguration.eventNames(provider: .grok, scope: .activity)
        guard let existing, let document = try? AgentHookConfiguration.parse(existing),
            let hooks = document["hooks"] as? [String: Any]
        else { return false }
        let hasEntry = { (event: String) -> Bool in
            guard let entries = hooks[event] as? [[String: Any]] else { return false }
            return entries.contains { entry in
                handlers(in: entry).contains { matches($0, event) }
            }
        }
        return requireAll ? events.allSatisfy(hasEntry) : events.contains(where: hasEntry)
    }

    /// The handlers of one matcher group.
    private static func handlers(in entry: [String: Any]) -> [[String: Any]] {
        entry["hooks"] as? [[String: Any]] ?? []
    }

    /// `entry` without the handlers `dropping` selects; `nil` when no
    /// handler is left in it. `removed` holds what was dropped, as a matcher
    /// group, for the review preview.
    private static func without(
        _ entry: [String: Any], dropping: ([String: Any]) -> Bool
    ) -> (entry: [String: Any]?, removed: [[String: Any]]) {
        guard let children = entry["hooks"] as? [[String: Any]] else { return (entry, []) }
        var kept: [[String: Any]] = []
        var dropped: [[String: Any]] = []
        for child in children {
            if dropping(child) {
                dropped.append(child)
            } else {
                kept.append(child)
            }
        }
        if dropped.isEmpty { return (entry, []) }
        var removed = entry
        removed["hooks"] = dropped
        if kept.isEmpty { return (nil, [removed]) }
        var copy = entry
        copy["hooks"] = kept
        return (copy, [removed])
    }
}
