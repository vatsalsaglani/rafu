import AppKit
import Observation
import RafuCore

/// What the message field of one board does now. The text, the files and the
/// open agent are in the board's `ChatScreenModel`, the same one as the chat
/// uses, so a switch between Board and Chat keeps them.
@Observable
@MainActor
final class CanvasMessageFieldState {
    /// The card that has the focus look because the field talks to it. The
    /// keyboard stays in the field.
    private(set) var focusCard: CanvasCardID?
    /// The last agent that the user chose or wrote to. The mascot is there.
    private(set) var messagedCard: CanvasCardID?
    /// The program of the agent that the next message starts.
    private(set) var newProgram: ConductorCLIID?
    /// The id of that agent until it has a card. Each start gets another one.
    private(set) var newCard = CanvasCardID()
    /// The insertion point is in the field: no letter is a board tool.
    private(set) var hasKeys = false
    /// The list of the agents is open above the field.
    var isMenuOpen = false
    /// The field must take the keyboard when it can.
    private(set) var wantsKeys = false
    /// Rises when the board must take the keyboard back.
    private(set) var boardRequest = 0
    /// The user hid the field in this run, so the small button shows.
    private(set) var wasHidden = false

    /// The user chose an agent, wrote to it, or the field took the keyboard.
    func address(_ card: CanvasCardID, isMessage: Bool = true) {
        if focusCard != card { focusCard = card }
        if isMessage, messagedCard != card { messagedCard = card }
        if isMessage, newProgram != nil { newProgram = nil }
    }

    func chooseNew(_ program: ConductorCLIID) {
        newProgram = program
        focusCard = nil
    }

    /// The new agent has its card.
    func didStart() {
        newProgram = nil
        newCard = CanvasCardID()
    }

    /// A click on the empty board, or keys in another card.
    func clearFocus() {
        if focusCard != nil { focusCard = nil }
    }

    func requestKeys() { wantsKeys = true }
    func keysHandled() { if wantsKeys { wantsKeys = false } }

    func setHasKeys(_ hasKeys: Bool) {
        if self.hasKeys != hasKeys { self.hasKeys = hasKeys }
    }

    func returnToBoard() {
        setHasKeys(false)
        boardRequest += 1
    }

    fileprivate func setHidden(_ isHidden: Bool) {
        wasHidden = isHidden
        if isHidden {
            wantsKeys = false
            isMenuOpen = false
            clearFocus()
        } else {
            requestKeys()
        }
    }

    /// Hides the field, or shows it with the keyboard in it. The menu, its key
    /// and the two buttons use this.
    static func toggle(
        on board: CanvasBoardState, settings: AppearanceSettings = .shared,
        states: CanvasMessageFieldStates = .shared
    ) {
        let isShown = settings.effective.boardMessageField
        states.state(for: board).setHidden(isShown)
        settings.set(.boardMessageField, to: .flag(!isShown))
    }

    static func menuTitle(isShown: Bool) -> String {
        isShown ? "Hide Message Field" : "Show Message Field"
    }
}

/// One state for each open board. It goes with its board.
@MainActor
final class CanvasMessageFieldStates {
    static let shared = CanvasMessageFieldStates()

    private struct Entry {
        weak var board: CanvasBoardState?
        let state: CanvasMessageFieldState
    }

    private var entries: [Entry] = []

    func state(for board: CanvasBoardState) -> CanvasMessageFieldState {
        if let entry = entries.first(where: { $0.board === board }) { return entry.state }
        entries.removeAll { $0.board == nil }
        let state = CanvasMessageFieldState()
        entries.append(Entry(board: board, state: state))
        return state
    }
}

/// How the board moves to the card of an agent. Pure.
nonisolated enum CanvasMessageFieldMove {
    /// The part of the board that the field covers.
    static let fieldHeight = 112.0

    /// The card in the middle of the space above the field, at a size that the
    /// user can read.
    static func viewport(
        toShow rect: CanvasRect, from current: CanvasViewport, in size: CGSize
    ) -> CanvasViewport? {
        let height = size.height - fieldHeight
        guard size.width > 120, height > 70, rect.width > 0, rect.height > 0 else { return nil }
        var next = current
        next.scale = max(
            CanvasZoomMetrics.minimumScale,
            min(
                max(current.scale, 0.9), 1.1, (size.width - 120) / rect.width,
                (height - 70) / rect.height))
        next.x = size.width / 2 - (rect.x + rect.width / 2) * next.scale
        next.y = height / 2 - (rect.y + rect.height / 2) * next.scale
        return next
    }
}

extension CanvasBoardState {
    /// The board glides for the pointer, and moves at once for a key.
    func showAboveMessageField(_ id: CanvasCardID) {
        guard let card = cards.first(where: { $0.id == id }),
            let next = CanvasMessageFieldMove.viewport(
                toShow: card.rect, from: viewport, in: visibleSize)
        else { return }
        let level = RafuMotionLevel.isReduced ? RafuMotionLevel.calm : .full
        if CanvasFocusMotion.animation(level, duration: 0.38) == nil {
            setViewport(next)
        } else {
            setViewport(
                animated: next, animation: .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.38))
        }
    }
}
