import Foundation
import RafuCore

/// A message of Rafu that is not in the field.
nonisolated struct ChatWaitingMessage: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The field has text of the user, so the user puts it there.
        case held
        /// It goes into the field when the message in the field is sent.
        case next(position: Int)
    }

    var id = UUID()
    let kind: Kind
    let text: String
    let card: CanvasCardID
    /// The turn of the voice at which the user could read it.
    var shownAt: Int?
}

/// What the voice did with the message of one Ensemble. The text itself is in
/// `ChatScreenModel.draft`.
nonisolated struct ChatVoiceDraft: Equatable, Sendable {
    /// Rafu's message in the field, as Rafu wrote it.
    struct Written: Equatable, Sendable {
        /// `ChatScreenModel.draftRevision` right after the write. Another one
        /// means that the text is not the text that the user read.
        var revision: Int
        /// Nil until the user chooses between two agents.
        var card: CanvasCardID?
        /// The turn of the voice in which the text came into view. Nil when no
        /// window showed it.
        var shownAt: Int?
    }

    /// What Undo puts back.
    struct Before: Equatable, Sendable {
        let text: String
        let target: CanvasCardID?
        let choices: [CanvasCardID]
        let written: Written?
    }

    struct Hold: Equatable, Sendable {
        let id = UUID()
    }

    enum HoldEnd: Equatable, Sendable {
        case done
        /// Escape.
        case stopped
        /// Another key, or another text or agent.
        case changed
        /// The user pressed Return, or clicked Send.
        case sentByHand
        /// The voice session or its Ensemble closed.
        case ended
    }

    enum Place: Equatable, Sendable {
        case field, held, next
        /// The user changed Rafu's message, so Rafu does not replace it.
        case edited
        /// Three messages wait already.
        case full
    }

    /// What decides the place of a new message.
    struct Facts: Equatable, Sendable {
        var isEmpty = true
        /// The field holds Rafu's message and nobody changed it.
        var isWritten = false
        /// The field holds a message of Rafu that the user changed.
        var isEdited = false
        /// An input method composes text.
        var isComposing = false
        /// Seconds after the last key of the user in the field.
        var sinceTyped: TimeInterval?
        /// Rafu wrote the text of the field in this turn, for another agent.
        var isForOtherAgentInTurn = false
        var waitingCount = 0
        /// A message waits at the same position: the new one replaces it.
        var replacesWaiting = false
    }

    static let waitingLimit = 3
    /// The user types while the last key is not older than this.
    static let typingPause: TimeInterval = 5
    /// The time to stop a send by voice.
    static let sendHold: Duration = .milliseconds(1_500)
    static let sendNote = "Rafu sends this in 1.5 s. Press Esc to stop it."

    static func place(
        _ facts: Facts, mode: VoiceChatDraftRequest.Mode, position: Int
    ) -> Place {
        let isFull = facts.waitingCount >= waitingLimit && !facts.replacesWaiting
        if facts.isWritten, position > 1 || facts.isForOtherAgentInTurn {
            return isFull ? .full : .next
        }
        let isTyping = facts.isComposing || (facts.sinceTyped.map { $0 < typingPause } ?? false)
        if facts.isEmpty || facts.isWritten, !isTyping { return .field }
        if facts.isEdited, mode == .replace { return .edited }
        return isFull ? .full : .held
    }

    /// The text without the `@` before a name: the `to` of the call says who
    /// gets the message, and a name in the text would send it to another agent.
    static func plain(_ text: String, agents: [ChatAgentEntry]) -> String {
        var text = text
        for range in ChatRouting.mentions(in: text, agents: agents).reversed() {
            text.remove(at: range.lowerBound)
        }
        return text
    }

    var written: Written?
    /// The user changed the message that Rafu wrote.
    var isEdited = false
    var before: Before?
    /// The agent that the call named. It wins over the open agent.
    var target: CanvasCardID?
    /// The agents between which the user must choose.
    var choices: [CanvasCardID] = []
    var waiting: [ChatWaitingMessage] = []
    /// The part that came from a waiting message, until the next key.
    var taken: NSRange?
    var hold: Hold?
    /// What the line below the field says.
    var note: String?
    /// Goes up when Rafu puts a text in the field, for its short fade.
    var landing = 0
}
