import Foundation
import RafuCore

/// How the request table of Rafu's Codex relay changes the hook session of the
/// same terminal. Codex sends its `PermissionRequest` hook also when its own
/// reviewer decides, and then nothing waits for the person. It asks a person
/// only with a server request, and the relay sees each one. Pure.
nonisolated enum CodexRequestOverlay {
    /// `session` as every surface should read it.
    ///
    /// - `trustedSince`: from this time on, the relay gives Rafu each request
    ///   of the terminal. Nil when no live relay does (a Codex in a plain
    ///   terminal, a suspended link): the hook decides then.
    /// - `request`: the request that waits in this terminal, if any.
    ///
    /// With a request the session waits. With none, a wait of the hook reads
    /// working, unless it is not newer than `trustedSince`: Rafu can have
    /// missed that request, so a real question must stay visible.
    static func apply(
        to session: TrackedAgentSession, trustedSince: Date?, request: CanvasAgentRequest?
    ) -> TrackedAgentSession {
        guard session.provider == .codex, session.state != .ended, let trustedSince else {
            return session
        }
        if let request {
            return session.overlaying(
                state: request.kind == .userInput ? .needsInput : .waitingForPermission,
                message: nil)
        }
        guard session.needsAttention, session.lastEventName != "StopFailure",
            session.updatedAt > trustedSince
        else { return session }
        return session.overlaying(state: .working, message: nil)
    }
}
