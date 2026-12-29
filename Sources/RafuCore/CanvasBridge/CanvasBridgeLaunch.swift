import Darwin
import Foundation

public nonisolated struct CanvasBridgeAgentLaunch: Sendable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
}

/// Builds an explicit provider launch. This does not invoke a shell or change provider permissions.
public nonisolated enum CanvasBridgeLaunch {
    public enum LaunchError: Error {
        case unsupportedProvider
        case missingBridgeEnvironment
        case executableNotFound
        /// The node names an agent profile that is not there, or the app
        /// refused. The launcher starts nothing.
        case profileUnavailable
        /// The app did not answer the question in time, twice. The launcher
        /// starts nothing; the user starts the agent again.
        case noAnswer
    }

    /// The one line the launcher prints when it refuses a start for the node's
    /// agent profile. It has no path and no token.
    public static let profileUnavailableNotice =
        "Rafu: This terminal's agent profile is not available. Select a profile for this node in Rafu, then start the agent again."

    /// The one line the launcher prints when the app did not answer the
    /// profile question in time (two tries). It has no path and no token.
    public static let noAnswerNotice = "Rafu did not answer. Start the agent again."

    /// The lines the launcher prints when no real `provider` program is on
    /// `PATH` (Rafu's own wrapper does not count). It names the likely cause
    /// and the commands to try in the same terminal. The commands work in
    /// zsh, bash and fish. It has no path of the user's and no token.
    public static func executableNotFoundNotice(provider: String) -> String {
        var lines = [
            "Rafu: Rafu could not find the \(provider) program on the PATH.",
            "Likely cause: an update or a removal of \(provider) did not finish, for example a Homebrew update while \(provider) ran. The link to \(provider) stays, but the program is not there now. Before the update, the link pointed to a working program.",
            "Try in this terminal:",
            "  which -a \(provider)              Rafu's own wrapper (in a rafu-canvas-shell folder) is not the program.",
            "  ls -la /opt/homebrew/bin/\(provider)   For Homebrew: the link and its target.",
        ]
        if provider == "codex" {
            lines += [
                "  brew reinstall --cask codex     If you installed Codex with Homebrew.",
                "  npm install -g @openai/codex    If you installed Codex with npm.",
            ]
        } else {
            lines.append("  Install \(provider) again with the method that you used first.")
        }
        lines.append(
            "Close the terminals that still run \(provider) before you install it again. Then start \(provider) again."
        )
        return lines.joined(separator: "\n")
    }

    /// The time limit of one `agent_profile` exchange. The app answers on the
    /// main actor, which can be busy, so the limit is 5 seconds, like the
    /// Full access grant. The launcher tries two times before it refuses.
    static let profileExchangeSeconds = 5

    /// Every Rafu terminal puts its private wrapper folder on `PATH`. The folder name starts
    /// with this prefix, so another terminal's folder can be recognized by name.
    public static let wrapperDirectoryPrefix = "rafu-canvas-shell-"

    /// Names the process that started this launcher. `execve` keeps the pid, so a second
    /// entry in the same pid is a loop through a wrapper, never a nested agent start.
    public static let launchPIDKey = "RAFU_CANVAS_LAUNCH_PID"

    /// The commands that get a Rafu wrapper in each Ensemble terminal's private folder.
    public static let wrapperProviders = ["claude", "codex", "agy", "grok"]

    /// The exact text of a provider wrapper in a terminal's private folder.
    /// The terminal bootstrap writes it and `resolve` recognizes it: one source of truth.
    public static func wrapperScript(provider: String) -> String {
        "#!/bin/sh\nexec \"$RAFU_CANVAS_BRIDGE_CLI\" _canvas-agent \(provider) \"$@\""
    }

    /// The exact text of the message waiter in a terminal's private folder
    /// (`CanvasBridgeMessageWait.commandName`). The `agy` agent starts it as
    /// a background task; it takes no arguments.
    public static let waitShimScript =
        "#!/bin/sh\nexec \"$RAFU_CANVAS_BRIDGE_CLI\" \(CanvasBridgeMessageWait.cliMode)"

    /// Every file the terminal bootstrap writes into the private folder:
    /// name and text. `isRafuWrapper` recognizes each one.
    public static var shims: [(name: String, script: String)] {
        wrapperProviders.map { ($0, wrapperScript(provider: $0)) }
            + [(CanvasBridgeMessageWait.commandName, waitShimScript)]
    }

    /// True when `environment` shows that this very process already ran the launcher.
    static func isReentry(environment: [String: String], pid: Int32) -> Bool {
        environment[launchPIDKey] == String(pid)
    }

    /// True when the file is a Rafu wrapper, whatever folder or name holds it.
    /// Reads at most 256 bytes.
    public static func isRafuWrapper(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return shims.contains { shim in
            text == shim.script || text == shim.script + "\n"
        }
    }

    public static func plan(
        provider: String, arguments: [String], environment: [String: String]
    ) throws -> CanvasBridgeAgentLaunch {
        try plan(
            provider: provider, arguments: arguments, environment: environment, identity: nil,
            sendsPermissionRules: AntigravityToolServerConfiguration.sendsPermissionRules)
    }

    /// `identity` names the app variant for the Antigravity entry (`nil`: the
    /// running app). Tests pass both seams.
    static func plan(
        provider: String, arguments: [String], environment: [String: String],
        identity: RafuAppIdentity?, sendsPermissionRules: Bool
    ) throws -> CanvasBridgeAgentLaunch {
        guard wrapperProviders.contains(provider) else {
            throw LaunchError.unsupportedProvider
        }
        let executable = try resolve(provider: provider, environment: environment)
        var launch = CanvasBridgeAgentLaunch(
            executable: executable, arguments: arguments, environment: environment)
        launch.environment[launchPIDKey] = String(getpid())
        if provider == "agy" {
            return try antigravityPlan(
                launch, arguments: arguments, environment: environment, identity: identity,
                sendsPermissionRules: sendsPermissionRules)
        }
        if provider == "grok" {
            return try grokPlan(
                launch, arguments: arguments, environment: environment, identity: identity)
        }
        guard shouldAttach(provider: provider, arguments: arguments) else { return launch }
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let cli = environment["RAFU_CANVAS_BRIDGE_CLI"], cli.hasPrefix("/"),
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/"),
            let directory = environment["RAFU_CANVAS_WRAPPER_DIR"]
        else { throw LaunchError.missingBridgeEnvironment }
        let bridgeEnvironment = ["RAFU_CANVAS_TOKEN": token, "RAFU_CANVAS_SOCKET": socket]
        if provider == "claude" {
            let config: [String: Any] = [
                "mcpServers": [
                    "rafu": [
                        "type": "stdio", "command": cli, "args": ["_canvas-mcp", "claude"],
                        "env": bridgeEnvironment.merging(["MCP_PROTOCOL_NEGOTIATION": "legacy"]) {
                            _, value in value
                        },
                    ]
                ]
            ]
            let data = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
            let configURL = URL(fileURLWithPath: directory).appendingPathComponent(
                "claude-mcp.json")
            // The parent owns this private directory and removes it when the terminal closes.
            try data.write(to: configURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: configURL.path)
            launch.arguments = claudeBridgeArguments(configPath: configURL.path) + arguments
            launch.environment["MCP_PROTOCOL_NEGOTIATION"] = "legacy"
        } else {
            launch.arguments =
                [
                    "-c", "mcp_servers.rafu.command=\(try quoted(cli))",
                    "-c", "mcp_servers.rafu.args=[\"_canvas-mcp\",\"codex\"]",
                    "-c", "mcp_servers.rafu.env.RAFU_CANVAS_TOKEN=\(try quoted(token))",
                    "-c", "mcp_servers.rafu.env.RAFU_CANVAS_SOCKET=\(try quoted(socket))",
                    // Rafu's own tool server only. Ensemble Agent control already
                    // decides every call, so Codex must not ask a second time. The
                    // flags reach this terminal's private app-server, never
                    // ~/.codex/config.toml, and no other MCP server is affected.
                    "-c", "mcp_servers.rafu.default_tools_approval_mode=\(try quoted("approve"))",
                ] + arguments
        }
        return launch
    }

    /// The Antigravity launch. `agy` has no per-launch tool server, so Rafu's
    /// tools come from the one global entry (`AntigravityToolServerConfiguration`).
    /// The launcher only sets the marker that makes that entry's server
    /// active, and only for an interactive start while the entry is connected.
    /// A read error counts as not connected and never stops the launch.
    private static func antigravityPlan(
        _ plain: CanvasBridgeAgentLaunch, arguments: [String], environment: [String: String],
        identity: RafuAppIdentity?, sendsPermissionRules: Bool
    ) throws -> CanvasBridgeAgentLaunch {
        var launch = plain
        // A marker inherited from an outer agy (a command that agy runs) must not
        // make a nested print-mode agy take over the terminal's route.
        launch.environment.removeValue(forKey: AntigravityToolServerConfiguration.attachKey)
        guard shouldAttach(provider: "agy", arguments: arguments) else { return launch }
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let cli = environment["RAFU_CANVAS_BRIDGE_CLI"], cli.hasPrefix("/"),
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/")
        else { throw LaunchError.missingBridgeEnvironment }
        // The terminal status (OSC 7501) that the terminal reads for Up next.
        launch.environment["AGY_CLI_OSC7501"] = "on"
        let home =
            environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
        let entryName = AntigravityToolServerConfiguration.entryName(for: identity ?? .current)
        guard
            AntigravityToolServerConfiguration.readStatus(
                home: URL(fileURLWithPath: home, isDirectory: true), cliPath: cli,
                entryName: entryName) == .connected
        else { return launch }
        launch.environment[AntigravityToolServerConfiguration.attachKey] = "1"
        let userSettings = arguments.contains { $0 == "--settings" || $0.hasPrefix("--settings=") }
        if sendsPermissionRules, !userSettings {
            launch.arguments =
                [
                    "--settings",
                    AntigravityToolServerConfiguration.settingsArgument(entryName: entryName),
                ] + arguments
        }
        return launch
    }

    /// The options of `grok` that hold an allow rule. When the user gives one,
    /// Rafu adds no rule of its own: the user's rules win.
    static let grokAllowOptions = ["--allow", "--allowedTools", "--allowed-tools"]

    /// The Grok Build launch. `grok` has no per-launch tool server, so Rafu's
    /// tools come from the one global entry (`GrokToolServerConfiguration`).
    /// The launcher sets the marker that makes that entry's server active,
    /// only for an interactive start while the entry is connected, and adds
    /// one `--allow MCPTool(<entry>__<tool>)` for each Rafu tool unless the
    /// user gave an allow rule. It never adds a mode flag. A read error
    /// counts as not connected and never stops the launch.
    private static func grokPlan(
        _ plain: CanvasBridgeAgentLaunch, arguments: [String], environment: [String: String],
        identity: RafuAppIdentity?
    ) throws -> CanvasBridgeAgentLaunch {
        var launch = plain
        // A marker inherited from an outer grok (a command that grok runs) must
        // not make a nested grok take over the terminal's route.
        launch.environment.removeValue(forKey: GrokToolServerConfiguration.attachKey)
        guard shouldAttach(provider: "grok", arguments: arguments) else { return launch }
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let cli = environment["RAFU_CANVAS_BRIDGE_CLI"], cli.hasPrefix("/"),
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/")
        else { throw LaunchError.missingBridgeEnvironment }
        let home =
            environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
        let entryName = GrokToolServerConfiguration.entryName(for: identity ?? .current)
        let destination = GrokToolServerConfiguration.destination(
            home: URL(fileURLWithPath: home, isDirectory: true), environment: environment)
        guard
            GrokToolServerConfiguration.readStatus(
                destination: destination, cliPath: cli, entryName: entryName) == .connected
        else { return launch }
        launch.environment[GrokToolServerConfiguration.attachKey] = "1"
        let userRules = arguments.contains { argument in
            grokAllowOptions.contains { argument == $0 || argument.hasPrefix($0 + "=") }
        }
        if !userRules {
            launch.arguments =
                GrokToolServerConfiguration.allowRules(entryName: entryName).flatMap {
                    ["--allow", $0]
                } + arguments
        }
        return launch
    }

    // MARK: Agent profile

    /// Asks the app which account this terminal node uses for `provider`.
    /// Only `claude` and `codex` ask. With no bridge token or socket no node
    /// is known, so the answer is `none` (today's behaviour) and no exchange
    /// runs. Otherwise a thrown exchange is tried one more time; a second
    /// failure throws `noAnswer`, and a refusal or a response with no answer
    /// throws `profileUnavailable`. It never falls back to the default
    /// account. `attaches` is true for an interactive start that attaches the
    /// bridge: only then does the app record the profile as in use.
    static func profileAnswer(
        provider: String, environment: [String: String], attaches: Bool = false,
        exchange: (CanvasBridgeRequest) throws -> CanvasBridgeResponse
    ) throws -> CanvasBridgeAgentProfile {
        guard AgentProfileKind(rawValue: provider) != nil else { return .defaultAccount }
        guard let token = environment["RAFU_CANVAS_TOKEN"], !token.isEmpty,
            let socket = environment["RAFU_CANVAS_SOCKET"], !socket.isEmpty
        else { return .defaultAccount }
        let request = CanvasBridgeRequest(
            token: token, operation: CanvasBridgeAgentProfile.profileOperation,
            provider: provider, attached: attaches ? true : nil)
        let response: CanvasBridgeResponse
        do {
            response = try exchange(request)
        } catch {
            guard let second = try? exchange(request) else { throw LaunchError.noAnswer }
            response = second
        }
        guard response.error == nil, let answer = response.agentProfile else {
            throw LaunchError.profileUnavailable
        }
        return answer
    }

    /// Applies the app's answer to the environment of one agent start.
    /// `none` returns the input unchanged. `profile` sets the kind's one folder
    /// variable to the folder text exactly as given, and removes each name of
    /// `removes` only when it is in the kind's fixed list. `missing` (or a
    /// `profile` answer with no folder) throws `profileUnavailable`.
    /// `report` gets one line when the incoming folder variable named another
    /// folder (for example a hand-typed launcher script).
    static func applying(
        _ answer: CanvasBridgeAgentProfile, provider: String, to environment: [String: String],
        report: (String) -> Void = { _ in }
    ) throws -> [String: String] {
        switch answer.state {
        case .none:
            return environment
        case .missing:
            throw LaunchError.profileUnavailable
        case .profile:
            guard let kind = AgentProfileKind(rawValue: provider),
                let folder = answer.configDirectory, folder.hasPrefix("/")
            else { throw LaunchError.profileUnavailable }
            var result = environment
            let allowed = Set(kind.removedVariables)
            for name in answer.removes where allowed.contains(name) {
                result.removeValue(forKey: name)
            }
            if let incoming = environment[kind.folderVariable], incoming != folder {
                let name = answer.name.map { CanvasAgentText.singleLine($0, limit: 40) }
                report(
                    name.map { "Rafu: This node uses the profile \($0)." }
                        ?? "Rafu: This node uses another agent profile.")
            }
            result[kind.folderVariable] = folder
            return result
        }
    }

    /// The environment for one start: the answer, applied. A seam for tests.
    static func profiledEnvironment(
        provider: String, environment: [String: String], attaches: Bool = false,
        exchange: (CanvasBridgeRequest) throws -> CanvasBridgeResponse,
        report: (String) -> Void
    ) throws -> [String: String] {
        let answer = try profileAnswer(
            provider: provider, environment: environment, attaches: attaches,
            exchange: exchange)
        return try applying(answer, provider: provider, to: environment, report: report)
    }

    /// The exchange on this terminal's private socket.
    private static func socketExchange(environment: [String: String])
        -> (CanvasBridgeRequest) throws -> CanvasBridgeResponse
    {
        { request in
            guard let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/") else {
                throw LaunchError.missingBridgeEnvironment
            }
            let client = LauncherIPCClient(
                socketURL: URL(fileURLWithPath: socket), timeoutSeconds: profileExchangeSeconds)
            let response = try client.exchange(
                LauncherIPCEnvelope(kind: .canvasBridge, canvasBridge: request))
            guard case .canvasBridge(let result) = response else {
                throw LaunchError.missingBridgeEnvironment
            }
            return result
        }
    }

    private static func writeStandardError(_ line: String) {
        try? FileHandle.standardError.write(contentsOf: Data((line + "\n").utf8))
    }

    /// Replaces only this CLI process. Failure returns a shell-compatible status without printing secrets.
    public static func run(
        provider: String, arguments: [String],
        environment incoming: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int32 {
        if isReentry(environment: incoming, pid: getpid()) {
            try? FileHandle.standardError.write(
                contentsOf: Data(
                    ("Rafu: The \(provider) command leads back to Rafu's launcher. "
                        + "Open a new terminal; if this repeats, remove old "
                        + "rafu-canvas-shell folders from PATH.\n").utf8))
            return 127
        }
        // The node's agent profile is applied before `plan`, so it also holds
        // for a command that does not attach (`claude auth login`, `codex login`).
        let environment: [String: String]
        do {
            environment = try profiledEnvironment(
                provider: provider, environment: incoming,
                attaches: shouldAttach(provider: provider, arguments: arguments),
                exchange: socketExchange(environment: incoming), report: writeStandardError)
        } catch LaunchError.noAnswer {
            writeStandardError(noAnswerNotice)
            return 127
        } catch {
            writeStandardError(profileUnavailableNotice)
            return 127
        }
        do {
            let launch = try plan(
                provider: provider, arguments: arguments, environment: environment)
            announceClaudeLaunch(
                provider: provider, arguments: arguments, environment: environment)
            if provider == "codex", CanvasCodexResume.runsWithoutBridge(arguments) {
                writeStandardError(CanvasCodexResume.withoutBridgeNotice)
            }
            if provider == "codex", shouldAttach(provider: provider, arguments: arguments) {
                return CanvasCodexSession.run(
                    executable: launch.executable, arguments: arguments,
                    environment: launch.environment,
                    serverArguments: Array(launch.arguments.dropLast(arguments.count))
                )
            }
            let argv = ([launch.executable] + launch.arguments).map { strdup($0) } + [nil]
            let envp =
                launch.environment.sorted { $0.key < $1.key }.map {
                    strdup("\($0.key)=\($0.value)")
                } + [nil]
            defer {
                for pointer in argv { free(pointer) }
                for pointer in envp { free(pointer) }
            }
            argv.withUnsafeBufferPointer { argumentBuffer in
                envp.withUnsafeBufferPointer { environmentBuffer in
                    _ = execve(
                        launch.executable, argumentBuffer.baseAddress!,
                        environmentBuffer.baseAddress!)
                }
            }
            try? FileHandle.standardError.write(
                contentsOf:
                    Data("Rafu: The agent executable could not start.\n".utf8))
            return 126
        } catch LaunchError.executableNotFound {
            writeStandardError(executableNotFoundNotice(provider: provider))
            return 127
        } catch {
            try? FileHandle.standardError.write(
                contentsOf:
                    Data("Rafu: The Ensemble agent launch could not be prepared.\n".utf8))
            return 127
        }
    }

    /// Tells the app that this terminal is about to run Claude with Rafu's channel
    /// flag, so the app can watch for Claude's channel dialog (`CanvasChannelPrompt`).
    /// Best effort: a closed app, a refusal, or a slow answer (one second at most)
    /// is ignored and never changes the launch. It sends no terminal content.
    private static func announceClaudeLaunch(
        provider: String, arguments: [String], environment: [String: String]
    ) {
        guard
            let request = CanvasChannelPrompt.launchRequest(
                provider: provider, arguments: arguments, environment: environment),
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/")
        else { return }
        let client = LauncherIPCClient(socketURL: URL(fileURLWithPath: socket), timeoutSeconds: 1)
        _ = try? client.exchange(LauncherIPCEnvelope(kind: .canvasBridge, canvasBridge: request))
    }

    /// Claude's `--mcp-config`, `--dangerously-load-development-channels`, and
    /// `--allowedTools` are variadic. The spaced form takes every later non-option token,
    /// so a user prompt became a channel entry. The `--flag=value` form takes exactly one
    /// value and never reads the next argument, so the user's arguments keep their own
    /// meaning.
    ///
    /// `--allowedTools=mcp__rafu` is a server-level permission spec: it pre-approves every
    /// tool of Rafu's own tool server for this one Claude session, as the Codex launch does
    /// with its approval mode. It writes no settings file. Ensemble's Agent control
    /// (Off / Ask / Allow) stays the only gate on what those tools may change. If a Claude
    /// build stops matching the server-level name, the fallbacks are `mcp__rafu__*` and
    /// each tool name.
    static func claudeBridgeArguments(configPath: String) -> [String] {
        [
            "--mcp-config=\(configPath)",
            "--dangerously-load-development-channels=server:rafu",
            "--allowedTools=mcp__rafu",
        ]
    }

    public static func shouldAttach(provider: String, arguments: [String]) -> Bool {
        if arguments.contains("--help") || arguments.contains("-h")
            || arguments.contains("--version")
        {
            return false
        }
        if provider == "grok" { return grokShouldAttach(arguments) }
        if provider == "claude" || provider == "agy" {
            if arguments.contains(where: {
                $0 == "-p" || $0 == "--print" || $0.hasPrefix("--print=")
            }) {
                return false
            }
            let subcommands: Set<String> =
                provider == "agy"
                ? [
                    "acp", "agent", "agents", "changelog", "conversations", "help", "install",
                    "mcp", "mic-serve", "models", "plugin", "plugins", "remote-control", "update",
                ]
                : [
                    "auth", "mcp", "plugin", "plugins", "doctor", "install", "update", "upgrade",
                    "setup-token", "help",
                    // They manage background conversations and start none here.
                    "agents", "kill", "logs", "respawn", "rm", "stop",
                ]
            return !subcommands.contains(
                firstPositionalArgument(arguments, provider: provider) ?? "")
        }
        let subcommands: Set<String> = [
            "exec", "e", "review", "login", "logout", "mcp", "mcp-server", "app-server",
            "completion", "sandbox", "debug", "apply", "a", "cloud", "features", "help", "app",
            "resume", "fork", "agents",
        ]
        if CanvasCodexResume.boundThread(arguments) != nil { return true }
        return !subcommands.contains(firstPositionalArgument(arguments, provider: provider) ?? "")
    }

    /// The subcommands of `grok` 2.0.13 (`grok help`, 2026-12-07) and their
    /// aliases. A first word that is not one of them is a prompt
    /// (`grok [PROMPT]`), and the start is interactive.
    static let grokSubcommands: Set<String> = [
        "about", "agent", "agent-host", "ah", "automations", "bedrock", "clone", "cloud",
        "completions", "dashboard", "doctor", "du", "disk-usage", "env", "export",
        "generate-rule", "rule", "help", "inspect", "leader", "login", "logout", "mcp", "memory",
        "models", "persist", "plugin", "sessions", "setup", "team", "trace", "update", "usage",
        "version", "v", "whoami", "worker", "worktree", "wrap",
    ]

    /// The options of `grok` 2.0.13 that always take the next argument.
    static let grokValuedOptions: Set<String> = [
        "--add-dir", "--agent", "--agents", "--allow", "--allowedTools", "--allowed-tools",
        "--cwd", "--debug-file", "--deny", "--disallowedTools", "--disallowed-tools",
        "--json-schema", "--leader-socket", "-m", "--model", "--max-turns", "--output-format",
        "--permission-mode", "--prompt-file", "--prompt-json", "--reasoning-effort", "--effort",
        "--rules", "-s", "--session-id", "--sandbox", "--system-prompt", "--system-prompt-file",
        "--system-prompt-override", "--tools", "--worktree-ref", "--ref",
    ]

    /// The options of `grok` 2.0.13 whose value is optional: the next word is
    /// their value unless it starts with `-`.
    static let grokOptionalValueOptions: Set<String> = ["-r", "--resume", "-w", "--worktree"]

    /// The options that make `grok` run one headless turn or print and exit.
    static let grokHeadlessOptions: Set<String> = [
        "-p", "--single", "--prompt-file", "--prompt-json", "-v", "--version",
    ]

    /// `false` for a headless start, a version or help request, and a
    /// subcommand; `true` for the interactive screen, with or without a
    /// prompt.
    static func grokShouldAttach(_ arguments: [String]) -> Bool {
        if arguments.contains(where: { argument in
            grokHeadlessOptions.contains(argument)
                || grokHeadlessOptions.contains {
                    argument.hasPrefix($0 + "=") && $0.hasPrefix("--")
                }
        }) {
            return false
        }
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            if argument == "--" { return true }
            if grokValuedOptions.contains(argument) {
                index += 2
                continue
            }
            if grokOptionalValueOptions.contains(argument) {
                let next = index + 1
                index += next < arguments.endIndex && !arguments[next].hasPrefix("-") ? 2 : 1
                continue
            }
            if argument.hasPrefix("-") {
                index += 1
                continue
            }
            return !grokSubcommands.contains(argument)
        }
        return true
    }

    /// Options that take the next argument as their value. `agy` has its own
    /// table: its `-c` is "continue" and takes no value, and its `-p` is print.
    private static func valuedOptions(provider: String) -> Set<String> {
        if provider == "agy" {
            return [
                "--model", "--effort", "--mode", "--agent", "--add-dir", "--conversation", "-r",
                "--resume", "--settings", "--project", "--log-file", "--output-format",
                "--input-format", "--json-schema", "--print-timeout", "-i", "--prompt-interactive",
            ]
        }
        return [
            "--model", "-m", "--profile", "-p", "--config", "-c",
            "--cd", "-C", "--add-dir", "--permission-mode", "--mcp-config", "--system-prompt",
            "--append-system-prompt", "--allowedTools", "--disallowedTools",
            "-a", "--ask-for-approval", "-s", "--sandbox", "--enable", "--disable", "-i", "--image",
        ]
    }

    private static func firstPositionalArgument(_ arguments: [String], provider: String)
        -> String?
    {
        let valuedOptions = valuedOptions(provider: provider)
        var skipValue = false
        for argument in arguments {
            if skipValue {
                skipValue = false
                continue
            }
            if argument == "--" { return nil }
            if valuedOptions.contains(argument) {
                skipValue = true
                continue
            }
            if argument.hasPrefix("-") { continue }
            return argument
        }
        return nil
    }

    private static func resolve(provider: String, environment: [String: String]) throws -> String {
        let wrapper = environment["RAFU_CANVAS_WRAPPER_DIR"].map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL
        }
        for entry in (environment["PATH"] ?? "/usr/bin:/bin").split(
            separator: ":", omittingEmptySubsequences: false)
        {
            let directory = URL(fileURLWithPath: entry.isEmpty ? "." : String(entry))
                .resolvingSymlinksInPath().standardizedFileURL
            guard directory != wrapper,
                !directory.lastPathComponent.hasPrefix(wrapperDirectoryPrefix)
            else { continue }
            let link = directory.appendingPathComponent(provider)
            let candidate = link.resolvingSymlinksInPath()
            guard candidate.deletingLastPathComponent() != wrapper,
                FileManager.default.isExecutableFile(atPath: candidate.path),
                !isRafuWrapper(candidate)
            else { continue }
            // `grok` is a link to a file named after its version
            // (`agent-host-2.0.13-macos-aarch64`). Rafu tells Grok Build by
            // `argv[0]`, so the start keeps the link's path, as a typed
            // `grok` does.
            return provider == "grok" ? link.path : candidate.path
        }
        throw LaunchError.executableNotFound
    }

    private static func quoted(_ value: String) throws -> String {
        // Codex parses these values as TOML. JSON's optional \/ escape is not valid TOML.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
