import Foundation
import RafuCore
import Testing

private let paths = AgentTrackingPaths(
    root: URL(fileURLWithPath: "/Users/me/Library/Application Support/Rafu Lightning/AgentTracking")
)

private func json(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func plan(
    _ provider: AgentHookProvider, existing: Data?, removing: Bool = false
) throws -> AgentHookChange {
    try AgentHookConfiguration.plan(
        provider: provider,
        destination: URL(fileURLWithPath: "/Users/me/.claude/settings.json"),
        existing: existing,
        helper: paths.helper,
        spool: paths.spool,
        removing: removing)
}

@Suite("Agent hook configuration")
struct AgentHookConfigurationTests {
    @Test("Quoting keeps spaces and single quotes inside one argument")
    func quoting() {
        #expect(AgentHookConfiguration.shellQuoted("/a b/c") == "'/a b/c'")
        #expect(AgentHookConfiguration.shellQuoted("it's") == "'it'\\''s'")
        let command = AgentHookConfiguration.command(
            helper: paths.helper, provider: .claude, spool: paths.spool)
        #expect(
            command
                == "'/Users/me/Library/Application Support/Rafu Lightning/AgentTracking/bin/rafu-agent-events' claude '/Users/me/Library/Application Support/Rafu Lightning/AgentTracking/spool'"
        )
        #expect(AgentHookConfiguration.isRafuCommand(command, helper: paths.helper))
        #expect(!AgentHookConfiguration.isRafuCommand("/usr/bin/true", helper: paths.helper))
    }

    @Test("Claude Code: merge keeps other settings and hooks in order, then appends Rafu's")
    func claudeMerge() throws {
        let existing = Data(
            """
            {"model": "opus", "hooks": {"Stop": [
              {"hooks": [{"type": "command", "command": "afplay done.aiff"}]}
            ], "PreCompact": [{"hooks": [{"type": "command", "command": "keep-me"}]}]}}
            """.utf8)
        let change = try plan(.claude, existing: existing)
        #expect(!change.isNoOp)
        #expect(change.changedEvents == AgentHookProvider.claude.hookEventNames)
        let document = try json(change.after)
        #expect(document["model"] as? String == "opus")
        let hooks = try #require(document["hooks"] as? [String: Any])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        let firstCommand = (stop[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String
        #expect(firstCommand == "afplay done.aiff")
        let rafu = try #require((stop[1]["hooks"] as? [[String: Any]])?.first)
        #expect(rafu["command"] as? String == change.command)
        #expect(rafu["type"] as? String == "command")
        #expect(rafu["timeout"] as? Int == 1)
        #expect(hooks["PreCompact"] != nil)
        #expect(
            AgentHookConfiguration.isConnected(
                provider: .claude, existing: change.after, helper: paths.helper))
        #expect(change.preview.contains("SessionStart"))
        #expect(!change.preview.contains("afplay"))
    }

    @Test("Connect is idempotent")
    func idempotent() throws {
        let first = try plan(.claude, existing: nil)
        let second = try plan(.claude, existing: first.after)
        #expect(second.isNoOp)
        let stop = try #require(
            (try json(second.after)["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(stop.count == 1)
    }

    @Test("Disconnect removes only Rafu's entries and keeps a shared entry's other hooks")
    func claudeUnmerge() throws {
        let command = AgentHookConfiguration.command(
            helper: paths.helper, provider: .claude, spool: paths.spool)
        let existingObject: [String: Any] = [
            "hooks": [
                "Stop": [
                    ["hooks": [["type": "command", "command": "afplay done.aiff"]]],
                    [
                        "hooks": [
                            ["type": "command", "command": command],
                            ["type": "command", "command": "notify-send hi"],
                        ]
                    ],
                ],
                "SessionStart": [["hooks": [["type": "command", "command": command]]]],
            ],
            "theme": "dark",
        ]
        let existing = try JSONSerialization.data(withJSONObject: existingObject)
        let change = try plan(.claude, existing: existing, removing: true)
        #expect(Set(change.changedEvents) == ["Stop", "SessionStart"])
        let document = try json(change.after)
        #expect(document["theme"] as? String == "dark")
        let hooks = try #require(document["hooks"] as? [String: Any])
        #expect(hooks["SessionStart"] == nil)
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        let shared = try #require(stop[1]["hooks"] as? [[String: Any]])
        #expect(shared.map { $0["command"] as? String } == ["notify-send hi"])
        #expect(
            !AgentHookConfiguration.isConnected(
                provider: .claude, existing: change.after, helper: paths.helper))
    }

    @Test("Disconnect with nothing installed is a no-op")
    func disconnectNothing() throws {
        let change = try plan(.codex, existing: Data("{\"hooks\": {}}".utf8), removing: true)
        #expect(change.isNoOp)
    }

    @Test("Connect replaces a stale Rafu entry with an older spool path")
    func replacesStale() throws {
        let stale =
            AgentHookConfiguration.shellQuoted(paths.helper.path)
            + " codex '/old/AgentTracking/spool'"
        let existing = try JSONSerialization.data(withJSONObject: [
            "hooks": ["Stop": [["hooks": [["type": "command", "command": stale]]]]]
        ])
        let change = try plan(.codex, existing: existing)
        let stop = try #require(
            (try json(change.after)["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        let commands = stop.compactMap {
            ($0["hooks"] as? [[String: Any]])?.first?["command"] as? String
        }
        #expect(commands == [change.command])
    }

    @Test("Unparseable or oddly shaped files are refused")
    func refusals() {
        #expect(throws: AgentHookConfigurationError.unparseableConfiguration) {
            try plan(.claude, existing: Data("{ not json".utf8))
        }
        #expect(throws: AgentHookConfigurationError.unparseableConfiguration) {
            try plan(.claude, existing: Data("[]".utf8))
        }
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(.claude, existing: Data("{\"hooks\": []}".utf8))
        }
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(.claude, existing: Data("{\"hooks\": {\"Stop\": \"x\"}}".utf8))
        }
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(.grok, existing: Data("{\"hooks\": []}".utf8))
        }
    }

    @Test("Destinations honor CLAUDE_CONFIG_DIR, CODEX_HOME and GROK_HOME")
    func destinations() {
        let home = URL(fileURLWithPath: "/Users/me")
        #expect(
            AgentHookConfiguration.destination(provider: .claude, home: home, environment: [:])
                .path == "/Users/me/.claude/settings.json")
        #expect(
            AgentHookConfiguration.destination(
                provider: .codex, home: home, environment: ["CODEX_HOME": "/opt/codex"]
            ).path == "/opt/codex/hooks.json")
        #expect(
            AgentHookConfiguration.destination(
                provider: .claude, home: home, environment: ["CLAUDE_CONFIG_DIR": "relative"]
            ).path == "/Users/me/.claude/settings.json")
        #expect(
            AgentHookConfiguration.destination(
                provider: .grok, home: home, environment: [:], identity: .release
            ).path == "/Users/me/.grok/hooks/rafu.json")
        #expect(
            AgentHookConfiguration.destination(
                provider: .grok, home: home, environment: ["GROK_HOME": "/opt/grok"],
                identity: .lightning
            ).path == "/opt/grok/hooks/rafu-lightning.json")
        #expect(
            AgentHookConfiguration.destination(
                provider: .grok, home: home, environment: ["GROK_HOME": "relative"],
                identity: .release
            ).path == "/Users/me/.grok/hooks/rafu.json")
    }
}

