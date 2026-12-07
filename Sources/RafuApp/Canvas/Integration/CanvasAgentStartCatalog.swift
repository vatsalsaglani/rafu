import Foundation
import RafuCore

/// The agents a person can start on an Ensemble: for each ready agent kind
/// with accounts (Claude Code, Codex) its Default account, then its profiles
/// in store order; then one entry for each other ready agent of the roster
/// (Antigravity, OpenCode, Cline and the others), which has no accounts. One
/// list for the board's Add palette, the menu bar's Agent submenu and the
/// command palette. The Agents pane shows the same agents as its rows.
///
/// Pure: the caller gives the ready kinds and agents, the profiles and the
/// known statuses, so each title, order and disabled reason is testable. A
/// new roster entry needs no change here: `live()` lists each ready agent
/// that has no profile kind.
nonisolated enum CanvasAgentStartCatalog {
    /// One start choice: an agent, and for Claude Code and Codex an account.
    struct Entry: Identifiable, Equatable, Sendable {
        /// The roster agent.
        let cli: ConductorCLIID
        /// The account kind; `nil`: an agent with no accounts.
        let kind: AgentProfileKind?
        /// `nil`: the Default account, or an agent with no accounts.
        let profile: AgentProfile?
        /// Why the entry cannot start now ("Signed out"), or `nil`.
        let disabledReason: String?

        /// An account entry of Claude Code or Codex.
        init(kind: AgentProfileKind, profile: AgentProfile?, disabledReason: String?) {
            self.cli = kind.cli
            self.kind = kind
            self.profile = profile
            self.disabledReason = disabledReason
        }

        /// An agent with no accounts.
        init(cli: ConductorCLIID) {
            self.cli = cli
            self.kind = nil
            self.profile = nil
            self.disabledReason = nil
        }

        /// `agent.claude.default`, `agent.claude.<profile uuid>`, or
        /// `agent.antigravity` for an agent with no accounts.
        var id: String {
            guard let kind else { return "agent.\(cli.rawValue)" }
            return "agent.\(kind.rawValue).\(profile?.id.uuidString ?? "default")"
        }

        /// True for an account entry of Claude Code or Codex.
        var hasAccounts: Bool { kind != nil }

        /// "Claude Code", "Antigravity".
        var agentName: String { cli.displayName }

        var profileName: String { profile?.name ?? "Default" }

        /// "Claude Code · personal-test", or "Antigravity" for an agent with
        /// no accounts.
        var title: String { hasAccounts ? "\(agentName) · \(profileName)" : agentName }

        var isEnabled: Bool { disabledReason == nil }
    }

    /// Each ready kind in kind order, then Default, then its profiles in
    /// `profiles` order; then each of `readyAgents` in the given order. A
    /// profile whose last check said signed out or expired is disabled with
    /// the status word. An unknown status (not checked yet, or the check
    /// failed) allows a start.
    static func entries(
        readyKinds: Set<AgentProfileKind>, profiles: [AgentProfile],
        statuses: [String: AgentProfileStatus.State], readyAgents: [ConductorCLIID] = []
    ) -> [Entry] {
        let accounts = AgentProfileKind.allCases.filter(readyKinds.contains).flatMap { kind in
            let accounts: [AgentProfile?] = [nil] + profiles.filter { $0.kind == kind }
            return accounts.map { profile in
                Entry(
                    kind: kind, profile: profile,
                    disabledReason: disabledReason(
                        statuses[statusKey(kind: kind, profile: profile)]))
            }
        }
        let agents = readyAgents.filter { AgentsPanelModel.profileKind(for: $0) == nil }
            .map(Entry.init(cli:))
        return accounts + agents
    }

    /// The status cache key of `AgentProfileChecker.Target.id`.
    static func statusKey(kind: AgentProfileKind, profile: AgentProfile?) -> String {
        if let profile { return "profile:\(profile.id.uuidString)" }
        return "default:\(kind.rawValue)"
    }

    static func disabledReason(_ state: AgentProfileStatus.State?) -> String? {
        guard let state, state == .signedOut || state == .expired else { return nil }
        return AgentProfileStatusPresentation.word(state)
    }

    /// The entries whose agent name or profile name contains `query`
    /// (case-insensitive), in order. An empty query matches every entry. An
    /// agent with no accounts matches by its name only.
    static func matches(_ query: String, in entries: [Entry]) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return entries }
        return entries.filter {
            $0.agentName.localizedCaseInsensitiveContains(text)
                || ($0.hasAccounts && $0.profileName.localizedCaseInsensitiveContains(text))
                || $0.title.localizedCaseInsensitiveContains(text)
        }
    }
}

extension CanvasAgentStartCatalog {
    /// The live list: kinds and agents the agent check found ready, the
    /// profile store, and the Agents pane's last check results.
    @MainActor
    static func live() -> [Entry] {
        let availability = AgentAvailabilityStore.shared
        let ready = Set(
            AgentProfileKind.allCases.filter { availability.option(for: $0.cli)?.isReady == true })
        let readyAgents = ConductorCLIID.allCases.filter {
            AgentsPanelModel.profileKind(for: $0) == nil
                && availability.option(for: $0)?.isReady == true
        }
        let model = AgentProfilesModel.shared
        var statuses: [String: AgentProfileStatus.State] = [:]
        for row in model.allRows {
            if let state = model.state(of: row).status?.state { statuses[row.id] = state }
        }
        return entries(
            readyKinds: ready, profiles: CanvasAgentProfiles.current.profiles, statuses: statuses,
            readyAgents: readyAgents)
    }
}
