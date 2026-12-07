import Foundation
import RafuCore

/// Pure rows of the Agents pane: no SwiftUI, so each state word, glyph,
/// primary action and accessibility label is testable.
nonisolated enum AgentsPanelModel {
    /// The most Running rows the pane shows before "Show All in Terminals".
    static let runningLimit = 6

    /// Why Start is disabled with no folder open.
    static let noFolderReason = "Open a folder first"
    /// Why Start on Ensemble is disabled with no Ensemble tab selected.
    static let noEnsembleReason = "Open an Ensemble first"
    /// Why a profile cannot start while its last check says signed out.
    static let signInFirstReason = "Sign in first"
    /// Why a profile cannot start while its folder is missing.
    static let folderMissingReason = "Folder is missing"
    /// The limit of an Agent Terminal that runs with a profile: the agent
    /// hooks are in the default account's folder only, so Rafu does not know
    /// the activity of that session.
    static let profileActivityLimit = "Activity and Up next use your default account."

    /// What Return and the row's main button do.
    enum PrimaryAction: Equatable, Sendable {
        case startInTerminal
        case none
    }

    /// One agent of the roster.
    struct AgentRow: Identifiable, Equatable, Sendable {
        let launcher: AgentLauncherRow
        /// Claude Code and Codex have account profiles.
        let profileKind: AgentProfileKind?
        let profileCount: Int
        /// `nil`: the agent has nothing to connect.
        let setupState: AgentSetupState?

        var id: ConductorCLIID { launcher.id }

        /// Known to be installed (ready or not signed in). While the check
        /// runs the answer is not known yet.
        var isInstalled: Bool {
            switch launcher.state {
            case .probing: false
            case .ready: true
            case .unavailable: !launcher.isNotInstalled
            }
        }

        /// An installed agent has children: Default and its profiles (Claude
        /// Code and Codex), New Profile…, and Setup.
        var hasChildren: Bool { isInstalled }

        /// The second small glyph on the row: setup is not complete.
        var needsSetup: Bool { isInstalled && setupState?.isOpenNeed == true }

        var primaryAction: PrimaryAction {
            launcher.isLaunchable ? .startInTerminal : .none
        }

        /// "Claude Code, ready, 2 profiles, setup not connected".
        var accessibilityLabel: String {
            var parts = [launcher.accessibilityLabel]
            if profileKind != nil, isInstalled {
                parts.append(profileCount == 1 ? "1 profile" : "\(profileCount) profiles")
            }
            if needsSetup { parts.append("setup not connected") }
            return parts.joined(separator: ", ")
        }

        /// The row help: the launcher reason, then the setup need.
        var tooltip: String {
            var text: String
            switch launcher.state {
            case .unavailable where launcher.isNotInstalled:
                text = "\(launcher.displayName) is not installed on this Mac."
            default:
                text = launcher.tooltip
            }
            if needsSetup { text += "\nSetup: not connected" }
            return text
        }
    }

    /// One agent session that runs in this window.
    struct RunningInput: Equatable, Sendable {
        let sessionID: UUID
        let title: String
        let cli: ConductorCLIID
        let needsAttention: Bool
        let isProducingOutput: Bool
        /// The profile of an Agent Terminal started with one.
        var profileName: String? = nil
    }

    struct RunningRow: Identifiable, Equatable, Sendable {
        let sessionID: UUID
        let title: String
        let cli: ConductorCLIID
        let detail: String
        let stateWord: String
        let symbol: String
        /// `profileActivityLimit` for a session with a profile; else `nil`.
        var limit: String? = nil

        var id: UUID { sessionID }

        var accessibilityLabel: String {
            (["\(title), \(detail), \(stateWord)"] + [limit].compactMap { $0 })
                .joined(separator: ". ")
        }
    }

    /// The roster rows, in registry order. `options == nil` while the check
    /// runs: every agent shows "Checking…", never an empty list.
    static func agentRows(
        options: [AgentTerminalOption]?,
        profileCounts: [AgentProfileKind: Int],
        setupStates: [ConductorCLIID: AgentSetupState]
    ) -> [AgentRow] {
        let launchers =
            options.map { AgentLauncherModel.rows(options: $0) }
            ?? AgentLauncherModel.probingRows()
        return launchers.map { launcher in
            let kind = profileKind(for: launcher.id)
            return AgentRow(
                launcher: launcher, profileKind: kind,
                profileCount: kind.map { profileCounts[$0] ?? 0 } ?? 0,
                setupState: setupStates[launcher.id])
        }
    }

    /// The profile kind of an agent: Claude Code and Codex have profiles.
    static func profileKind(for cli: ConductorCLIID) -> AgentProfileKind? {
        switch cli {
        case .claudeCode: .claude
        case .codex: .codex
        case .openCode, .cline, .kimi, .geminiCLI, .grokBuild, .antigravity: nil
        }
    }

    /// The header context text: "Checking 8 agents…", "3 ready", or
    /// "No agent CLI found".
    static func contextLine(rows: [AgentRow], isChecking: Bool) -> String {
        if isChecking { return AgentLauncherModel.checkingLine(agentCount: rows.count) }
        let ready = rows.count { $0.launcher.isLaunchable }
        return ready == 0 ? "No agent CLI found" : "\(ready) ready"
    }

    /// True when the check ended and found no agent CLI at all: the pane
    /// shows "No Agents Found".
    static func foundNoAgent(rows: [AgentRow], isChecking: Bool) -> Bool {
        !isChecking && !rows.isEmpty && rows.allSatisfy { $0.launcher.isNotInstalled }
    }

    /// Running rows, at most `runningLimit`, and how many more there are. A
    /// session whose state Rafu cannot know says "Running", never "Idle". A
    /// session with a profile has no activity state ("Working"), because its
    /// agent hooks are not in that account: it says "Running" or "Needs you"
    /// and its row carries `profileActivityLimit`.
    static func runningRows(_ inputs: [RunningInput], limit: Int = runningLimit)
        -> (rows: [RunningRow], more: Int)
    {
        let rows = inputs.map { input in
            let (word, symbol) =
                if input.needsAttention {
                    ("Needs you", "bell.badge")
                } else if input.isProducingOutput, input.profileName == nil {
                    ("Working", "ellipsis.circle")
                } else {
                    ("Running", "play.circle")
                }
            return RunningRow(
                sessionID: input.sessionID, title: input.title, cli: input.cli,
                detail: input.cli.displayName, stateWord: word, symbol: symbol,
                limit: input.profileName == nil ? nil : profileActivityLimit)
        }
        return (Array(rows.prefix(limit)), max(0, rows.count - limit))
    }

    /// The reason Start in Terminal cannot run now, or `nil`.
    static func startDisabledReason(row: AgentRow, hasFolder: Bool) -> String? {
        guard row.launcher.isLaunchable else { return row.launcher.statusText }
        return hasFolder ? nil : noFolderReason
    }

    /// The help of a Running row; a session with a profile also says its limit.
    static func runningHelp(_ row: RunningRow) -> String {
        let limit = row.limit.map { " \($0)" } ?? ""
        return "\(row.title): \(row.stateWord).\(limit) Return or a double-click shows it."
    }

    /// The reason Start in Terminal cannot run now for one account row of
    /// Claude Code or Codex (Default or a profile), or `nil`. A profile whose
    /// last check says signed out, expired or folder missing cannot start.
    static func profileStartDisabledReason(
        row: AgentRow, hasFolder: Bool, status: AgentProfileStatus.State?
    ) -> String? {
        if let reason = startDisabledReason(row: row, hasFolder: hasFolder) { return reason }
        switch status {
        case .signedOut, .expired: return signInFirstReason
        case .folderMissing: return folderMissingReason
        default: return nil
        }
    }

    /// The reason Start on Ensemble cannot run now, or `nil`. Every
    /// launchable agent of the roster starts on an Ensemble from the pane.
    static func ensembleDisabledReason(row: AgentRow, hasEnsemble: Bool) -> String? {
        guard row.launcher.isLaunchable else { return row.launcher.statusText }
        return hasEnsemble ? nil : noEnsembleReason
    }

    /// Where the agent row's Start button (and Return) starts the agent.
    enum StartTarget: Equatable, Sendable {
        case ensemble
        case terminal
    }

    /// The Start button follows the place, for every agent: on an Ensemble
    /// when a board is the selected tab and the agent can start, else in a
    /// new terminal. `nil`: neither can start now.
    static func primaryStart(row: AgentRow, hasFolder: Bool, hasEnsemble: Bool) -> StartTarget? {
        if ensembleDisabledReason(row: row, hasEnsemble: hasEnsemble) == nil { return .ensemble }
        return startDisabledReason(row: row, hasFolder: hasFolder) == nil ? .terminal : nil
    }

    /// The help of the agent row's Start button: it names the target.
    static func startHelp(row: AgentRow, hasFolder: Bool, hasEnsemble: Bool) -> String {
        let name = row.launcher.displayName
        switch primaryStart(row: row, hasFolder: hasFolder, hasEnsemble: hasEnsemble) {
        case .ensemble:
            return "Start \(name) on this Ensemble. Use the arrow for other ways to start."
        case .terminal:
            return "Start \(name) in a new terminal. Use the arrow for other ways to start."
        case nil:
            return "Start: \(startDisabledReason(row: row, hasFolder: hasFolder) ?? noFolderReason)"
        }
    }

    /// Why a profile row (Default or a profile) cannot start on an Ensemble
    /// now, or `nil`. A known signed-out or expired status says "Sign in
    /// first"; an unknown status allows a start.
    static func profileEnsembleReason(
        agent: AgentRow, hasEnsemble: Bool, status: AgentProfileStatus.State?
    ) -> String? {
        if let reason = ensembleDisabledReason(row: agent, hasEnsemble: hasEnsemble) {
            return reason
        }
        if status == .signedOut || status == .expired { return signInFirstReason }
        return nil
    }

    /// What Return does on a profile row: Start on Ensemble when it can,
    /// else the row's Check or Sign In….
    enum ProfileReturn: Equatable, Sendable {
        case startOnEnsemble
        case rowAction
    }

    static func profileReturn(ensembleReason: String?) -> ProfileReturn {
        ensembleReason == nil ? .startOnEnsemble : .rowAction
    }

    // MARK: - Expansion (per window, `@SceneStorage`)

    /// Stored as a comma list of ids, so a window keeps its own choice.
    static func expandedIDs(fromStored stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    static func stored(_ ids: Set<String>) -> String {
        ids.sorted().joined(separator: ",")
    }

    static func agentExpansionID(_ cli: ConductorCLIID) -> String { "agent.\(cli.rawValue)" }
    static func setupExpansionID(_ cli: ConductorCLIID) -> String { "setup.\(cli.rawValue)" }
    static let foundExpansionID = "found"
}
