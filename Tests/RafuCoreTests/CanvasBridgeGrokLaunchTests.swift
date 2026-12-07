import Foundation
import Testing

@testable import RafuCore

/// Rafu's `grok` wrapper. No test starts the real `grok` and no test reads or
/// writes below the real home folder: `HOME` is a temporary folder and
/// `GROK_HOME` is never set to a real folder.
struct CanvasBridgeGrokLaunchTests {
    private struct Fixture {
        let root: URL
        let wrapper: URL
        let real: URL
        let cli = "/private/rafu"
        var environment: [String: String]

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("grok-launch-\(UUID().uuidString)")
            wrapper = root.appendingPathComponent("wrapper")
            real = root.appendingPathComponent("real")
            try FileManager.default.createDirectory(
                at: wrapper, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            let wrapperFile = wrapper.appendingPathComponent("grok")
            try Data(CanvasBridgeLaunch.wrapperScript(provider: "grok").utf8).write(
                to: wrapperFile)
            // As Grok's installer does: `grok` is a link to a file named after
            // its version.
            let versioned = real.appendingPathComponent("agent-host-2.0.13-macos-aarch64")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: versioned)
            for file in [wrapperFile, versioned] {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: file.path)
            }
            try FileManager.default.createSymbolicLink(
                at: real.appendingPathComponent("grok"), withDestinationURL: versioned)
            environment = [
                "PATH": "\(wrapper.path):\(real.path)", "HOME": root.path,
                "RAFU_CANVAS_WRAPPER_DIR": wrapper.path, "RAFU_CANVAS_BRIDGE_CLI": cli,
                "RAFU_CANVAS_TOKEN": "test-token", "RAFU_CANVAS_SOCKET": "/private/test.sock",
            ]
        }

        var configFile: URL {
            GrokToolServerConfiguration.destination(home: root, environment: environment)
        }

        /// Writes Rafu's block for `entry` into `<HOME>/.grok/config.toml`.
        func connect(entry: String = "rafu", command: String? = nil) throws {
            let change = try GrokToolServerConfiguration.plan(
                destination: configFile, existing: nil, cliPath: command ?? cli,
                entryName: entry, removing: false)
            try FileManager.default.createDirectory(
                at: configFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try change.after.write(to: configFile)
        }

        func plan(
            _ arguments: [String], identity: RafuAppIdentity = .release,
            environment override: [String: String]? = nil
        ) throws -> CanvasBridgeAgentLaunch {
            try CanvasBridgeLaunch.plan(
                provider: "grok", arguments: arguments, environment: override ?? environment,
                identity: identity, sendsPermissionRules: true)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func theGrokWrapperIsRecognisedAndTheStartKeepsTheLinkName() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(CanvasBridgeLaunch.wrapperProviders.contains("grok"))
        #expect(CanvasBridgeLaunch.isRafuWrapper(fixture.wrapper.appendingPathComponent("grok")))
        // Rafu tells Grok Build by argv[0]: the start uses the link, not the
        // versioned file it points at.
        let launch = try fixture.plan([])
        #expect(URL(fileURLWithPath: launch.executable).lastPathComponent == "grok")
        #expect(
            URL(fileURLWithPath: launch.executable).deletingLastPathComponent()
                .resolvingSymlinksInPath()
                == fixture.real.resolvingSymlinksInPath())
    }

    @Test func aConnectedEntryGivesTheMarkerAndOneAllowRuleForEachTool() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        let arguments = ["fix the tests"]
        let launch = try fixture.plan(arguments)
        #expect(launch.environment["RAFU_CANVAS_GROK"] == "1")
        let rules = GrokToolServerConfiguration.allowRules(entryName: "rafu")
        #expect(rules.contains("MCPTool(rafu__receive_messages)"))
        #expect(rules.contains("MCPTool(rafu__send_message)"))
        #expect(launch.arguments.count == rules.count * 2 + 1)
        #expect(Array(launch.arguments.prefix(2)) == ["--allow", rules[0]])
        #expect(launch.arguments.last == "fix the tests")
        // Never a mode flag, never the token in an argument.
        #expect(!launch.arguments.contains { $0.hasPrefix("--permission-mode") })
        #expect(!launch.arguments.contains("--always-approve"))
        #expect(!launch.arguments.contains { $0.contains("test-token") })
    }

    @Test func noEntryGivesNoMarkerAndNoRules() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try fixture.plan(["x"])
        #expect(launch.environment["RAFU_CANVAS_GROK"] == nil)
        #expect(launch.arguments == ["x"])
    }

    @Test func aUserAllowRuleWins() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        for arguments in [
            ["--allow", "Bash(ls)"], ["--allow=Bash(ls)"], ["--allowedTools", "Read"],
            ["--allowed-tools=Read"],
        ] {
            let launch = try fixture.plan(arguments)
            #expect(launch.arguments == arguments)
            #expect(launch.environment["RAFU_CANVAS_GROK"] == "1")
        }
    }

    @Test func anInheritedMarkerIsRemoved() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var environment = fixture.environment
        environment["RAFU_CANVAS_GROK"] = "1"
        // A headless grok started inside another grok.
        let nested = try fixture.plan(["-p", "hi"], environment: environment)
        #expect(nested.environment["RAFU_CANVAS_GROK"] == nil)
        // An interactive grok with no entry.
        let plain = try fixture.plan([], environment: environment)
        #expect(plain.environment["RAFU_CANVAS_GROK"] == nil)
    }

    @Test func theEntryOfTheOtherVariantOrAMovedAppDoesNotAttach() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect(entry: "rafu-lightning")
        #expect(try fixture.plan([]).environment["RAFU_CANVAS_GROK"] == nil)
        let lightning = try fixture.plan([], identity: .lightning)
        #expect(lightning.environment["RAFU_CANVAS_GROK"] == "1")
        #expect(lightning.arguments.contains("MCPTool(rafu-lightning__receive_messages)"))

        let moved = try Fixture()
        defer { moved.remove() }
        try moved.connect(command: "/old/place/rafu")
        #expect(try moved.plan([]).environment["RAFU_CANVAS_GROK"] == nil)
    }

    @Test func aMissingBridgeEnvironmentRefusesAnInteractiveStart() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var environment = fixture.environment
        environment.removeValue(forKey: "RAFU_CANVAS_TOKEN")
        #expect(throws: CanvasBridgeLaunch.LaunchError.self) {
            try fixture.plan([], environment: environment)
        }
        // A headless start does not need it.
        #expect(
            try fixture.plan(["-p", "hi"], environment: environment).arguments == ["-p", "hi"])
    }

    /// The attach table, pinned to `grok` 2.0.13 (`grok help`, 2026-12-07).
    @Test func attachTable() {
        let attaches: [[String]] = [
            [], ["fix the bug"], ["-m", "grok-4.7", "fix"], ["--effort", "high"],
            ["--resume"], ["-r", "abc"], ["-r", "--model", "x"], ["-c"],
            ["--worktree", "feat", "create this"], ["--allow", "Bash(ls)", "go"],
            ["--cwd", "/tmp", "models are nice"], ["--", "usage"],
        ]
        for arguments in attaches {
            #expect(CanvasBridgeLaunch.shouldAttach(provider: "grok", arguments: arguments))
        }
        let detaches: [[String]] = [
            ["-p", "hi"], ["--single", "hi"], ["--single=hi"], ["--prompt-file", "a.txt"],
            ["--prompt-json", "[]"], ["--version"], ["-v"], ["--help"], ["-h"],
            ["usage", "--json"], ["models"], ["mcp", "list"], ["login"], ["whoami"],
            ["sessions"], ["ah"], ["-m", "grok-4.7", "update"], ["help"], ["agent"],
        ]
        for arguments in detaches {
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "grok", arguments: arguments))
        }
    }
}
