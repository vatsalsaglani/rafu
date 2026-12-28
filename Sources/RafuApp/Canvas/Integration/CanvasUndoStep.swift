import Foundation

/// The tool call that changes the board now. `CanvasAgentActions` sets it for
/// the time of one call, so that each Undo step knows who made it: an agent may
/// take back only its own last change.
@MainActor
final class CanvasEditAuthor {
    @TaskLocal static var current: CanvasEditAuthor?

    /// Nil for a change of the user. A task that a call started also has
    /// `current`, so a call that ended is no author any more.
    static var active: CanvasEditAuthor? { current.flatMap { $0.isOpen ? $0 : nil } }

    let controllerID: UUID
    let callID = UUID()
    /// `CanvasAgentToolCall.actionTitle`, for the reply of an undo.
    let action: String
    private var isOpen = true

    init(controllerID: UUID, action: String) {
        self.controllerID = controllerID
        self.action = action
    }

    func close() { isOpen = false }
}

/// One Undo or Redo step: the board before the change, and who made the change.
struct CanvasUndoStep {
    var document: CanvasDocument
    let order: UInt64
    /// The call that made the change. Nil: the user made it.
    let author: CanvasEditAuthor?
    /// The notes whose saved text the step changed.
    let changedNotes: Set<CanvasCardID>

    /// The same step for the other direction.
    func with(_ document: CanvasDocument) -> CanvasUndoStep {
        CanvasUndoStep(
            document: document, order: order, author: author, changedNotes: changedNotes)
    }
}

/// A text that an agent wrote in an open note. The note has its own Undo, so the
/// board has no step for it, only this.
struct CanvasAgentNoteChange {
    let card: CanvasCardID
    let author: CanvasEditAuthor
    /// `CanvasNoteAgentChanges.Mark.id`.
    let mark: UUID
    let order: UInt64
}

/// What `undoAgentChange` did.
nonisolated enum CanvasAgentUndoOutcome: Equatable {
    /// The old text of each note that the call changed: an open note keeps its
    /// own text, so the caller writes it there.
    case done(noteTexts: [CanvasCardID: String])
    /// The user, or another agent, made the last change.
    case notTheirs
    /// The call added or started this terminal, so its process would be lost.
    case startedTerminal(CanvasCardID)
    /// The user wrote in this note after the call.
    case userChanged(CanvasCardID)
}
