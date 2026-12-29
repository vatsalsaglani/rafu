import Foundation
import Testing

@testable import RafuCore

struct CanvasBridgeLaunchTests {
    @Test func noninteractiveCommandsKeepOriginalArguments() {
        #expect(
            !CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["--print", "hello"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["mcp", "list"]))
        for command in ["agents", "kill", "logs", "respawn", "rm", "stop"] {
            #expect(
                !CanvasBridgeLaunch.shouldAttach(
                    provider: "claude", arguments: [command, "a1b2c3d4"]))
        }
        #expect(
            CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["attach", "a1b2c3d4"]))
        // A prompt that begins with the word is one argument.
        #expect(CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["stop the test"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["exec", "hello"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["--version"]))
        #expect(CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["--resume"]))
        #expect(
            !CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["resume", "--last"]))
        #expect(
            CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: ["review this change"]))
        #expect(
            !CanvasBridgeLaunch.shouldAttach(
                provider: "codex", arguments: ["--model", "example", "exec", "hello"]))
    }

    @Test func explicitCodexNavigationKeepsOriginalLaunchWithoutBridgeConfiguration() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        for arguments in [
            ["resume", "--last"], ["fork", "session-id"], ["agents"],
            ["--sandbox", "workspace-write", "resume", "session-id"],
            ["-c", "model=\"example\"", "fork", "--last"],
        ] {
            let launch = try CanvasBridgeLaunch.plan(
                provider: "codex", arguments: arguments, environment: fixture.environment)
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: arguments))
            #expect(launch.arguments == arguments)
            #expect(
                launch.environment
                    == fixture.environment.merging([
                        CanvasBridgeLaunch.launchPIDKey: String(getpid())
                    ]) { _, new in new })
            #expect(
                launch.executable
                    == fixture.real.appendingPathComponent("codex").resolvingSymlinksInPath().path)
        }
    }

    @Test("Codex attaches for one resumed thread id and for no other resume")
    func codexResumeOfAThreadIDAttaches() {
        let id = "0199F0A1-0000-7000-8000-00000000000A"
        for arguments in [
            ["resume", id],
            ["resume", id, "-c", "model=\"m\"", "-c", "model_reasoning_effort=\"low\""],
            ["-m", "m", "resume", id], ["resume", "-C", "/work", id, "go on"],
            ["resume", id, "--", "--last"], ["resume", id, "-c", "model=\"sandbox\""],
        ] {
            #expect(CanvasCodexResume.boundThread(arguments) == id.lowercased(), "\(arguments)")
            #expect(CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: arguments))
            #expect(!CanvasCodexResume.runsWithoutBridge(arguments))
        }
        for arguments in [
            ["resume"], ["resume", "--last"], ["resume", "a name"], ["resume", id, "--last"],
            ["resume", "--remote", "unix:///tmp/x", id], ["resume", "--cloud", id], ["fork", id],
            ["resume", id, "--help"], ["resume", "--cd", id], ["exec", "resume", id],
        ] {
            #expect(CanvasCodexResume.boundThread(arguments) == nil, "\(arguments)")
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: arguments))
            #expect(!CanvasCodexResume.runsWithoutBridge(arguments))
        }
    }

    @Test("A permission option keeps a resumed thread off the bridge, and Rafu says so")
    func codexResumeWithAPermissionOption() {
        let id = "0199f0a1-0000-7000-8000-00000000000a"
        for option in [
            ["-c", "sandbox_mode=\"read-only\""], ["--config=approval_policy=\"never\""],
            ["-csandbox_mode=\"read-only\""], ["-s", "read-only"], ["--sandbox=read-only"],
            ["--ask-for-approval", "never"], ["--approve-for-me"],
        ] {
            let arguments = ["resume", id] + option
            #expect(CanvasCodexResume.boundThread(arguments) == nil, "\(arguments)")
            #expect(CanvasCodexResume.runsWithoutBridge(arguments))
            #expect(!CanvasBridgeLaunch.shouldAttach(provider: "codex", arguments: arguments))
        }
    }

    @Test func launchSkipsWrapperAndPreservesArgumentBoundaries() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let arguments = ["--model", "model name", "a prompt; $(literal)"]
        let launch = try CanvasBridgeLaunch.plan(
            provider: "codex", arguments: arguments, environment: fixture.environment)
        #expect(
            launch.executable
                == fixture.real.appendingPathComponent("codex").resolvingSymlinksInPath().path)
        #expect(Array(launch.arguments.suffix(arguments.count)) == arguments)
        #expect(launch.arguments.contains("mcp_servers.rafu.args=[\"_canvas-mcp\",\"codex\"]"))
        #expect(launch.arguments.contains("mcp_servers.rafu.command=\"/private/rafu\""))
        #expect(!launch.arguments.contains(where: { $0.contains("\\/") }))
        #expect(
            launch.arguments.contains(
                "mcp_servers.rafu.env.RAFU_CANVAS_SOCKET=\"/private/test.sock\""))
    }

    @Test func codexLaunchPreApprovesOnlyRafusOwnToolServer() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let arguments = ["--model", "model name", "a prompt"]
        let launch = try CanvasBridgeLaunch.plan(
            provider: "codex", arguments: arguments, environment: fixture.environment)
        let pair = "mcp_servers.rafu.default_tools_approval_mode=\"approve\""
        #expect(launch.arguments.contains(pair))
        // Every override is for the rafu server only; no other server and no global setting.
        let overrides = launch.arguments.filter { $0.hasPrefix("mcp_servers.") }
        #expect(overrides.allSatisfy { $0.hasPrefix("mcp_servers.rafu.") })
        #expect(!launch.arguments.contains(where: { $0.hasPrefix("approval_policy") }))
        // The injected prefix ends where the user's arguments begin, as `run` splits it.
        let injected = Array(launch.arguments.dropLast(arguments.count))
        #expect(injected.contains(pair))
        #expect(!injected.contains("--model"))
        #expect(Array(launch.arguments.suffix(arguments.count)) == arguments)
    }

    @Test func claudeConfigIsPrivateAndContainsExplicitEnvironment() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try CanvasBridgeLaunch.plan(
            provider: "claude", arguments: [], environment: fixture.environment)
        let url = fixture.wrapper.appendingPathComponent("claude-mcp.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let servers = object?["mcpServers"] as? [String: Any]
        let server = servers?["rafu"] as? [String: Any]
        let environment = server?["env"] as? [String: String]
        #expect(
            environment == [
                "RAFU_CANVAS_TOKEN": "test-token", "RAFU_CANVAS_SOCKET": "/private/test.sock",
                "MCP_PROTOCOL_NEGOTIATION": "legacy",
            ])
        #expect(launch.environment["MCP_PROTOCOL_NEGOTIATION"] == "legacy")
        #expect(!launch.arguments.contains("test-token"))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    /// Rafu Lightning started from another Rafu terminal inherits that terminal's wrapper
    /// folder in PATH. Picking it made the launcher start itself again in a loop.
    @Test func launchSkipsAnotherRafuTerminalsWrapperFolder() throws {
        let fixture = try Fixture(foreignWrapperFolder: true)
        defer { fixture.remove() }
        let foreign = try #require(fixture.foreign)
        #expect(fixture.environment["PATH"]?.contains(foreign.path) == true)
        for provider in ["claude", "codex"] {
            for arguments in [[], ["--version"], ["a prompt"]] as [[String]] {
                let launch = try CanvasBridgeLaunch.plan(
                    provider: provider, arguments: arguments, environment: fixture.environment)
                #expect(
                    launch.executable
                        == fixture.real.appendingPathComponent(provider).resolvingSymlinksInPath()
                        .path)
            }
        }
    }

    /// A Homebrew update of Codex that did not finish left the `codex` link
    /// with no program behind it. The launcher must report "not found", so
    /// the terminal can show the cause and the commands to try.
    @Test func aBrokenProgramLinkIsReportedAsNotFound() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let broken = fixture.real.deletingLastPathComponent().appendingPathComponent("broken-bin")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: broken.appendingPathComponent("codex").path,
            withDestinationPath: broken.appendingPathComponent("gone/codex").path)
        var environment = fixture.environment
        environment["PATH"] = "\(fixture.wrapper.path):\(broken.path)"
        #expect(throws: CanvasBridgeLaunch.LaunchError.executableNotFound) {
            try CanvasBridgeLaunch.plan(
                provider: "codex", arguments: [], environment: environment)
        }
    }

    @Test func theNotFoundNoticeNamesTheCauseAndTheCommands() {
        let codex = CanvasBridgeLaunch.executableNotFoundNotice(provider: "codex")
        #expect(codex.hasPrefix("Rafu: Rafu could not find the codex program on the PATH."))
        #expect(codex.contains("Likely cause:"))
        #expect(codex.contains("which -a codex"))
        #expect(codex.contains("brew reinstall --cask codex"))
        #expect(codex.contains("npm install -g @openai/codex"))
        // fish refuses a command substitution in command position.
        #expect(!codex.contains("$("))
        let claude = CanvasBridgeLaunch.executableNotFoundNotice(provider: "claude")
        #expect(claude.contains("which -a claude"))
        #expect(!claude.contains("codex"))
    }

    @Test func launchSkipsARenamedRafuWrapperByContent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let renamed = fixture.root.appendingPathComponent("renamed-bin")
        try FileManager.default.createDirectory(at: renamed, withIntermediateDirectories: true)
        for provider in ["claude", "codex"] {
            try Fixture.writeExecutable(
                CanvasBridgeLaunch.wrapperScript(provider: provider) + "\n",
                at: renamed.appendingPathComponent(provider))
        }
        var environment = fixture.environment
        environment["PATH"] = "\(fixture.wrapper.path):\(renamed.path):\(fixture.real.path)"
        for provider in ["claude", "codex"] {
            let launch = try CanvasBridgeLaunch.plan(
                provider: provider, arguments: [], environment: environment)
            #expect(
                launch.executable
                    == fixture.real.appendingPathComponent(provider).resolvingSymlinksInPath().path)
        }
    }

    @Test func launchKeepsAUserScriptThatIsNotARafuWrapper() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let user = fixture.root.appendingPathComponent("user-bin")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        for provider in ["claude", "codex"] {
            try Fixture.writeExecutable(
                "#!/bin/sh\nexec /opt/example/\(provider) \"$@\"\n",
                at: user.appendingPathComponent(provider))
        }
        var environment = fixture.environment
        environment["PATH"] = "\(fixture.wrapper.path):\(user.path):\(fixture.real.path)"
        for provider in ["claude", "codex"] {
            let launch = try CanvasBridgeLaunch.plan(
                provider: provider, arguments: [], environment: environment)
            #expect(
                launch.executable
                    == user.appendingPathComponent(provider).resolvingSymlinksInPath().path)
        }
    }

    @Test func waitShimRunsTheHiddenWaitModeAndIsARafuWrapper() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let script = CanvasBridgeLaunch.waitShimScript
        #expect(script == "#!/bin/sh\nexec \"$RAFU_CANVAS_BRIDGE_CLI\" _canvas-wait-messages")
        // No argument reaches the waiter.
        #expect(!script.contains("$@"))
        #expect(
            CanvasBridgeLaunch.shims.map(\.name) == [
                "claude", "codex", "agy", "grok", "rafu-wait-messages",
            ])
        let file = fixture.root.appendingPathComponent("rafu-wait-messages")
        for text in [script, script + "\n"] {
            try Fixture.writeExecutable(text, at: file)
            #expect(CanvasBridgeLaunch.isRafuWrapper(file))
        }
    }

    @Test func wrapperScriptIsRecognizedWithAndWithoutTrailingNewline() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = fixture.root.appendingPathComponent("probe")
        for provider in ["claude", "codex"] {
            let script = CanvasBridgeLaunch.wrapperScript(provider: provider)
            #expect(script.contains("_canvas-agent \(provider) "))
            for text in [script, script + "\n"] {
                try Fixture.writeExecutable(text, at: file)
                #expect(CanvasBridgeLaunch.isRafuWrapper(file))
            }
        }
        try Fixture.writeExecutable("#!/bin/sh\nexit 0\n", at: file)
        #expect(!CanvasBridgeLaunch.isRafuWrapper(file))
        #expect(!CanvasBridgeLaunch.isRafuWrapper(fixture.root.appendingPathComponent("missing")))
    }

    @Test func reentryIsDetectedOnlyForTheSamePid() throws {
        let key = CanvasBridgeLaunch.launchPIDKey
        #expect(CanvasBridgeLaunch.isReentry(environment: [key: "4242"], pid: 4242))
        #expect(!CanvasBridgeLaunch.isReentry(environment: [key: "4242"], pid: 4243))
        #expect(!CanvasBridgeLaunch.isReentry(environment: [:], pid: 4242))
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try CanvasBridgeLaunch.plan(
            provider: "claude", arguments: [], environment: fixture.environment)
        #expect(launch.environment[key] == String(getpid()))
        #expect(CanvasBridgeLaunch.isReentry(environment: launch.environment, pid: getpid()))
        #expect(
            CanvasBridgeLaunch.run(
                provider: "claude", arguments: [], environment: launch.environment) == 127)
    }

    /// Claude Code 2.1.304 rejected `claude 'prompt'` because the prompt followed
    /// `--dangerously-load-development-channels server:rafu` and became a second entry.
    @Test func claudeBridgeFlagsNeverTakeAUserArgument() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let config = fixture.wrapper.appendingPathComponent("claude-mcp.json").path
        let prompt = "Read the note titled \"Local Keycloak – brief\"; run $(literal) 'as is'"
        let cases: [[String]] = [
            [prompt],
            ["--model", "sonnet", "--permission-mode", "plan", prompt],
            [prompt, "--add-dir", "/tmp/a", "/tmp/b"],
            ["--resume"],
            ["--resume", "session-id"],
            ["--", "-a prompt that starts with a dash"],
            ["--model", "sonnet", "--", prompt],
            [],
        ]
        for arguments in cases {
            #expect(CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: arguments))
            let launch = try CanvasBridgeLaunch.plan(
                provider: "claude", arguments: arguments, environment: fixture.environment)
            #expect(
                launch.arguments
                    == [
                        "--mcp-config=\(config)",
                        "--dangerously-load-development-channels=server:rafu",
                        "--allowedTools=mcp__rafu",
                    ] + arguments)
            // The spaced variadic form must never appear: it would capture what follows.
            #expect(!launch.arguments.contains("--mcp-config"))
            #expect(!launch.arguments.contains("--dangerously-load-development-channels"))
            #expect(!launch.arguments.contains("--allowedTools"))
            let parsed = VariadicCapture(launch.arguments)
            #expect(parsed.values["--mcp-config"] == [config])
            #expect(parsed.values["--dangerously-load-development-channels"] == ["server:rafu"])
            #expect(parsed.values["--allowedTools"] == ["mcp__rafu"])
            #expect(parsed.rest == arguments)
        }
        // The old spaced prefix: the parse model reproduces the reported failure.
        let old = VariadicCapture(
            ["--mcp-config", config, "--dangerously-load-development-channels", "server:rafu"]
                + [prompt])
        #expect(old.values["--dangerously-load-development-channels"] == ["server:rafu", prompt])
        #expect(old.rest.isEmpty)
    }

    /// Claude asked "Tool use - rafu - Send Message Tool (MCP). Do you want to proceed?"
    /// for Rafu's own tools. The server-level spec pre-approves them for this session.
    @Test func theClaudeLaunchPreApprovesRafuTools() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try CanvasBridgeLaunch.plan(
            provider: "claude", arguments: [], environment: fixture.environment)
        #expect(launch.arguments.contains("--allowedTools=mcp__rafu"))
        #expect(!launch.arguments.contains("--allowedTools"))
        #expect(launch.arguments.filter { $0.hasPrefix("--allowedTools") }.count == 1)
    }

    @Test func theUserArgumentsFollowTheRafuFlags() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let user = ["--allowedTools", "Bash(git status)", "--permission-mode", "plan", "prompt"]
        let launch = try CanvasBridgeLaunch.plan(
            provider: "claude", arguments: user, environment: fixture.environment)
        #expect(Array(launch.arguments.suffix(user.count)) == user)
        #expect(launch.arguments.prefix(3).allSatisfy { $0.hasPrefix("--") && $0.contains("=") })
        #expect(CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: user))
    }

    @Test func theCodexLaunchIsUnchanged() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let launch = try CanvasBridgeLaunch.plan(
            provider: "codex", arguments: ["hello"], environment: fixture.environment)
        #expect(!launch.arguments.contains { $0.contains("allowedTools") })
        #expect(launch.arguments.last == "hello")
    }

    @Test func theClaudeAttachRulesKeepSubcommandsAndPrintOut() {
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["mcp", "list"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["-p", "hi"]))
        #expect(!CanvasBridgeLaunch.shouldAttach(provider: "claude", arguments: ["--help"]))
    }

    /// Commander's rule for the two Rafu flags: `--flag value...` takes each later token
    /// up to the next one that starts with `-`; `--flag=value` takes only its own value.
    private struct VariadicCapture {
        var values: [String: [String]] = [:]
        var rest: [String] = []

        init(_ argv: [String]) {
            let flags = [
                "--mcp-config", "--dangerously-load-development-channels", "--allowedTools",
            ]
            var active: String?
            for (index, token) in argv.enumerated() {
                if token == "--" {
                    rest += argv[index...]
                    return
                }
                if let flag = active, !token.hasPrefix("-") {
                    values[flag, default: []].append(token)
                    continue
                }
                active = nil
                if flags.contains(token) {
                    active = token
                } else if let flag = flags.first(where: { token.hasPrefix("\($0)=") }) {
                    values[flag, default: []].append(String(token.dropFirst(flag.count + 1)))
                } else {
                    rest.append(token)
                }
            }
        }
    }

    private struct Fixture {
        let root: URL
        let wrapper: URL
        let real: URL
        /// Another Rafu terminal's wrapper folder, holding real wrapper scripts.
        let foreign: URL?
        let environment: [String: String]

        static func writeExecutable(_ text: String, at file: URL) throws {
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: file.path)
        }

        init(foreignWrapperFolder: Bool = false) throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            wrapper = root.appendingPathComponent("wrapper")
            real = root.appendingPathComponent("real")
            try FileManager.default.createDirectory(
                at: wrapper, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            for directory in [wrapper, real] {
                for provider in ["codex", "claude"] {
                    let file = directory.appendingPathComponent(provider)
                    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o700], ofItemAtPath: file.path)
                }
            }
            var path = "\(wrapper.path):\(real.path)"
            if foreignWrapperFolder {
                let folder = root.appendingPathComponent(
                    "\(CanvasBridgeLaunch.wrapperDirectoryPrefix)\(UUID().uuidString)")
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                for provider in ["claude", "codex"] {
                    try Self.writeExecutable(
                        CanvasBridgeLaunch.wrapperScript(provider: provider) + "\n",
                        at: folder.appendingPathComponent(provider))
                }
                foreign = folder
                path = "\(wrapper.path):\(folder.path):\(real.path)"
            } else {
                foreign = nil
            }
            environment = [
                "PATH": path,
                "RAFU_CANVAS_WRAPPER_DIR": wrapper.path, "RAFU_CANVAS_BRIDGE_CLI": "/private/rafu",
                "RAFU_CANVAS_TOKEN": "test-token", "RAFU_CANVAS_SOCKET": "/private/test.sock",
            ]
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }
}
