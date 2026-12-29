import Foundation
import Testing

@testable import RafuApp

/// The pure rules of the "agent is not connected" notice: which needs a
/// terminal can have, which are open after one read, and the words.
@Suite("Agent connect notice policy")
@MainActor
struct AgentConnectNoticePolicyTests {
    @Test(
        "Each agent's needs: setup everywhere, tools for Antigravity and Grok Build on an Ensemble")
    func candidateNeeds() {
        typealias Policy = AgentConnectNoticePolicy
        for cli in [ConductorCLIID.claudeCode, .codex] {
            #expect(
                Policy.candidateNeeds(cli: cli, isEnsemble: false, hasProfile: false) == [.setup])
            #expect(
                Policy.candidateNeeds(cli: cli, isEnsemble: true, hasProfile: false) == [.setup])
        }
        for cli in [ConductorCLIID.antigravity, .grokBuild] {
            #expect(
                Policy.candidateNeeds(cli: cli, isEnsemble: false, hasProfile: false) == [.setup])
            #expect(
                Policy.candidateNeeds(cli: cli, isEnsemble: true, hasProfile: false)
                    == [.tools, .setup])
        }
        for cli in [ConductorCLIID.openCode, .geminiCLI, .kimi, .cline] {
            #expect(Policy.candidateNeeds(cli: cli, isEnsemble: true, hasProfile: false).isEmpty)
        }
        // A profile session reads another folder: no notice.
        #expect(Policy.candidateNeeds(cli: .claudeCode, isEnsemble: true, hasProfile: true).isEmpty)
    }

    @Test("The pieces of each need follow the agent's setup target")
    func needPieces() {
        #expect(AgentConnectNeed.setup.pieces(for: .claudeCode) == [.activity, .skills])
        #expect(AgentConnectNeed.setup.pieces(for: .grokBuild) == [.activity])
        #expect(AgentConnectNeed.setup.pieces(for: .antigravity) == [.activity, .skills])
        #expect(AgentConnectNeed.tools.pieces(for: .antigravity) == [.tools])
        #expect(AgentConnectNeed.tools.pieces(for: .claudeCode).isEmpty)
    }

    @Test("The switch and the shown keys stop the gate")
    func gate() {
        let needs = AgentConnectNoticePolicy.unshownNeeds(
            cli: .antigravity, isEnsemble: true, hasProfile: false,
            shown: ["antigravity.setup"], enabled: true)
        // The hooks notice in a plain terminal does not hide the tools notice.
        #expect(needs == [.tools])
        #expect(
            AgentConnectNoticePolicy.unshownNeeds(
                cli: .claudeCode, isEnsemble: false, hasProfile: false, shown: [], enabled: false
            ).isEmpty)
    }

    @Test("Keys round-trip and refuse unknown words")
    func keys() {
        let key = AgentConnectNoticeKey(cli: .antigravity, need: .tools)
        #expect(key.rawValue == "antigravity.tools")
        #expect(AgentConnectNoticeKey(rawValue: "antigravity.tools") == key)
        #expect(AgentConnectNoticeKey(rawValue: "antigravity") == nil)
        #expect(AgentConnectNoticeKey(rawValue: "nobody.tools") == nil)
        #expect(AgentConnectNoticeKey(rawValue: "codex.tools.x") == nil)
    }

    @Test("An unknown or unreadable piece gives no notice")
    func unknownGivesNothing() {
        #expect(
            AgentConnectNoticePolicy.decide(cli: .claudeCode, needs: [.setup], states: [:]) == nil)
        #expect(
            AgentConnectNoticePolicy.decide(
                cli: .claudeCode, needs: [.setup], states: [.activity: .checking]) == nil)
        #expect(
            AgentConnectNoticePolicy.decide(
                cli: .claudeCode, needs: [.setup],
                states: [.activity: .inPlace, .skills: .inPlace]) == nil)
    }

    @Test("Two needs make one notice, tools first")
    func twoNeedsOneNotice() throws {
        let notice = try #require(
            AgentConnectNoticePolicy.decide(
                cli: .antigravity, needs: [.tools, .setup],
                states: [.tools: .missing, .activity: .missing, .skills: .inPlace]))
        #expect(notice.needs == [.tools, .setup])
        #expect(notice.keys.map(\.rawValue) == ["antigravity.tools", "antigravity.setup"])
        #expect(
            notice.text
                == "Antigravity is not connected to Rafu: no Ensemble tools, no activity state.")
        #expect(notice.actionTitle == "Connect…")
        #expect(
            notice.connectedText
                == "Connected. Start Antigravity again in this terminal to use Rafu's tools.")
    }

    @Test("The words of each case")
    func words() throws {
        func text(
            _ cli: ConductorCLIID, _ needs: [AgentConnectNeed],
            _ states: [AgentSetupPiece: AgentSetupPieceState]
        ) throws -> AgentConnectNotice {
            try #require(AgentConnectNoticePolicy.decide(cli: cli, needs: needs, states: states))
        }
        #expect(
            try text(.antigravity, [.tools], [.tools: .missing]).text
                == "Antigravity has no Rafu tools here. It cannot use this Ensemble or its links until you connect them."
        )
        let stale = try text(.antigravity, [.tools], [.tools: .outdated])
        #expect(
            stale.text
                == "Rafu's entry in Antigravity's tool file points at another copy of the app. Update it to use this Ensemble."
        )
        #expect(stale.actionTitle == "Update…")
        let hooks = try text(.claudeCode, [.setup], [.activity: .missing, .skills: .inPlace])
        #expect(
            hooks.text
                == "Rafu cannot show Claude Code activity. Connect it to see Working, Needs you and Done."
        )
        #expect(
            hooks.connectedText == "Connected. Start a new Claude Code session to see activity.")
        #expect(
            try text(.codex, [.setup], [.activity: .missing, .skills: .missing]).text
                == "Rafu cannot show Codex activity, and Codex has no Rafu skills. Connect it to see Working, Needs you and Done."
        )
        let skills = try text(.codex, [.setup], [.activity: .inPlace, .skills: .missing])
        #expect(skills.text == "Codex has no Rafu skills. Connect it to install them.")
        #expect(skills.connectedText == "Connected. Rafu's skills are installed.")
        let older = try text(.codex, [.setup], [.activity: .inPlace, .skills: .outdated])
        #expect(older.text == "Codex has Rafu skills from an older Rafu. Update them.")
        #expect(older.actionTitle == "Update…")
        #expect(hooks.accessibilityLabel == "Setup notice, Claude Code")
        // Antigravity hooks of an older Rafu (no message note on Stop).
        let olderHooks = try text(
            .antigravity, [.setup], [.activity: .outdated, .skills: .inPlace])
        #expect(
            olderHooks.text
                == "Antigravity has Rafu hooks from an older Rafu. Update them, so Rafu can tell Antigravity when Ensemble messages wait."
        )
        #expect(olderHooks.actionTitle == "Update…")
    }

    @Test("No notice word names the internal board or agent prefixes")
    func noInternalNames() {
        var strings: [String] = [
            SettingsRowID.setupNotices.title, SettingsRowID.setupNotices.info.details ?? "",
            AgentsSettingsPresentation.setupNotices(true),
            AgentsSettingsPresentation.setupNotices(false),
            CanvasLinkDisconnectReason.toolsNotConnected.message,
            CanvasAgentActions.antigravityToolsWarningText,
        ]
        let cases: [(ConductorCLIID, [AgentConnectNeed], [AgentSetupPiece: AgentSetupPieceState])] =
            [
                (.antigravity, [.tools], [.tools: .missing]),
                (.antigravity, [.tools], [.tools: .outdated]),
                (.antigravity, [.tools, .setup], [.tools: .missing, .activity: .missing]),
                (.claudeCode, [.setup], [.activity: .missing]),
                (.codex, [.setup], [.skills: .missing]),
                (.codex, [.setup], [.skills: .outdated]),
            ]
        for (cli, needs, states) in cases {
            if let notice = AgentConnectNoticePolicy.decide(cli: cli, needs: needs, states: states)
            {
                strings += [notice.text, notice.connectedText, notice.accessibilityLabel]
            }
        }
        for string in strings {
            #expect(!string.contains("Canvas"))
            #expect(!string.contains("Conductor"))
        }
    }
}
