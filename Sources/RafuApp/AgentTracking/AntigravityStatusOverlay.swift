import Foundation
import RafuCore

/// One accepted Antigravity terminal status (OSC 7501) on a terminal
/// controller. `sequence` grows by one for each accepted report, so a
/// consumer can tell a new question from the same one.
nonisolated struct AntigravityStatusSnapshot: Equatable, Sendable {
    let status: AntigravityTerminalStatus
    let sequence: Int
    let receivedAt: Date
}

/// How the terminal status of Antigravity or Grok Build changes the hook
/// session that runs in the same terminal. `agy` has no permission-request or
/// notification hook, so the terminal status is the only signal for "Needs
/// you"; for `grok` it is the fastest one. Pure.
nonisolated enum AntigravityStatusOverlay {
    /// The hook provider whose sessions a report of `app` changes.
    static func provider(of app: AntigravityTerminalStatus.App) -> AgentHookProvider {
        switch app {
        case .antigravity: .agy
        case .grok: .grok
        }
    }

    /// What a new status raises in the terminal, or `nil`: a change into a
    /// question (`blocked`, not the sign-in check) is the program's signal
    /// ("Needs you"); a change into `done` is a finished turn. The sign-in
    /// check (`blocked:kind=auth`, which `agy` sends once at each start, also
    /// when signed in, and then `idle`) raises nothing, and nor does the
    /// `idle` after it.
    static func attentionCause(
        previous: AntigravityTerminalStatus?, status: AntigravityTerminalStatus
    ) -> TerminalAttentionCause? {
        let changed = previous?.state != status.state || previous?.kind != status.kind
        guard changed else { return nil }
        if status.needsPerson { return .signal }
        if status.state == .done { return .completion }
        return nil
    }

    /// `session` as every surface should read it, given the terminal's newest
    /// status:
    ///
    /// - `blocked`, `kind=permission` → waiting for permission, with the
    ///   status message ("Approve Bash: date > b.txt");
    /// - `blocked`, any other kind but `auth` → needs input, with the message;
    /// - `working` → working;
    /// - `done` or `idle` → the hook state, but a `working` session reads
    ///   finished.
    ///
    /// The sign-in check (`kind=auth`, sent once at each start) changes
    /// nothing. Grok Build's question card (`kind=question`) reads as needs
    /// input. A status applies only to a session of the provider that sent
    /// it (`agy` for `app=antigravity`, `grok` for `app=grok`); a session of
    /// another provider is returned as is.
    ///
    /// `waiterHeld`: an `agy` message waiter (`rafu-wait-messages`) is
    /// registered in the terminal. Its background task keeps OSC 7501 at
    /// `working` while the prompt is idle (`agy` 1.5.32, 310 s), so that
    /// `working` says nothing: the hook state decides (`PreInvocation` makes
    /// the session working, `Stop` finishes it). `blocked` still applies.
    static func apply(
        _ status: AntigravityTerminalStatus?, to session: TrackedAgentSession,
        waiterHeld: Bool = false
    ) -> TrackedAgentSession {
        guard let status, session.provider == provider(of: status.app), session.state != .ended
        else {
            return session
        }
        switch status.state {
        case .blocked:
            switch status.kind {
            case .auth: return session
            case .permission:
                return session.overlaying(state: .waitingForPermission, message: status.message)
            case .question, .other, nil:
                return session.overlaying(state: .needsInput, message: status.message)
            }
        case .working:
            if waiterHeld, status.app == .antigravity { return session }
            return session.overlaying(state: .working, message: nil)
        case .done, .idle:
            guard session.state == .working else { return session }
            return session.overlaying(state: .finished, message: nil)
        }
    }
}
