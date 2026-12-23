import Foundation
import RafuCore

/// One program that the start form offers.
nonisolated struct ChatStartProgram: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case checking
        case ready
        /// `reason` is one or two words; `help` tells what to do.
        case blocked(reason: String, help: String)
    }

    let cli: ConductorCLIID
    /// The start choices of the catalogue: one for each account.
    let entries: [CanvasAgentStartCatalog.Entry]
    let state: State

    var id: ConductorCLIID { cli }
    var isReady: Bool { state == .ready }

    /// The word below the name of the program.
    var word: String {
        switch state {
        case .checking: "Checking…"
        case .ready: "Ready"
        case .blocked(let reason, _): reason
        }
    }

    /// The programs with sessions that the chat can read, in the order of the
    /// form.
    static let offered: [ConductorCLIID] = [.claudeCode, .codex, .antigravity, .grokBuild]

    /// `availability` is nil for a program with no result.
    static func programs(
        entries: [CanvasAgentStartCatalog.Entry], isChecking: Bool,
        availability: (ConductorCLIID) -> AgentTerminalAvailability?
    ) -> [ChatStartProgram] {
        offered.map { cli in
            let own = entries.filter { $0.cli == cli }
            return ChatStartProgram(
                cli: cli, entries: own,
                state: isChecking
                    ? .checking : state(of: cli, entries: own, availability: availability(cli)))
        }
    }

    private static func state(
        of cli: ConductorCLIID, entries: [CanvasAgentStartCatalog.Entry],
        availability: AgentTerminalAvailability?
    ) -> State {
        if entries.contains(where: \.isEnabled) { return .ready }
        if let reason = entries.first?.disabledReason {
            return .blocked(
                reason: reason, help: "Sign in to \(cli.displayName) from the Agents pane first.")
        }
        if case .notAuthenticated(let hint) = availability {
            return .blocked(
                reason: "Sign in first", help: "\(cli.displayName) is not signed in: \(hint).")
        }
        return .blocked(
            reason: "Not installed",
            help:
                "\(cli.displayName) is not installed on this Mac. Install it, then select Check again."
        )
    }
}

extension ChatStartProgram {
    @MainActor
    static func live() -> [ChatStartProgram] {
        let store = AgentAvailabilityStore.shared
        return programs(
            entries: CanvasAgentStartCatalog.live(), isChecking: store.options == nil,
            availability: { store.option(for: $0)?.availability })
    }
}
