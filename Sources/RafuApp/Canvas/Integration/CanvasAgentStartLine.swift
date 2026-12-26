import Foundation
import RafuCore

/// The one source of the shell line that starts a roster agent in an
/// Ensemble terminal node: the Agents pane (Start on Ensemble, the row drag),
/// the board's Add palette, the menu bar, the command palette, and
/// `terminal_create`.
///
/// The line types the BARE command name (`CanvasAgentLaunch.executables`),
/// never the roster's absolute `executableURL`: each Ensemble terminal puts a
/// private wrapper folder at the front of `PATH` (for `claude`, `codex`,
/// `agy` and `grok`), and an absolute path would go around it, so the agent would start
/// without Rafu's tools. After the command name come the roster's own
/// interactive arguments (`AgentTerminalLaunchShape.interactiveArguments`,
/// for example Cline's `--tui`).
///
/// A new roster entry needs only data: its name here (the exhaustive
/// `switch` does not compile until it has one), its executable in
/// `CanvasAgentLaunch.executables`, and its launch shape.
nonisolated enum CanvasAgentStartLine {
    /// The agent name `CanvasAgentLaunch` knows for each roster entry.
    static func agentName(_ cli: ConductorCLIID) -> String {
        switch cli {
        case .claudeCode: "claude"
        case .codex: "codex"
        case .openCode: "opencode"
        case .cline: "cline"
        case .kimi: "kimi"
        case .geminiCLI: "gemini"
        case .grokBuild: "grok"
        case .antigravity: "agy"
        }
    }

    /// The roster entry whose executable is the executable of `agent` (an
    /// agent name of `CanvasAgentLaunch`: `agy`
    /// and `antigravity`), or `nil`.
    static func cli(forAgent agent: String) -> ConductorCLIID? {
        guard let executable = CanvasAgentLaunch.executable(for: agent) else { return nil }
        return ConductorCLIID.allCases.first {
            CanvasAgentLaunch.executable(for: agentName($0)) == executable
        }
    }

    /// `CanvasAgentLaunch.argv` with the roster's interactive arguments put
    /// right after the command name: `cline --tui`. `terminal_create` and
    /// the user's starts both use it, so every path types the same line.
    static func argv(
        agent: String, prompt: String?, model: String? = nil, effort: String? = nil,
        speed: CodexSpeed? = nil, fullAccess: Bool = false
    ) -> [String]? {
        guard
            var argv = CanvasAgentLaunch.argv(
                agent: agent, prompt: prompt, model: model, effort: effort,
                speed: speed, fullAccess: fullAccess)
        else { return nil }
        if let cli = cli(forAgent: agent) {
            argv.insert(
                contentsOf: AgentTerminalLaunchShape.forCLI(cli).interactiveArguments, at: 1)
        }
        return argv
    }

    /// The argument vector of a plain start: no task, no model.
    static func argv(_ cli: ConductorCLIID) -> [String]? {
        argv(agent: agentName(cli), prompt: nil)
    }

    /// The shell line of a plain start: `claude`, `agy`, `cline --tui`.
    static func line(_ cli: ConductorCLIID) -> String? {
        argv(cli).flatMap(CanvasAgentShell.commandLine)
    }

    /// True when the line starts `agy`. Typing it is the launch record for
    /// the `agy` folder-trust watch, the same as an Agent Terminal start.
    static func startsAntigravity(_ cli: ConductorCLIID) -> Bool {
        CanvasAgentLaunch.startsAntigravity(agent: agentName(cli), command: nil)
    }
}
