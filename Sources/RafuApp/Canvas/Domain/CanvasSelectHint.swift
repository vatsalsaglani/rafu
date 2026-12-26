import Foundation

/// The quiet "Hold ⇧ and drag to select" hint. A plain drag on empty board
/// pans, and nothing on screen says that Shift selects, so the board says it
/// while the user pans. It stops for good after the user has selected with a
/// Shift-drag once, or after `maximumShows`. App-wide, on this Mac.
nonisolated enum CanvasSelectHint {
    static let text = "Hold ⇧ and drag to select"
    static let shownKey = "canvasSelectHintShown"
    static let learnedKey = "canvasSelectHintLearned"
    static let maximumShows = 3
    /// Screen points. A shorter drag is a nudge or an unsteady click.
    static let minimumDistance = 24.0
    /// How long the hint stays after the drag ends.
    static let hold: Duration = .milliseconds(1_500)

    /// One pan on the board, as the rule sees it. Scroll and pinch never make
    /// one: only a drag asks.
    struct Pan: Equatable, Sendable {
        /// The pointer tool (V) is on and Space is up.
        var isPlainPointerDrag: Bool
        /// A finger on a touch screen, where there is no Shift to hold.
        var isDirectTouch: Bool
        var boardHasCards: Bool
        var distance: Double
    }

    struct History: Equatable, Sendable {
        var shown = 0
        var learned = false
    }

    static func shows(for pan: Pan, history: History) -> Bool {
        pan.isPlainPointerDrag && !pan.isDirectTouch && pan.boardHasCards
            && pan.distance >= minimumDistance
            && !history.learned && history.shown < maximumShows
    }

    /// Whether a finished Shift-drag teaches the user enough to stop: it
    /// selected something.
    static func isLearned(selectedCards: Int, selectedLinks: Int) -> Bool {
        selectedCards + selectedLinks > 0
    }

    static func history(in defaults: UserDefaults = .standard) -> History {
        History(
            shown: defaults.integer(forKey: shownKey), learned: defaults.bool(forKey: learnedKey))
    }

    static func recordShown(in defaults: UserDefaults = .standard) {
        defaults.set(history(in: defaults).shown + 1, forKey: shownKey)
    }

    static func recordLearned(in defaults: UserDefaults = .standard) {
        guard !history(in: defaults).learned else { return }
        defaults.set(true, forKey: learnedKey)
    }
}
