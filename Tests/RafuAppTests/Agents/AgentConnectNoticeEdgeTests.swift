import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The agent edge that starts a notice check, the true link reason, and
/// the `terminal_create` warning.
@Suite("Agent connect notice edge and link reason")
@MainActor
struct AgentConnectNoticeEdgeTests {
    @Test("The foreground process gives one edge for each agent start and end")
    func foregroundEdge() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        var edges: [ConductorCLIID?] = []
        controller.onAgentChange = { _, cli in edges.append(cli) }
        controller.markRunningForTesting()

        controller.noteForeground(.agent(.antigravity))
        controller.noteForeground(.agent(.antigravity))
        // A child program in front for a moment keeps the agent.
        controller.noteForeground(.other)
        controller.noteForeground(.agent(.antigravity))
        #expect(edges == [.antigravity])

        controller.noteForeground(.shell)
        #expect(edges == [.antigravity, nil])

        controller.noteForeground(.agent(.claudeCode))
        controller.processDidTerminate(exitCode: 0)
        #expect(edges == [.antigravity, nil, .claudeCode, nil])
    }

    @Test("A title alone never starts a notice check")
    func titleIsNotAnEdge() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        var edges: [ConductorCLIID?] = []
        controller.onAgentChange = { _, cli in edges.append(cli) }
        controller.markRunningForTesting()
        controller.updateTitle("claude")
        #expect(controller.resolvedAgentProvider == .claudeCode)
        #expect(controller.noticeAgentProvider == nil)
        #expect(edges.isEmpty)
    }

    @Test("Antigravity without tools reads tools_not_connected; unknown keeps the old reason")
    func linkReason() {
        let missing = CanvasLinkEndpointStatus.withToolsCheck(
            .notConnected, runsAntigravity: true, antigravityTools: .notConnected)
        #expect(missing == .toolsNotConnected)
        #expect(
            CanvasLinkEndpointStatus.withToolsCheck(
                .notConnected, runsAntigravity: true, antigravityTools: .stale)
                == .toolsNotConnected)
        #expect(
            CanvasLinkEndpointStatus.withToolsCheck(
                .notConnected, runsAntigravity: true, antigravityTools: .unknown) == .notConnected)
        #expect(
            CanvasLinkEndpointStatus.withToolsCheck(
                .notConnected, runsAntigravity: false, antigravityTools: .notConnected)
                == .notConnected)
        #expect(
            CanvasLinkEndpointStatus.withToolsCheck(
                .connected, runsAntigravity: true, antigravityTools: .notConnected) == .connected)

        let state = CanvasLinkStateMapper.resolve(
            isEnabled: true, from: .connected, to: missing, failure: nil)
        #expect(state == .disconnected(.toolsNotConnected))
        #expect(state.reasonCode == "tools_not_connected")
        #expect(
            state.reason
                == "The agent here (Antigravity or Grok Build) runs without Rafu's tools. Connect them in Agents, then start the agent again."
        )
        // A session that ended still wins: it is the more basic cause.
        #expect(
            CanvasLinkStateMapper.resolve(
                isEnabled: true, from: .missing, to: missing, failure: nil)
                == .disconnected(.sessionEnded))
        #expect(
            CanvasLinkStateMapper.resolve(
                isEnabled: true, from: .notConnected, to: .connected, failure: nil
            ).reasonCode
                == "agent_not_running")
        #expect(CanvasLinkState.live.reasonCode == nil)
        #expect(CanvasLinkState.paused.reasonCode == nil)
    }

    @Test("terminal_create warns only when the tool entry is known to be missing")
    func terminalCreateWarning() {
        let text = CanvasAgentActions.antigravityToolsWarningText
        #expect(CanvasAgentActions.antigravityToolsWarning(.notConnected) == text)
        #expect(CanvasAgentActions.antigravityToolsWarning(.stale) == text)
        #expect(CanvasAgentActions.antigravityToolsWarning(.connected) == nil)
        #expect(CanvasAgentActions.antigravityToolsWarning(.unknown) == nil)
        #expect(text.contains("Agents pane"))
    }
}
