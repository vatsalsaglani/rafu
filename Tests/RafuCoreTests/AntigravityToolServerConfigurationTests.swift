import Foundation
import Testing

@testable import RafuCore

/// The one global Antigravity tool-server entry. No test writes below the
/// real home folder: every file is in a temporary folder.
struct AntigravityToolServerConfigurationTests {
    private let cli = "/Applications/Rafu Lightning.app/Contents/SharedSupport/bin/rafu"

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func servers(_ data: Data) throws -> [String: Any] {
        try #require(try object(data)["mcpServers"] as? [String: Any])
    }

    private func plan(_ existing: String?, removing: Bool = false, entry: String = "rafu")
        throws -> AntigravityToolServerConfiguration.Change
    {
        try AntigravityToolServerConfiguration.plan(
            destination: URL(fileURLWithPath: "/tmp/never-written/mcp_config.json"),
            existing: existing.map { Data($0.utf8) }, cliPath: cli, entryName: entry,
            removing: removing)
    }

    @Test func entryNamesKeepTheTwoAppVariantsApart() {
        #expect(AntigravityToolServerConfiguration.entryName(for: .release) == "rafu")
        #expect(AntigravityToolServerConfiguration.entryName(for: .lightning) == "rafu-lightning")
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(
            AntigravityToolServerConfiguration.destination(home: home).path
                == "/Users/someone/.gemini/config/mcp_config.json")
    }

    @Test func connectIntoNoFileWritesOnlyRafusEntryWithNoEnvironment() throws {
        let change = try plan(nil)
        #expect(!change.isNoOp)
        #expect(change.before == nil)
        let entry = try #require(try servers(change.after)["rafu"] as? [String: Any])
        #expect(entry["command"] as? String == cli)
        #expect(entry["args"] as? [String] == ["_canvas-mcp", "agy"])
        #expect(entry["env"] == nil)
        let text = String(decoding: change.after, as: UTF8.self)
        #expect(!text.contains("env"))
        #expect(!text.contains("TOKEN"))
        #expect(!text.contains("\\/"))
        #expect(text.hasSuffix("\n"))
        #expect(change.preview.contains("\"rafu\""))
        #expect(change.preview.contains(cli))
    }

    @Test func aBlankFileCountsAsAnEmptyObject() throws {
        let change = try plan("  \n")
        #expect(try servers(change.after).keys.sorted() == ["rafu"])
    }

    @Test func connectKeepsEveryOtherServerAndTopLevelKey() throws {
        let existing = """
            {"other": true, "mcpServers": {"github": {"command": "gh", "args": ["mcp"], "env": {"A": "1"}}}}
            """
        let change = try plan(existing)
        let document = try object(change.after)
        #expect(document["other"] as? Bool == true)
        let all = try servers(change.after)
        #expect(all.keys.sorted() == ["github", "rafu"])
        let github = try #require(all["github"] as? [String: Any])
        #expect(github["env"] as? [String: String] == ["A": "1"])
        #expect(!change.preview.contains("github"))
    }

    @Test func aSecondConnectIsANoOp() throws {
        let first = try plan(nil)
        let second = try plan(String(decoding: first.after, as: UTF8.self))
        #expect(second.isNoOp)
    }

