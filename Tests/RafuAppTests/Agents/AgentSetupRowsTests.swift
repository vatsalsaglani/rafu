import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Pure presentation of the Setup rows: each state has a word, a glyph and
/// (where it can act) a button title. Colour is never the only signal.
@Suite("Agent setup rows")
struct AgentSetupRowsTests {
    @Test("Each setup state has a distinct word and glyph, and the right button")
    @MainActor
    func states() {
        let states: [AgentSetupState] = [
            .checking, .notConnected, .needsUpdate, .connected, .receiving,
        ]
        #expect(
            states.map(AgentSetupPresentation.word)
                == ["Checking", "Not connected", "Needs update", "Connected", "Receiving activity"])
        #expect(Set(states.map(AgentSetupPresentation.symbol)).count == states.count)
        #expect(
            states.map(AgentSetupPresentation.buttonTitle)
                == [nil, "Connect…", "Update…", "Disconnect…", "Disconnect…"])
        #expect(
            states.map(AgentSetupPresentation.buttonRemoves) == [false, false, false, true, true])
        for state in states {
            let symbol = AgentSetupPresentation.symbol(state)
            #expect(
                NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                Comment(rawValue: symbol))
        }
    }

    @Test("The activity and tool entry words of the former Settings rows")
    func pieceWords() {
        let hookStates: [AgentHookSetupModel.Status] = [
            .unknown, .notConnected, .connected, .receiving,
        ]
        #expect(
            hookStates.map(AgentSetupPresentation.activityWord)
                == ["Checking", "Not connected", "Connected", "Receiving activity"])
        #expect(Set(hookStates.map(AgentSetupPresentation.activitySymbol)).count == 4)
        let toolStates: [AntigravityToolServerSetupModel.Status] = [
            .unknown, .notConnected, .connected, .stale,
        ]
        #expect(
            toolStates.map(AgentSetupPresentation.toolsWord)
                == ["Checking", "Not connected", "Connected", "Needs update"])
        #expect(Set(toolStates.map(AgentSetupPresentation.toolsSymbol)).count == 4)
        #expect(AgentSetupPresentation.pieceWord(.skills, .missing) == "Not installed")
        #expect(AgentSetupPresentation.pieceWord(.activity, .missing) == "Not connected")
        #expect(
            AgentSetupPresentation.piecesLine([(.activity, .inPlace), (.skills, .outdated)])
                == "Activity: Connected · Skills: Needs update")
    }

    @Test("Answers from Up next: a word for the switch and the hook together")
    func answers() {
        #expect(AgentSetupPresentation.answersWord(enabled: false, status: .notConnected) == "Off")
        #expect(
            AgentSetupPresentation.answersWord(enabled: true, status: .notConnected)
                == "On, not connected")
        #expect(
            AgentSetupPresentation.answersWord(enabled: true, status: .connected)
                == "On, connected")
        #expect(AgentSetupPresentation.answersNeedsActivity == "Connect Activity first.")
    }

    @Test("The Connect row names the pieces it covers")
    func connectLabels() throws {
        let claude = try #require(AgentSetupTarget.target(for: .claudeCode))
        #expect(AgentSetupPresentation.connectLabel(claude) == "Activity and Skills")
        let agy = try #require(AgentSetupTarget.target(for: .antigravity))
        #expect(AgentSetupPresentation.connectLabel(agy) == "Activity, Rafu tools and Skills")
        let grok = try #require(AgentSetupTarget.target(for: .grokBuild))
        #expect(AgentSetupPresentation.connectLabel(grok) == "Activity and Rafu tools")
    }

    @Test("The help keeps the former Settings texts and never names the internal names")
    func helpText() {
        let agy = AgentSetupPresentation.helpText(AgentSetupTarget.target(for: .antigravity))
        #expect(agy.contains("~/.gemini/config/mcp_config.json"))
        #expect(agy.contains("Prompts, tool inputs, and transcripts are discarded."))
        #expect(agy.contains(AgentSetupPresentation.antigravityAnswersHelp))
        #expect(!agy.contains(AgentSetupPresentation.answersHelp))
        #expect(
            AgentSetupPresentation.answersHelp(for: .agy)
                == AgentSetupPresentation.antigravityAnswersHelp)
        let claude = AgentSetupPresentation.helpText(AgentSetupTarget.target(for: .claudeCode))
        #expect(claude.contains(AgentSetupPresentation.answersHelp))
        #expect(claude.contains(AgentSetupPresentation.ensembleToolsHelp))
        for text in [agy, claude, AgentSetupPresentation.helpText(nil)] {
            #expect(!text.contains("Canvas"))
            #expect(!text.contains("Conductor"))
            #expect(!text.contains("Settings ▸ Agents"))
        }
        #expect(EnsembleAntigravityToolsCopy.footer.contains("No token is written"))
    }

    @Test("The first-run card line names the agent and its open pieces")
    @MainActor
    func firstRunLine() {
        #expect(
            AgentsFirstRunCard.line(.antigravity, [.activity, .tools])
                == "Antigravity · Activity, Rafu tools")
        #expect(!AgentsFirstRunCard.message.contains("Canvas"))
    }
}
