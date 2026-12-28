import Foundation
import RafuCore

/// "A second Claude Code session asks for the Ensemble link": the question of
/// Rafu when a Claude Code session asks for the place that another one holds
/// in the same terminal. Rafu cannot know which of the two the user means: a
/// session that moved to the background and a Claude Code that an agent
/// started look the same. Only the user answers, with the two buttons of
/// `CompanionNoticeActions`. The request is a notice, thus the store takes no
/// answer for it, not from voice, an agent tool or Agent control "Allow".
nonisolated enum CanvasLinkQuestion {
    static let reason = "Ensemble link"
    static let text =
        "A second Claude Code session in this terminal asks for the Ensemble link. If you moved your session to the background, select Use New Session. If an agent started another Claude Code, select Keep."
    static let useNewTitle = "Use New Session"
    static let keepTitle = "Keep"

    /// What the session that asks gets until the user answers.
    static let waitingText =
        "Another Claude Code session holds the Ensemble link of this terminal. Answer the question on the card in Rafu."
    /// The same after Keep.
    static let keptText =
        "Another Claude Code session holds the Ensemble link of this terminal. The user kept the link there. Start a new terminal for this session."
    /// What a session gets whose place the user gave away.
    static let displacedText =
        "A newer Claude Code session took the Ensemble link of this terminal."

    static func request() -> CanvasAgentRequest {
        CanvasAgentRequest(
            kind: .notice, reason: reason, text: text, offersSessionAllow: false,
            offersCancel: false)
    }

    static func isLinkQuestion(_ request: CanvasAgentRequest) -> Bool {
        request.kind == .notice && request.reason == reason
    }
}