    @Test func connectReplacesAStalePath() throws {
        let existing = """
            {"mcpServers": {"rafu": {"command": "/old/place/rafu", "args": ["_canvas-mcp", "agy"]}}}
            """
        #expect(
            AntigravityToolServerConfiguration.status(
                existing: Data(existing.utf8), cliPath: cli, entryName: "rafu") == .stale)
        let change = try plan(existing)
        #expect(!change.isNoOp)
        let entry = try #require(try servers(change.after)["rafu"] as? [String: Any])
        #expect(entry["command"] as? String == cli)
        #expect(
            AntigravityToolServerConfiguration.status(
                existing: change.after, cliPath: cli, entryName: "rafu") == .connected)
    }

    @Test func disconnectRemovesOnlyRafusEntry() throws {
        let existing = """
            {"mcpServers": {"github": {"command": "gh"}, "rafu": {"command": "\(cli)", "args": ["_canvas-mcp", "agy"]}}}
            """
        let change = try plan(existing, removing: true)
        #expect(!change.isNoOp)
        #expect(try servers(change.after).keys.sorted() == ["github"])
        let alone = """
            {"mcpServers": {"rafu": {"command": "\(cli)", "args": ["_canvas-mcp", "agy"]}}}
            """
        let emptied = try plan(alone, removing: true)
        #expect(try servers(emptied.after).isEmpty)
        #expect(try plan(nil, removing: true).isNoOp)
    }

    @Test func aForeignEntryWithRafusNameIsRefusedBothWays() throws {
        let existing = """
            {"mcpServers": {"rafu": {"command": "/usr/bin/other", "args": ["serve"]}}}
            """
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(existing)
        }
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(existing, removing: true)
        }
        #expect(
            AntigravityToolServerConfiguration.status(
                existing: Data(existing.utf8), cliPath: cli, entryName: "rafu") == .notConnected)
    }

    @Test func unexpectedShapesAreRefused() throws {
        #expect(throws: AgentHookConfigurationError.unexpectedStructure) {
            try plan(#"{"mcpServers": []}"#)
        }
        #expect(throws: AgentHookConfigurationError.unparseableConfiguration) {
            try plan("[1, 2]")
        }
        #expect(throws: AgentHookConfigurationError.unparseableConfiguration) {
            try plan("{not json")
        }
    }

    @Test func statusReadsEachState() throws {
        let entry = AntigravityToolServerConfiguration.self
        #expect(entry.status(existing: nil, cliPath: cli, entryName: "rafu") == .notConnected)
        let connected = try plan(nil, entry: "rafu-lightning").after
        #expect(
            entry.status(existing: connected, cliPath: cli, entryName: "rafu-lightning")
                == .connected)
        // The release entry name does not see the Lightning entry.
        #expect(entry.status(existing: connected, cliPath: cli, entryName: "rafu") == .notConnected)
    }

    // MARK: Entry command

    @Test func theEntryCommandIsReadOnlyFromRafusExactEntry() throws {
        let entry = AntigravityToolServerConfiguration.self
        let connected = try plan(#"{"mcpServers": {"github": {"command": "gh"}}}"#).after
        #expect(entry.rafuEntryCommand(existing: connected, entryName: "rafu") == cli)
        // The other app copy's name does not see this entry.
        #expect(entry.rafuEntryCommand(existing: connected, entryName: "rafu-lightning") == nil)
        #expect(entry.rafuEntryCommand(existing: nil, entryName: "rafu") == nil)
        let refused = [
            "not json",
            #"{"mcpServers": []}"#,
            #"{"mcpServers": {"rafu": "text"}}"#,
            // An extra key: the user edited the entry.
            #"{"mcpServers": {"rafu": {"args": ["_canvas-mcp", "agy"], "command": "/x", "env": {}}}}"#,
            // Other arguments: not Rafu's entry.
            #"{"mcpServers": {"rafu": {"args": ["serve"], "command": "/x"}}}"#,
            // A command that is not a string.
            #"{"mcpServers": {"rafu": {"args": ["_canvas-mcp", "agy"], "command": 7}}}"#,
        ]
        for text in refused {
            #expect(entry.rafuEntryCommand(existing: Data(text.utf8), entryName: "rafu") == nil)
        }
    }

    // MARK: Files

    private struct Folder {
        let root: URL
        let destination: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appending(path: "agy-config-\(UUID().uuidString)", directoryHint: .isDirectory)
            destination = AntigravityToolServerConfiguration.destination(home: root)
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func applyWritesANewPrivateFileAndAFolder() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let change = try AntigravityToolServerConfiguration.prepare(
            destination: folder.destination, cliPath: cli, entryName: "rafu", removing: false)
        let backup = try AntigravityToolServerConfiguration.apply(change)
        #expect(backup == nil)
        let attributes = try FileManager.default.attributesOfItem(
            atPath: folder.destination.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(
            AntigravityToolServerConfiguration.readStatus(
                home: folder.root, cliPath: cli, entryName: "rafu") == .connected)
    }

    @Test func applyKeepsABackupAndTheOldMode() throws {
        let folder = try Folder()
        defer { folder.remove() }
        try FileManager.default.createDirectory(
            at: folder.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = Data(#"{"mcpServers": {"github": {"command": "gh"}}}"#.utf8)
        try original.write(to: folder.destination)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: folder.destination.path)
        let change = try AntigravityToolServerConfiguration.prepare(
            destination: folder.destination, cliPath: cli, entryName: "rafu", removing: false)
        let backup = try #require(try AntigravityToolServerConfiguration.apply(change))
        #expect(try Data(contentsOf: backup) == original)
        #expect(backup.lastPathComponent.hasPrefix("mcp_config.json.rafu-backup-"))
        let attributes = try FileManager.default.attributesOfItem(
            atPath: folder.destination.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o644)
        // Disconnect after Connect leaves the other server.
        let removal = try AntigravityToolServerConfiguration.prepare(
            destination: folder.destination, cliPath: cli, entryName: "rafu", removing: true)
        try AntigravityToolServerConfiguration.apply(removal)
        #expect(try servers(Data(contentsOf: folder.destination)).keys.sorted() == ["github"])
    }

    @Test func aFileChangedSinceTheReviewIsNotWritten() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let change = try AntigravityToolServerConfiguration.prepare(
            destination: folder.destination, cliPath: cli, entryName: "rafu", removing: false)
        try FileManager.default.createDirectory(
            at: folder.destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let other = Data(#"{"mcpServers": {}}"#.utf8)
        try other.write(to: folder.destination)
        #expect(throws: AgentHookConfigurationError.changedSinceReview) {
            try AntigravityToolServerConfiguration.apply(change)
        }
        #expect(try Data(contentsOf: folder.destination) == other)
    }

    @Test func aSymbolicLinkAndAnOversizedFileAreRefused() throws {
        let folder = try Folder()
        defer { folder.remove() }
        let config = folder.destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let real = folder.root.appending(path: "real.json")
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: folder.destination, withDestinationURL: real)
        #expect(throws: AgentHookConfigurationError.symlinkedConfiguration) {
            try AntigravityToolServerConfiguration.prepare(
                destination: folder.destination, cliPath: cli, entryName: "rafu",
                removing: false)
        }
        try FileManager.default.removeItem(at: folder.destination)
        let big = Data(repeating: 0x20, count: AgentHookConfiguration.maximumConfigurationBytes + 1)
        try big.write(to: folder.destination)
        #expect(throws: AgentHookConfigurationError.configurationTooLarge) {
            try AntigravityToolServerConfiguration.prepare(
                destination: folder.destination, cliPath: cli, entryName: "rafu",
                removing: false)
        }
        #expect(throws: AgentHookConfigurationError.configurationTooLarge) {
            try AntigravityToolServerConfiguration.plan(
                destination: folder.destination, existing: big, cliPath: cli, entryName: "rafu",
                removing: false)
        }
    }

    // MARK: Permission rules

    @Test func theRulesNameEachToolOnceForTheEntry() throws {
        let rules = AntigravityToolServerConfiguration.permissionRules(entryName: "rafu-lightning")
        #expect(rules == rules.sorted())
        #expect(Set(rules).count == rules.count)
        #expect(rules.contains("mcp(rafu-lightning/list_connections)"))
        #expect(rules.contains("mcp(rafu-lightning/send_message)"))
        #expect(rules.contains("mcp(rafu-lightning/receive_messages)"))
        for tool in CanvasAgentTool.allCases {
            #expect(rules.contains("mcp(rafu-lightning/\(tool.rawValue))"))
        }
        #expect(rules.count == CanvasAgentTool.allCases.count + 3)
        let argument = AntigravityToolServerConfiguration.settingsArgument(entryName: "rafu")
        #expect(argument.hasPrefix(#"{"permissions":{"allow":["mcp(rafu/"#))
        #expect(!argument.contains(" "))
        #expect(!argument.contains("\\/"))
        let decoded = try object(Data(argument.utf8))
        let allow = (decoded["permissions"] as? [String: Any])?["allow"] as? [String]
        #expect(allow == AntigravityToolServerConfiguration.permissionRules(entryName: "rafu"))
    }

    // MARK: Active or inert

    private var activeEnvironment: [String: String] {
        [
            "RAFU_CANVAS_TOKEN": "token", "RAFU_CANVAS_SOCKET": "/private/test.sock",
            "RAFU_CANVAS_AGY": "1", "RAFU_CANVAS_BRIDGE_CLI": "/bin/echo",
        ]
    }

    @Test func activeNeedsEveryGate() {
        let entry = AntigravityToolServerConfiguration.self
        #expect(entry.isActive(environment: activeEnvironment, executablePath: "/bin/echo"))
        for key in activeEnvironment.keys {
            var environment = activeEnvironment
            environment.removeValue(forKey: key)
            #expect(!entry.isActive(environment: environment, executablePath: "/bin/echo"))
        }
        var empty = activeEnvironment
        empty["RAFU_CANVAS_TOKEN"] = ""
        #expect(!entry.isActive(environment: empty, executablePath: "/bin/echo"))
        var relative = activeEnvironment
        relative["RAFU_CANVAS_SOCKET"] = "test.sock"
        #expect(!entry.isActive(environment: relative, executablePath: "/bin/echo"))
        var marker = activeEnvironment
        marker["RAFU_CANVAS_AGY"] = "0"
        #expect(!entry.isActive(environment: marker, executablePath: "/bin/echo"))
        // The other app variant's program: inert.
        #expect(!entry.isActive(environment: activeEnvironment, executablePath: "/bin/cat"))
        #expect(!entry.isActive(environment: activeEnvironment, executablePath: nil))
    }

    @Test func activeComparesPathsAfterResolvingLinks() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "agy-link-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appending(path: "rafu")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: URL(fileURLWithPath: "/bin/echo"))
        var environment = activeEnvironment
        environment["RAFU_CANVAS_BRIDGE_CLI"] = link.path
        #expect(
            AntigravityToolServerConfiguration.isActive(
                environment: environment, executablePath: "/bin/echo"))
    }

    @Test func theCurrentExecutablePathIsAbsolute() {
        let path = AntigravityToolServerConfiguration.currentExecutablePath()
        #expect(path?.hasPrefix("/") == true)
    }
}