@Suite("Agent hook installer")
struct AgentHookInstallerTests {
    private struct Fixture {
        let root: URL
        let paths: AgentTrackingPaths
        let destination: URL
        let bundledHelper: URL
    }

    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-hooks \(UUID().uuidString)", directoryHint: .isDirectory)
        let support = root.appending(path: "Support/AgentTracking", directoryHint: .isDirectory)
        let bundled = root.appending(path: "Bundle/rafu-agent-events")
        try FileManager.default.createDirectory(
            at: bundled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bundled)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: bundled.path)
        return Fixture(
            root: root, paths: AgentTrackingPaths(root: support),
            destination: root.appending(path: "home/.claude/settings.json"),
            bundledHelper: bundled)
    }

    private func mode(_ url: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
            as? NSNumber)?.intValue
    }

    @Test("Connect stages the helper, writes the file, and keeps a backup")
    func connectAndDisconnect() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try FileManager.default.createDirectory(
            at: fixture.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data("{\"model\": \"opus\"}".utf8)
        try original.write(to: fixture.destination)
        let change = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: false)
        let backup = try AgentHookInstaller.apply(
            change, paths: fixture.paths, bundledHelper: fixture.bundledHelper,
            now: Date(timeIntervalSince1970: 0))
        let backupURL = try #require(backup)
        #expect(try Data(contentsOf: backupURL) == original)
        #expect(backupURL.lastPathComponent.hasPrefix("settings.json.rafu-backup-"))
        #expect(try mode(backupURL) == 0o600)
        #expect(try mode(fixture.paths.helper) == 0o700)
        #expect(try mode(fixture.paths.spool) == 0o700)
        #expect(
            AgentHookInstaller.isConnected(
                provider: .claude, destination: fixture.destination, paths: fixture.paths))
        let undo = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: true)
        try AgentHookInstaller.apply(undo, paths: fixture.paths, bundledHelper: nil)
        #expect(
            !AgentHookInstaller.isConnected(
                provider: .claude, destination: fixture.destination, paths: fixture.paths))
        let document = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.destination))
                as? [String: Any])
        #expect(document["model"] as? String == "opus")
        #expect(document["hooks"] == nil)
    }

    @Test("A file that changed after review is not written")
    func changedSinceReview() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let change = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: false)
        try FileManager.default.createDirectory(
            at: fixture.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: fixture.destination)
        #expect(throws: AgentHookConfigurationError.changedSinceReview) {
            try AgentHookInstaller.apply(
                change, paths: fixture.paths, bundledHelper: fixture.bundledHelper)
        }
    }

    @Test("Connect without a bundled helper fails before writing")
    func helperMissing() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let change = try AgentHookInstaller.prepare(
            provider: .codex, destination: fixture.destination, paths: fixture.paths,
            removing: false)
        #expect(throws: AgentHookConfigurationError.helperMissing) {
            try AgentHookInstaller.apply(change, paths: fixture.paths, bundledHelper: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
    }

    @Test("A symlinked configuration is refused")
    func symlink() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let folder = fixture.destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = fixture.root.appending(path: "real.json")
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(
            at: fixture.destination, withDestinationURL: real)
        #expect(throws: AgentHookConfigurationError.symlinkedConfiguration) {
            try AgentHookInstaller.prepare(
                provider: .claude, destination: fixture.destination, paths: fixture.paths,
                removing: false)
        }
    }

    @Test("The answer entry is written, read and removed in a temporary settings file")
    func answerEntryOnDisk() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let activity = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: false)
        try AgentHookInstaller.apply(
            activity, paths: fixture.paths, bundledHelper: fixture.bundledHelper)
        #expect(
            !AgentHookInstaller.isAnswerConnected(
                destination: fixture.destination, paths: fixture.paths))
        let answers = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: false, scope: .answers)
        try AgentHookInstaller.apply(
            answers, paths: fixture.paths, bundledHelper: fixture.bundledHelper)
        #expect(
            AgentHookInstaller.isAnswerConnected(
                destination: fixture.destination, paths: fixture.paths))
        let undo = try AgentHookInstaller.prepare(
            provider: .claude, destination: fixture.destination, paths: fixture.paths,
            removing: true, scope: .answers)
        try AgentHookInstaller.apply(undo, paths: fixture.paths, bundledHelper: nil)
        #expect(
            !AgentHookInstaller.isAnswerConnected(
                destination: fixture.destination, paths: fixture.paths))
        #expect(
            AgentHookInstaller.isConnected(
                provider: .claude, destination: fixture.destination, paths: fixture.paths))
    }

    // MARK: - Helper refresh

    private func connect(
        _ fixture: Fixture, provider: AgentHookProvider = .claude, destination: URL? = nil,
        scope: AgentHookScope = .activity
    ) throws {
        let change = try AgentHookInstaller.prepare(
            provider: provider, destination: destination ?? fixture.destination,
            paths: fixture.paths, removing: false, scope: scope)
        try AgentHookInstaller.apply(
            change, paths: fixture.paths, bundledHelper: fixture.bundledHelper)
    }

    private func refresh(
        _ fixture: Fixture, provider: AgentHookProvider = .claude, destination: URL? = nil,
        paths: AgentTrackingPaths? = nil, bundledHelper: URL?? = nil
    ) throws -> AgentHookHelperRefresh {
        try AgentHookInstaller.refreshHelper(
            targets: [(provider, destination ?? fixture.destination)],
            paths: paths ?? fixture.paths,
            bundledHelper: bundledHelper ?? fixture.bundledHelper)
    }

    private func inode(_ url: URL) throws -> Int? {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber]
            as? NSNumber)?.intValue
    }

    @Test("A connected, stale helper is replaced and keeps mode 0700")
    func refreshUpdatesStaleHelper() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        try Data("old helper bytes".utf8).write(to: fixture.paths.helper)
        #expect(try refresh(fixture) == .updated)
        #expect(
            try Data(contentsOf: fixture.paths.helper)
                == Data(contentsOf: fixture.bundledHelper))
        #expect(try mode(fixture.paths.helper) == 0o700)
    }

    @Test("A connected helper with the same bytes is left alone")
    func refreshCurrent() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        let before = try inode(fixture.paths.helper)
        #expect(try refresh(fixture) == .current)
        #expect(try inode(fixture.paths.helper) == before)
    }

    @Test("A helper of the same size and other bytes is replaced")
    func refreshSameSizeOtherBytes() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        var bytes = try Data(contentsOf: fixture.bundledHelper)
        bytes[bytes.count - 2] ^= 0xFF
        try bytes.write(to: fixture.paths.helper)
        #expect(try refresh(fixture) == .updated)
        #expect(
            try Data(contentsOf: fixture.paths.helper)
                == Data(contentsOf: fixture.bundledHelper))
    }

    @Test("A connected file with a deleted helper gets the helper back")
    func refreshRestoresMissingHelper() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        try FileManager.default.removeItem(at: fixture.paths.helper)
        #expect(try refresh(fixture) == .updated)
        #expect(
            try Data(contentsOf: fixture.paths.helper)
                == Data(contentsOf: fixture.bundledHelper))
        #expect(try mode(fixture.paths.helper) == 0o700)
    }

    @Test("Without a Rafu hook in any provider file nothing is written")
    func refreshNotConnected() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        // No provider file, no helper folder: nothing may appear.
        #expect(try refresh(fixture) == .notConnected)
        #expect(!FileManager.default.fileExists(atPath: fixture.paths.helper.path))
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.paths.helper.deletingLastPathComponent().path))
        // A provider file with only other hooks, and a stale helper.
        try FileManager.default.createDirectory(
            at: fixture.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let other = Data(
            "{\"hooks\": {\"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"/usr/bin/true x\"}]}]}}"
                .utf8)
        try other.write(to: fixture.destination)
        try FileManager.default.createDirectory(
            at: fixture.paths.helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stale = Data("stale".utf8)
        try stale.write(to: fixture.paths.helper)
        #expect(try refresh(fixture) == .notConnected)
        #expect(try Data(contentsOf: fixture.paths.helper) == stale)
        #expect(try Data(contentsOf: fixture.destination) == other)
    }

    @Test("Only a Codex file that refers to the helper is enough")
    func refreshCodexOnly() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let codex = fixture.root.appending(path: "home/.codex/hooks.json")
        try connect(fixture, provider: .codex, destination: codex)
        try Data("old".utf8).write(to: fixture.paths.helper)
        #expect(
            try AgentHookInstaller.refreshHelper(
                targets: [(.claude, fixture.destination), (.codex, codex)],
                paths: fixture.paths, bundledHelper: fixture.bundledHelper) == .updated)
        #expect(
            try Data(contentsOf: fixture.paths.helper)
                == Data(contentsOf: fixture.bundledHelper))
    }

    @Test("Only the Claude answer entry refers to the helper")
    func refreshAnswerEntryOnly() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture, scope: .answers)
        #expect(
            !AgentHookInstaller.isConnected(
                provider: .claude, destination: fixture.destination, paths: fixture.paths))
        try Data("old".utf8).write(to: fixture.paths.helper)
        #expect(try refresh(fixture) == .updated)
        #expect(
            try Data(contentsOf: fixture.paths.helper)
                == Data(contentsOf: fixture.bundledHelper))
    }

    @Test("A file that refers to the other app variant's helper is not a connection")
    func refreshOtherVariant() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        let otherPaths = AgentTrackingPaths(
            root: fixture.root.appending(path: "Other/AgentTracking", directoryHint: .isDirectory))
        #expect(try refresh(fixture, paths: otherPaths) == .notConnected)
        #expect(!FileManager.default.fileExists(atPath: otherPaths.root.path))
    }

    @Test("A symbolic-link helper is refused and its target is not changed")
    func refreshSymlinkedHelper() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        let target = fixture.root.appending(path: "elsewhere")
        let original = Data("do not touch".utf8)
        try original.write(to: target)
        try FileManager.default.removeItem(at: fixture.paths.helper)
        try FileManager.default.createSymbolicLink(
            at: fixture.paths.helper, withDestinationURL: target)
        #expect(throws: AgentHookConfigurationError.symlinkedConfiguration) {
            try refresh(fixture)
        }
        #expect(try Data(contentsOf: target) == original)
    }

    @Test("A missing or non-executable bundled helper is a quiet skip")
    func refreshBundledHelperMissing() throws {
        let fixture = try fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try connect(fixture)
        try Data("old".utf8).write(to: fixture.paths.helper)
        #expect(try refresh(fixture, bundledHelper: .some(nil)) == .bundledHelperMissing)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: fixture.bundledHelper.path)
        #expect(try refresh(fixture) == .bundledHelperMissing)
        #expect(try Data(contentsOf: fixture.paths.helper) == Data("old".utf8))
    }
}

