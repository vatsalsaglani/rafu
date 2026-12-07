import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Agents pane rows")
struct AgentsPanelModelTests {
    private static func option(
        _ id: ConductorCLIID, _ availability: AgentTerminalAvailability
    ) -> AgentTerminalOption {
        AgentTerminalOption(
            id: id, displayName: id.displayName, icon: ConductorCLIIcons.icon(for: id),
            availability: availability, curatedModels: [], defaultModel: nil,
            launchVerificationNote: nil)
    }

    private static let ready = AgentTerminalAvailability.ready(URL(fileURLWithPath: "/bin/claude"))

    @Test("While the check runs, every agent of the roster shows Checking")
    func probingRows() {
        let rows = AgentsPanelModel.agentRows(options: nil, profileCounts: [:], setupStates: [:])
        #expect(rows.map(\.id) == ConductorCLIID.allCases)
        #expect(rows.allSatisfy { $0.launcher.stateLabel == "Checking…" })
        #expect(rows.allSatisfy { !$0.hasChildren && $0.primaryAction == .none })
        #expect(
            AgentsPanelModel.contextLine(rows: rows, isChecking: true)
                == "Checking \(ConductorCLIID.allCases.count) agents…")
        #expect(!AgentsPanelModel.foundNoAgent(rows: rows, isChecking: true))
    }

    @Test("A row has a word for each state, profiles, and the setup need")
    func resolvedRows() {
        let rows = AgentsPanelModel.agentRows(
            options: [
                Self.option(.claudeCode, Self.ready),
                Self.option(.codex, .notAuthenticated("Run codex login.")),
                Self.option(.kimi, .notInstalled),
            ],
            profileCounts: [.claude: 2, .codex: 1],
            setupStates: [.claudeCode: .notConnected, .codex: .connected])
        let claude = rows[0]
        #expect(claude.launcher.stateLabel == "Ready")
        #expect(claude.profileKind == .claude)
        #expect(claude.hasChildren)
        #expect(claude.needsSetup)
        #expect(claude.primaryAction == .startInTerminal)
        #expect(claude.accessibilityLabel == "Claude Code, ready, 2 profiles, setup not connected")
        #expect(claude.tooltip.contains("Setup: not connected"))

        let codex = rows[1]
        #expect(codex.launcher.stateLabel == "Not signed in")
        #expect(codex.isInstalled)
        #expect(!codex.needsSetup)
        #expect(codex.primaryAction == .none)
        #expect(codex.accessibilityLabel.hasSuffix("1 profile"))

        let kimi = rows[2]
        #expect(kimi.launcher.stateLabel == "Not installed")
        #expect(!kimi.hasChildren)
        #expect(kimi.profileKind == nil)
        #expect(kimi.tooltip == "Kimi CLI is not installed on this Mac.")

        #expect(AgentsPanelModel.contextLine(rows: rows, isChecking: false) == "1 ready")
    }

    @Test("With no agent CLI the pane shows its empty state")
    func noAgents() {
        let rows = AgentsPanelModel.agentRows(
            options: ConductorCLIID.allCases.map { Self.option($0, .notInstalled) },
            profileCounts: [:], setupStates: [:])
        #expect(AgentsPanelModel.foundNoAgent(rows: rows, isChecking: false))
        #expect(AgentsPanelModel.contextLine(rows: rows, isChecking: false) == "No agent CLI found")
    }

    @Test("Start needs a folder; Start on Ensemble needs an Ensemble")
    func disabledReasons() {
        let rows = AgentsPanelModel.agentRows(
            options: [Self.option(.claudeCode, Self.ready)], profileCounts: [:], setupStates: [:])
        let row = rows[0]
        #expect(
            AgentsPanelModel.startDisabledReason(row: row, hasFolder: false)
                == "Open a folder first")
        #expect(AgentsPanelModel.startDisabledReason(row: row, hasFolder: true) == nil)
        #expect(
            AgentsPanelModel.ensembleDisabledReason(row: row, hasEnsemble: false)
                == "Open an Ensemble first")
        #expect(AgentsPanelModel.ensembleDisabledReason(row: row, hasEnsemble: true) == nil)
    }

    @Test("Start follows the place: the Ensemble when a board is selected, else a terminal")
    func primaryStartTarget() {
        let rows = AgentsPanelModel.agentRows(
            options: [
                Self.option(.claudeCode, Self.ready),
                Self.option(.kimi, Self.ready),
                Self.option(.codex, .notAuthenticated("Run codex login.")),
            ],
            profileCounts: [:], setupStates: [:])
        let claude = rows[0]
        let kimi = rows.first { $0.id == .kimi }!
        let codex = rows.first { $0.id == .codex }!
        typealias Model = AgentsPanelModel
        #expect(Model.primaryStart(row: claude, hasFolder: true, hasEnsemble: true) == .ensemble)
        #expect(Model.primaryStart(row: claude, hasFolder: false, hasEnsemble: true) == .ensemble)
        #expect(Model.primaryStart(row: claude, hasFolder: true, hasEnsemble: false) == .terminal)
        #expect(Model.primaryStart(row: claude, hasFolder: false, hasEnsemble: false) == nil)
        // An agent with no profiles starts on the Ensemble the same way.
        #expect(Model.primaryStart(row: kimi, hasFolder: true, hasEnsemble: true) == .ensemble)
        #expect(Model.primaryStart(row: codex, hasFolder: true, hasEnsemble: true) == nil)
        #expect(
            Model.startHelp(row: claude, hasFolder: true, hasEnsemble: true)
                .hasPrefix("Start Claude Code on this Ensemble."))
        #expect(
            Model.startHelp(row: claude, hasFolder: true, hasEnsemble: false)
                .hasPrefix("Start Claude Code in a new terminal."))
        #expect(
            Model.startHelp(row: claude, hasFolder: false, hasEnsemble: false)
                == "Start: Open a folder first")
    }

    @Test("Every launchable agent with no accounts starts on the Ensemble like Claude Code")
    func rosterAgentEnsembleStart() {
        let rows = AgentsPanelModel.agentRows(
            options: [
                Self.option(.antigravity, Self.ready),
                Self.option(.openCode, .notInstalled),
            ],
            profileCounts: [:], setupStates: [:])
        let agy = rows.first { $0.id == .antigravity }!
        let openCode = rows.first { $0.id == .openCode }!
        typealias Model = AgentsPanelModel
        #expect(agy.profileKind == nil)
        #expect(Model.primaryStart(row: agy, hasFolder: true, hasEnsemble: true) == .ensemble)
        #expect(Model.primaryStart(row: agy, hasFolder: false, hasEnsemble: true) == .ensemble)
        #expect(Model.primaryStart(row: agy, hasFolder: true, hasEnsemble: false) == .terminal)
        #expect(Model.ensembleDisabledReason(row: agy, hasEnsemble: true) == nil)
        #expect(
            Model.ensembleDisabledReason(row: agy, hasEnsemble: false) == "Open an Ensemble first")
        #expect(
            Model.startHelp(row: agy, hasFolder: true, hasEnsemble: true)
                == "Start Antigravity on this Ensemble. Use the arrow for other ways to start.")
        // An agent that cannot start gives its status text as the reason.
        #expect(
            Model.ensembleDisabledReason(row: openCode, hasEnsemble: true)
                == openCode.launcher.statusText)
        #expect(Model.primaryStart(row: openCode, hasFolder: true, hasEnsemble: true) == nil)
    }

    @Test("A profile starts on the Ensemble unless no board, the agent, or a sign-in stops it")
    func profileReasonAndReturn() {
        let rows = AgentsPanelModel.agentRows(
            options: [Self.option(.claudeCode, Self.ready)], profileCounts: [:], setupStates: [:])
        let claude = rows[0]
        typealias Model = AgentsPanelModel
        #expect(Model.profileEnsembleReason(agent: claude, hasEnsemble: true, status: nil) == nil)
        #expect(
            Model.profileEnsembleReason(agent: claude, hasEnsemble: true, status: .couldNotCheck)
                == nil)
        #expect(
            Model.profileEnsembleReason(agent: claude, hasEnsemble: true, status: .signedOut)
                == "Sign in first")
        #expect(
            Model.profileEnsembleReason(agent: claude, hasEnsemble: true, status: .expired)
                == "Sign in first")
        #expect(
            Model.profileEnsembleReason(agent: claude, hasEnsemble: false, status: .signedIn)
                == "Open an Ensemble first")
        // Return: start when it can, else the row's Check or Sign In….
        #expect(Model.profileReturn(ensembleReason: nil) == .startOnEnsemble)
        #expect(Model.profileReturn(ensembleReason: "Sign in first") == .rowAction)
        #expect(Model.profileReturn(ensembleReason: "Open an Ensemble first") == .rowAction)
    }

    @Test("Running rows say Needs you, Working or Running, never Idle, at most six")
    func runningRows() {
        let inputs = (0..<8).map { index in
            AgentsPanelModel.RunningInput(
                sessionID: UUID(), title: "Session \(index)", cli: .claudeCode,
                needsAttention: index == 0, isProducingOutput: index == 1)
        }
        let result = AgentsPanelModel.runningRows(inputs)
        #expect(result.rows.count == AgentsPanelModel.runningLimit)
        #expect(result.more == 2)
        #expect(result.rows[0].stateWord == "Needs you")
        #expect(result.rows[1].stateWord == "Working")
        #expect(result.rows[2].stateWord == "Running")
        #expect(result.rows.allSatisfy { $0.stateWord != "Idle" })
        #expect(result.rows[2].accessibilityLabel == "Session 2, Claude Code, Running")
    }

    @Test("A session with a profile says Running, never Working, and says its limit")
    func profileRunningRow() {
        let input = AgentsPanelModel.RunningInput(
            sessionID: UUID(), title: "Claude Code · Personal", cli: .claudeCode,
            needsAttention: false, isProducingOutput: true, profileName: "Personal")
        let row = AgentsPanelModel.runningRows([input]).rows[0]
        #expect(row.stateWord == "Running")
        #expect(row.limit == "Activity and Up next use your default account.")
        #expect(
            row.accessibilityLabel
                == "Claude Code · Personal, Claude Code, Running. Activity and Up next use your default account."
        )
        #expect(AgentsPanelModel.runningHelp(row).contains(AgentsPanelModel.profileActivityLimit))
    }

    @Test("A profile starts in a terminal only when signed in and its folder is there")
    func profileStartReasons() {
        let row = AgentsPanelModel.agentRows(
            options: [Self.option(.claudeCode, Self.ready)], profileCounts: [:], setupStates: [:]
        )[0]
        #expect(
            AgentsPanelModel.profileStartDisabledReason(
                row: row, hasFolder: true, status: .signedIn) == nil)
        #expect(
            AgentsPanelModel.profileStartDisabledReason(row: row, hasFolder: true, status: nil)
                == nil)
        #expect(
            AgentsPanelModel.profileStartDisabledReason(
                row: row, hasFolder: true, status: .signedOut) == "Sign in first")
        #expect(
            AgentsPanelModel.profileStartDisabledReason(
                row: row, hasFolder: true, status: .expired) == "Sign in first")
        #expect(
            AgentsPanelModel.profileStartDisabledReason(
                row: row, hasFolder: true, status: .folderMissing) == "Folder is missing")
        #expect(
            AgentsPanelModel.profileStartDisabledReason(
                row: row, hasFolder: false, status: .signedIn) == "Open a folder first")
    }

    @Test("The open groups of a window round-trip through scene storage")
    func expansionStorage() {
        let ids: Set<String> = [
            AgentsPanelModel.agentExpansionID(.codex), AgentsPanelModel.setupExpansionID(.codex),
        ]
        #expect(AgentsPanelModel.expandedIDs(fromStored: AgentsPanelModel.stored(ids)) == ids)
        #expect(AgentsPanelModel.expandedIDs(fromStored: "").isEmpty)
    }

    @Test("Each list tag round-trips")
    @MainActor
    func selectionTags() {
        let values: [AgentsPanelSelection] = [
            .agent(.antigravity), .profile("profile-1"), .newProfile(.codex), .setup(.claudeCode),
            .running(UUID()), .found, .foundItem("folder..claude-work"),
        ]
        for value in values {
            #expect(AgentsPanelSelection(tag: value.tag) == value)
        }
        #expect(AgentsPanelSelection(tag: "agent:nothing") == nil)
    }
}
