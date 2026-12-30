import Observation
import RafuCore

/// The steps of a page that moves: how long each one takes, and how many times
/// they run. Each page has an end, so nothing moves for ever.
nonisolated struct WhatsNewTimeline: Equatable, Sendable {
    var steps: [Double]
    var passes = 2
    /// The step with Reduce Motion, and before the first one.
    var still = 0
    /// The step that stays at the end.
    var end = 0

    init(steps: [Double], passes: Int = 2, still: Int = 0, end: Int = 0) {
        self.steps = steps
        self.passes = passes
        self.still = still
        self.end = end
    }

    /// `nil`: the page has no motion, so it has no pause button.
    init?(_ media: WhatsNewContent.Media) {
        switch media {
        case .stills(let names) where names.count > 1:
            self.init(steps: names.map { _ in 4.5 })
        case .stills, .scene(.note), .scene(.effort), .scene(.themes), .scene(.replyViews):
            return nil
        case .scene(.messageField): self.init(steps: [3, 3], end: 1)
        case .scene(.glass): self.init(steps: [3.6, 2.4], still: 1, end: 1)
        // Working (one walk), needs you, reply ready.
        case .scene(.mascot): self.init(steps: [8.4, 5.6, 4.2], end: 2)
        }
    }
}

/// Plays the timeline of the page that shows.
@Observable
@MainActor
final class WhatsNewPlayback {
    private(set) var step = 0
    private(set) var isPaused = false
    private(set) var hasEnded = false
    /// Rises with each start, so that the page runs its task again.
    private(set) var run = 0
    @ObservationIgnored private var position = 0

    init(step: Int = 0) { self.step = step }

    var isStopped: Bool { isPaused || hasEnded }

    /// Another page. A pause of the user stays.
    func begin(_ timeline: WhatsNewTimeline?) {
        position = 0
        hasEnded = false
        run += 1
        let first = isPaused ? timeline?.still ?? 0 : 0
        if step != first { step = first }
    }

    /// The button: pause, go on, or play again after the end.
    func toggle() {
        if hasEnded {
            position = 0
            hasEnded = false
            isPaused = false
            run += 1
        } else {
            isPaused.toggle()
        }
    }

    /// Goes on from the step where it stopped. A cancelled task writes nothing.
    func play<C: Clock>(_ timeline: WhatsNewTimeline, clock: C) async
    where C.Duration == Duration {
        let count = timeline.steps.count
        guard count > 0 else { return }
        while position < count * timeline.passes {
            let next = position % count
            if step != next { step = next }
            guard (try? await clock.sleep(for: .seconds(timeline.steps[next]))) != nil,
                !Task.isCancelled
            else { return }
            position += 1
        }
        step = timeline.end
        hasEnded = true
    }
}