@Suite("Agent hook helper reference")
struct AgentHookReferencesHelperTests {
    @Test("An activity command, the answer command, and Grok Build's handler all count")
    func references() throws {
        let activity = try plan(.claude, existing: nil)
        #expect(
            AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: activity.after, helper: paths.helper))
        let answers = try planAnswers(nil)
        #expect(
            AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: answers.after, helper: paths.helper))
        let grok = try plan(.grok, existing: nil)
        #expect(
            AgentHookConfiguration.referencesHelper(
                provider: .grok, existing: grok.after, helper: paths.helper))
    }

    @Test("Other commands, another helper, invalid JSON and no file do not count")
    func doesNotReference() {
        let other = Data(
            "{\"hooks\": {\"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": \"/usr/bin/true x\"}]}]}}"
                .utf8)
        #expect(
            !AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: other, helper: paths.helper))
        #expect(
            !AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: Data("not json".utf8), helper: paths.helper))
        #expect(
            !AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: nil, helper: paths.helper))
        let otherHelper = URL(fileURLWithPath: "/elsewhere/AgentTracking/bin/rafu-agent-events")
        let command = AgentHookConfiguration.command(
            helper: otherHelper, provider: .claude, spool: paths.spool)
        let file = Data(
            "{\"hooks\": {\"Stop\": [{\"hooks\": [{\"type\": \"command\", \"command\": \(String(reflecting: command))}]}]}}"
                .utf8)
        #expect(
            !AgentHookConfiguration.referencesHelper(
                provider: .claude, existing: file, helper: paths.helper))
    }
}

