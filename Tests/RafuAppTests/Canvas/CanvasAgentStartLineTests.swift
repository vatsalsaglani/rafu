import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Agent start line")
struct CanvasAgentStartLineTests {
    @Test("Each roster agent types its bare command name and its interactive arguments")
    func lines() {
        let expected: [ConductorCLIID: String] = [
            .claudeCode: "claude", .codex: "codex", .openCode: "opencode", .cline: "cline --tui",
            .kimi: "kimi", .geminiCLI: "gemini", .grokBuild: "grok", .antigravity: "agy",
        ]
        #expect(Set(expected.keys) == Set(ConductorCLIID.allCases))
        for cli in ConductorCLIID.allCases {
            #expect(CanvasAgentStartLine.line(cli) == expected[cli], "\(cli)")
        }
    }

    @Test("Claude Code and Codex keep the line of an account start")
    func profileKindLines() {
        #expect(CanvasAgentStartLine.line(.claudeCode) == AgentProfileKind.claude.rawValue)
        #expect(CanvasAgentStartLine.line(.codex) == AgentProfileKind.codex.rawValue)
    }

    @Test("Each line names its own agent, so the node gets its icon and state")
    func identity() throws {
        for cli in ConductorCLIID.allCases {
            let line = try #require(CanvasAgentStartLine.line(cli))
            let first = try #require(line.split(separator: " ").first.map(String.init))
            #expect(AgentIdentityMatcher.match(command: first) == cli, "\(cli)")
            #expect(
                CanvasAgentLaunch.executable(for: CanvasAgentStartLine.agentName(cli)) != nil,
                "\(cli)")
            #expect(CanvasAgentStartLine.cli(forAgent: CanvasAgentStartLine.agentName(cli)) == cli)
        }
    }

    @Test("Only the agy line arms the folder-trust watch")
    func startsAntigravity() {
        for cli in ConductorCLIID.allCases {
            #expect(CanvasAgentStartLine.startsAntigravity(cli) == (cli == .antigravity))
        }
    }

    @Test("terminal_create agent names map to the same roster entry and line")
    func terminalCreateAgents() {
        #expect(CanvasAgentStartLine.cli(forAgent: "grok") == .grokBuild)
        #expect(CanvasAgentStartLine.cli(forAgent: "cursor") == nil)
        #expect(CanvasAgentStartLine.cli(forAgent: "cursor-agent") == nil)
        #expect(CanvasAgentStartLine.cli(forAgent: "antigravity") == .antigravity)
        #expect(CanvasAgentStartLine.cli(forAgent: "unknown") == nil)
        #expect(CanvasAgentStartLine.argv(agent: "cline", prompt: nil) == ["cline", "--tui"])
        #expect(CanvasAgentStartLine.argv(agent: "unknown", prompt: nil) == nil)
        // A task and model flags keep their place after the interactive arguments.
        #expect(
            CanvasAgentStartLine.argv(agent: "claude", prompt: "fix it", model: "opus")
                == CanvasAgentLaunch.argv(
                    agent: "claude", prompt: "fix it", model: "opus", effort: nil))
        #expect(
            CanvasAgentStartLine.argv(agent: "antigravity", prompt: "fix it")
                == ["agy", "-i", "fix it"])
        // Cline takes no task, as before.
        #expect(CanvasAgentStartLine.argv(agent: "cline", prompt: "fix it") == nil)
    }
}
