import Foundation
import Testing

@testable import RafuCore

/// Rafu's `agy` wrapper. No test starts the real `agy` and no test reads or
/// writes below the real home folder: `HOME` is a temporary folder.
struct CanvasBridgeAntigravityLaunchTests {
    private struct Fixture {
        let root: URL
        let wrapper: URL
        let real: URL
        let cli = "/private/rafu"
        var environment: [String: String]

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("agy-launch-\(UUID().uuidString)")
            wrapper = root.appendingPathComponent("wrapper")
            real = root.appendingPathComponent("real")
            try FileManager.default.createDirectory(
                at: wrapper, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            let wrapperFile = wrapper.appendingPathComponent("agy")
            try Data(CanvasBridgeLaunch.wrapperScript(provider: "agy").utf8).write(to: wrapperFile)
            let realFile = real.appendingPathComponent("agy")
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: realFile)
            for file in [wrapperFile, realFile] {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: file.path)
            }
            environment = [
                "PATH": "\(wrapper.path):\(real.path)", "HOME": root.path,
                "RAFU_CANVAS_WRAPPER_DIR": wrapper.path, "RAFU_CANVAS_BRIDGE_CLI": cli,
                "RAFU_CANVAS_TOKEN": "test-token", "RAFU_CANVAS_SOCKET": "/private/test.sock",
            ]
        }

        /// Writes Rafu's entry for `entry` into `<HOME>/.gemini/config/mcp_config.json`.
        func connect(entry: String = "rafu", command: String? = nil) throws {
            let change = try AntigravityToolServerConfiguration.plan(
                destination: AntigravityToolServerConfiguration.destination(home: root),
                existing: nil, cliPath: command ?? cli, entryName: entry, removing: false)
            let folder = change.destination.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            try change.after.write(to: change.destination)
        }

        func plan(
            _ arguments: [String], identity: RafuAppIdentity = .release,
            rules: Bool = true, environment override: [String: String]? = nil
        ) throws -> CanvasBridgeAgentLaunch {
            try CanvasBridgeLaunch.plan(
                provider: "agy", arguments: arguments, environment: override ?? environment,
                identity: identity, sendsPermissionRules: rules)
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    @Test func theAgyWrapperIsRecognised() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(CanvasBridgeLaunch.wrapperProviders == ["claude", "codex", "agy", "grok"])
        #expect(CanvasBridgeLaunch.isRafuWrapper(fixture.wrapper.appendingPathComponent("agy")))
        // The launcher skips its own wrapper and finds the real agy.
        let launch = try fixture.plan([])
        #expect(
            launch.executable
                == fixture.real.appendingPathComponent("agy").resolvingSymlinksInPath().path)
    }

    @Test func aConnectedEntryGivesTheMarkerTheStatusKeyAndRulesFirst() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        let arguments = ["-i", "fix the tests"]
        let launch = try fixture.plan(arguments)
        #expect(launch.environment["RAFU_CANVAS_AGY"] == "1")
        #expect(launch.environment["AGY_CLI_OSC7501"] == "on")
        #expect(launch.arguments.first == "--settings")
        #expect(
            launch.arguments[1]
                == AntigravityToolServerConfiguration.settingsArgument(entryName: "rafu"))
        #expect(Array(launch.arguments.dropFirst(2)) == arguments)
        // The token stays in the environment; no argument carries it.
        #expect(!launch.arguments.contains { $0.contains("test-token") })
    }

    @Test func noEntryGivesNoMarkerAndNoSettings() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try fixture.plan(["-i", "x"])
        #expect(launch.environment["RAFU_CANVAS_AGY"] == nil)
        #expect(launch.environment["AGY_CLI_OSC7501"] == "on")
        #expect(launch.arguments == ["-i", "x"])
    }

    @Test func theEntryOfTheOtherVariantOrAMovedAppDoesNotAttach() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect(entry: "rafu-lightning")
        #expect(try fixture.plan([]).environment["RAFU_CANVAS_AGY"] == nil)
        let lightning = try fixture.plan([], identity: .lightning)
        #expect(lightning.environment["RAFU_CANVAS_AGY"] == "1")
        #expect(lightning.arguments.count == 2)
        #expect(lightning.arguments[1].contains("mcp(rafu-lightning/"))

        let moved = try Fixture()
        defer { moved.remove() }
        try moved.connect(command: "/old/place/rafu")
        #expect(try moved.plan([]).environment["RAFU_CANVAS_AGY"] == nil)
    }

    @Test func aUserSettingsArgumentWins() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        for arguments in [["--settings", "{}"], ["--settings={}"]] {
            let launch = try fixture.plan(arguments)
            #expect(launch.arguments == arguments)
            #expect(launch.environment["RAFU_CANVAS_AGY"] == "1")
        }
    }

    @Test func rulesOffGivesNoSettings() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        let launch = try fixture.plan(["-i", "x"], rules: false)
        #expect(launch.arguments == ["-i", "x"])
        #expect(launch.environment["RAFU_CANVAS_AGY"] == "1")
    }

    @Test func printModeAndSubcommandsNeverAttach() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.connect()
        var inherited = fixture.environment
        inherited["RAFU_CANVAS_AGY"] = "1"
        for arguments in [
            ["-p", "say ok"], ["--print", "x"], ["--print=x"], ["--help"], ["-h"], ["--version"],
        ] {
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "agy", arguments: arguments))
            let launch = try fixture.plan(arguments, environment: inherited)
            #expect(launch.arguments == arguments)
            // An outer agy's marker never reaches a nested print-mode agy.
            #expect(launch.environment["RAFU_CANVAS_AGY"] == nil)
            #expect(launch.environment["AGY_CLI_OSC7501"] == nil)
        }
        for subcommand in [
            "acp", "agent", "agents", "changelog", "conversations", "help", "install", "mcp",
            "mic-serve", "models", "plugin", "plugins", "remote-control", "update",
        ] {
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "agy", arguments: [subcommand]))
            #expect(
                !CanvasBridgeLaunch.shouldAttach(
                    provider: "agy", arguments: ["--model", "m", subcommand]))
        }
    }

    @Test func interactiveFormsAttach() {
        for arguments in [
            [], ["-i", "help me"], ["--prompt-interactive", "models"], ["--conversation=abc"],
            ["--conversation", "abc"], ["--model", "m"], ["-c"], ["-r", "abc"],
            ["--effort", "high", "-i", "update the docs"], ["--settings", "{}"],
        ] {
            #expect(CanvasBridgeLaunch.shouldAttach(provider: "agy", arguments: arguments))
        }
    }

    @Test func aMissingBridgeEnvironmentIsRefusedForAnInteractiveStart() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var environment = fixture.environment
        environment.removeValue(forKey: "RAFU_CANVAS_TOKEN")
        #expect(throws: CanvasBridgeLaunch.LaunchError.self) {
            try fixture.plan([], environment: environment)
        }
        // Print mode needs no bridge.
        #expect(try fixture.plan(["-p", "x"], environment: environment).arguments == ["-p", "x"])
    }

    @Test func theClaudeAndCodexTablesAreUnchanged() {
        // `-c` takes a value for Codex (config) and none for agy (continue).
        #expect(
            !CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["-c", "x", "exec"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "agy", arguments: ["-c", "models"]))
        #expect(CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["-c", "models"]))
        // `-p` is print for agy and Claude, a profile for Codex.
        #expect(CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["-p", "work"]))
    }
}