private func planAnswers(_ existing: Data?, removing: Bool = false) throws -> AgentHookChange {
    try AgentHookConfiguration.plan(
        provider: .claude,
        destination: URL(fileURLWithPath: "/Users/me/.claude/settings.json"),
        existing: existing,
        helper: paths.helper,
        spool: paths.spool,
        removing: removing,
        scope: .answers)
}

/// The Rafu command hooks of one event, in file order.
private func rafuCommands(_ data: Data, event: String) throws -> [[String: Any]] {
    let hooks = try #require(try json(data)["hooks"] as? [String: Any])
    let entries = hooks[event] as? [[String: Any]] ?? []
    return entries.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }.filter {
        AgentHookConfiguration.isRafuCommand(
            $0["command"] as? String ?? "", helper: paths.helper)
    }
}

@Suite("Agent hook answer entry")
struct AgentHookAnswerEntryTests {
    @Test("The answer command is the helper command plus the answer flag")
    func command() {
        let command = AgentHookConfiguration.answerCommand(helper: paths.helper, spool: paths.spool)
        #expect(
            command
                == AgentHookConfiguration.command(
                    helper: paths.helper, provider: .claude, spool: paths.spool) + " --answer")
        #expect(AgentHookConfiguration.isRafuCommand(command, helper: paths.helper))
        #expect(AgentHookConfiguration.isAnswerCommand(command, helper: paths.helper))
        #expect(
            !AgentHookConfiguration.isAnswerCommand(
                AgentHookConfiguration.command(
                    helper: paths.helper, provider: .claude, spool: paths.spool),
                helper: paths.helper))
        #expect(!AgentHookConfiguration.isAnswerCommand("other --answer", helper: paths.helper))
    }

    @Test("Answer Connect adds one PermissionRequest entry with the long timeout")
    func connect() throws {
        let activity = try plan(.claude, existing: nil)
        let change = try planAnswers(activity.after)
        #expect(change.scope == .answers)
        #expect(change.changedEvents == ["PermissionRequest"])
        let commands = try rafuCommands(change.after, event: "PermissionRequest")
        #expect(commands.count == 2)
        #expect(commands[0]["command"] as? String == activity.command)
        #expect(commands[0]["timeout"] as? Int == 1)
        #expect(commands[1]["command"] as? String == change.command)
        #expect(commands[1]["timeout"] as? Int == AgentAnswerChannel.hookTimeoutSeconds)
        #expect(
            AgentHookConfiguration.isAnswerConnected(existing: change.after, helper: paths.helper))
        #expect(
            AgentHookConfiguration.isConnected(
                provider: .claude, existing: change.after, helper: paths.helper))
        // The review shows exactly the answer entry.
        #expect(change.preview.contains("--answer"))
        #expect(change.preview.contains("\"timeout\" : 300"))
        #expect(!change.preview.contains("SessionStart"))
        // Connecting again is a no-op.
        #expect(try planAnswers(change.after).isNoOp)
    }

    @Test("The answer entry alone does not count as activity tracking, and the reverse")
    func separateConnectedChecks() throws {
        let answersOnly = try planAnswers(nil)
        #expect(
            AgentHookConfiguration.isAnswerConnected(
                existing: answersOnly.after, helper: paths.helper))
        #expect(
            !AgentHookConfiguration.isConnected(
                provider: .claude, existing: answersOnly.after, helper: paths.helper))
        let activityOnly = try plan(.claude, existing: nil)
        #expect(
            !AgentHookConfiguration.isAnswerConnected(
                existing: activityOnly.after, helper: paths.helper))
    }

    @Test("Activity Connect keeps the answer entry and adds its own")
    func activityConnectKeepsAnswer() throws {
        let answers = try planAnswers(nil)
        let activity = try plan(.claude, existing: answers.after)
        #expect(activity.changedEvents == AgentHookProvider.claude.hookEventNames)
        let commands = try rafuCommands(activity.after, event: "PermissionRequest")
            .compactMap { $0["command"] as? String }
        #expect(commands == [answers.command, activity.command])
        #expect(!activity.preview.contains("--answer"))
        #expect(try plan(.claude, existing: activity.after).isNoOp)
    }

    @Test("Answer Disconnect removes only the answer entry")
    func answerDisconnect() throws {
        let activity = try plan(.claude, existing: nil)
        let both = try planAnswers(activity.after)
        let change = try planAnswers(both.after, removing: true)
        #expect(change.changedEvents == ["PermissionRequest"])
        #expect(change.preview.contains("--answer"))
        #expect(change.after == activity.after)
        #expect(
            !AgentHookConfiguration.isAnswerConnected(existing: change.after, helper: paths.helper))
        #expect(
            AgentHookConfiguration.isConnected(
                provider: .claude, existing: change.after, helper: paths.helper))
        #expect(try planAnswers(change.after, removing: true).isNoOp)
    }

    @Test("Activity Disconnect also removes the answer entry and shows it in the review")
    func activityDisconnectRemovesAnswer() throws {
        let both = try planAnswers(try plan(.claude, existing: nil).after)
        let change = try plan(.claude, existing: both.after, removing: true)
        #expect(change.preview.contains("--answer"))
        #expect(change.preview.contains("\"timeout\" : 300"))
        #expect(try json(change.after)["hooks"] == nil)
        #expect(
            !AgentHookConfiguration.isAnswerConnected(existing: change.after, helper: paths.helper))
    }

    @Test("Answer Connect replaces a stale answer entry and keeps other hooks")
    func staleAnswer() throws {
        let stale =
            AgentHookConfiguration.shellQuoted(paths.helper.path)
            + " claude '/old/AgentTracking/spool' --answer"
        let existing = try JSONSerialization.data(withJSONObject: [
            "hooks": [
                "PermissionRequest": [
                    ["hooks": [["type": "command", "command": "my-hook"]]],
                    ["hooks": [["type": "command", "command": stale, "timeout": 300]]],
                ]
            ]
        ])
        let change = try planAnswers(existing)
        let hooks = try #require(try json(change.after)["hooks"] as? [String: Any])
        let entries = try #require(hooks["PermissionRequest"] as? [[String: Any]])
        let commands = entries.flatMap { ($0["hooks"] as? [[String: Any]]) ?? [] }
            .compactMap { $0["command"] as? String }
        #expect(commands == ["my-hook", change.command])
    }

    /// Grok Build's answer entry: `GrokAnswerHookTests`.
    @Test("Codex has no answer entry")
    func otherProviders() throws {
        let change = try AgentHookConfiguration.plan(
            provider: .codex, destination: URL(fileURLWithPath: "/tmp/hooks.json"),
            existing: nil, helper: paths.helper, spool: paths.spool, removing: false,
            scope: .answers)
        #expect(change.isNoOp)
        #expect(AgentHookConfiguration.eventNames(provider: .codex, scope: .answers).isEmpty)
        #expect(
            AgentHookConfiguration.eventNames(provider: .grok, scope: .answers) == ["PreToolUse"])
    }

    @Test("Rafu entries for some events but not all read as outdated; Connect adds the rest")
    func partialEntriesAreOutdated() throws {
        let full = try plan(.claude, existing: nil)
        var document = try json(full.after)
        var hooks = try #require(document["hooks"] as? [String: Any])
        let events = AgentHookProvider.claude.hookEventNames
        // An older Rafu wrote fewer events: keep only the first two.
        for event in events.dropFirst(2) { hooks.removeValue(forKey: event) }
        document["hooks"] = hooks
        let partial = try JSONSerialization.data(withJSONObject: document)
        #expect(
            !AgentHookConfiguration.isConnected(
                provider: .claude, existing: partial, helper: paths.helper))
        #expect(
            AgentHookConfiguration.activityState(
                provider: .claude, existing: partial, helper: paths.helper) == .outdated)
        let update = try plan(.claude, existing: partial)
        #expect(update.changedEvents == Array(events.dropFirst(2)))
        #expect(
            AgentHookConfiguration.activityState(
                provider: .claude, existing: update.after, helper: paths.helper) == .connected)
    }

    @Test("Only the answer entry, or another helper, is not connected")
    func answerOnlyIsNotConnected() throws {
        let answers = try AgentHookConfiguration.plan(
            provider: .claude, destination: URL(fileURLWithPath: "/tmp/settings.json"),
            existing: nil, helper: paths.helper, spool: paths.spool, removing: false,
            scope: .answers)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .claude, existing: answers.after, helper: paths.helper)
                == .notConnected)
        let other = AgentTrackingPaths(root: URL(fileURLWithPath: "/Other/AgentTracking"))
        let full = try plan(.codex, existing: nil)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .codex, existing: full.after, helper: other.helper) == .notConnected)
    }

    @Test("Antigravity: some events of Rafu's hook read as outdated")
    func antigravityPartialIsOutdated() throws {
        let full = try AgentHookConfiguration.plan(
            provider: .agy, destination: URL(fileURLWithPath: "/tmp/hooks.json"),
            existing: nil, helper: paths.helper, spool: paths.spool, removing: false,
            identity: .lightning)
        var document = try json(full.after)
        var named = try #require(document["rafu-lightning-activity"] as? [String: Any])
        named.removeValue(forKey: "Stop")
        document["rafu-lightning-activity"] = named
        let partial = try JSONSerialization.data(withJSONObject: document)
        #expect(
            AgentHookConfiguration.activityState(
                provider: .agy, existing: partial, helper: paths.helper, identity: .lightning)
                == .outdated)
        // The release copy reads the Rafu Lightning hook name as not its own.
        #expect(
            AgentHookConfiguration.activityState(
                provider: .agy, existing: partial, helper: paths.helper, identity: .release)
                == .notConnected)
    }

    @Test("The installer tells whether a file runs another copy's helper")
    func installerReferencesHelper() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-hook-refs-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appending(path: "hooks.json")
        #expect(
            !AgentHookInstaller.referencesHelper(
                provider: .codex, destination: destination, helper: paths.helper))
        try plan(.codex, existing: nil).after.write(to: destination)
        #expect(
            AgentHookInstaller.referencesHelper(
                provider: .codex, destination: destination, helper: paths.helper))
        let other = AgentTrackingPaths(root: URL(fileURLWithPath: "/Other/AgentTracking"))
        #expect(
            !AgentHookInstaller.referencesHelper(
                provider: .codex, destination: destination, helper: other.helper))
    }
}
