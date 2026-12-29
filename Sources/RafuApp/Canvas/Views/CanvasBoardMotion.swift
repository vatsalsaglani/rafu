import Observation
import SwiftUI

/// What moves on a board now. Only Real frost and the replies ask.
nonisolated enum CanvasBoardMovement: Equatable, Sendable {
    case none
    /// The board pans or zooms, or a command moves cards.
    case board
    /// The pointer moves a card or changes its size.
    case card
}

/// When a card with Real frost blurs the board behind it. It shows the Glass
/// slab at the other times.
nonisolated enum CanvasFrostForm: Equatable, Sendable {
    /// Only while nothing moves.
    case atRest
    /// Also while the board pans and zooms.
    case always

    /// The form of the app. `atRest` until the speed of twelve blurs on a
    /// moving board is measured. Change it only here.
    static let standard = CanvasFrostForm.atRest

    /// While the pointer moves a card, no card blurs in either form: which card
    /// lies over which is known only when the pointer lets go.
    func blurs(during movement: CanvasBoardMovement) -> Bool {
        switch movement {
        case .none: true
        case .board: self == .always
        case .card: false
        }
    }
}

/// The movement of one board view. It has its values from
/// `canvasBoardMotion(_:)`, and it runs nothing while the board is still.
@Observable
final class CanvasBoardMotion {
    private(set) var movement = CanvasBoardMovement.none
    @ObservationIgnored private var lastMove = ContinuousClock.now
    @ObservationIgnored private var cardIsHeld = false
    @ObservationIgnored private var restTask: Task<Void, Never>?
    @ObservationIgnored private let restDelay: Duration

    /// Longer than the animation of a zoom command (`RafuMotion.zoomToFit`):
    /// the board gets only the end value of an animation.
    static let restSeconds = 0.32
    static let restDelay = Duration.seconds(restSeconds)

    init(restDelay: Duration = CanvasBoardMotion.restDelay) { self.restDelay = restDelay }

    isolated deinit { restTask?.cancel() }

    /// Called for each step of a pan or a zoom.
    func boardMoved() { note(cardIsHeld ? .card : .board) }

    /// `isHeld`: the pointer still has the card.
    func cardMoved(isHeld: Bool) {
        cardIsHeld = isHeld
        note(.card)
    }

    func stop() {
        restTask?.cancel()
        restTask = nil
        cardIsHeld = false
        set(.none)
    }

    private func note(_ next: CanvasBoardMovement) {
        lastMove = .now
        set(next)
        guard restTask == nil else { return }
        // One task for a whole movement. It sleeps until the last step is old.
        restTask = Task { [weak self] in
            while let wait = self?.timeToRest() {
                try? await Task.sleep(for: wait)
                if Task.isCancelled { return }
            }
        }
    }

    /// Nil: the board is still, and `movement` says so.
    private func timeToRest() -> Duration? {
        let left = restDelay - (ContinuousClock.now - lastMove)
        if left > .zero { return left }
        restTask = nil
        // A card that the pointer holds still is not at rest. The next step or
        // the release starts a new task.
        if !cardIsHeld { set(.none) }
        return nil
    }

    private func set(_ next: CanvasBoardMovement) {
        // Observation tells each card about every write.
        if movement != next { movement = next }
    }
}

extension View {
    /// Tells the cards in this view when `board` moves. It watches only while
    /// Real frost is in use.
    func canvasBoardMotion(_ board: CanvasBoardState) -> some View {
        modifier(CanvasBoardMotionScope(board: board))
    }
}

private struct CanvasBoardMotionScope: ViewModifier {
    @Environment(\.canvasCardAppearance) private var appearance
    @State private var motion = CanvasBoardMotion()
    let board: CanvasBoardState

    func body(content: Content) -> some View {
        content
            .environment(motion)
            .background {
                if appearance.unfocused == .realFrost {
                    CanvasBoardMotionWatch(board: board, motion: motion)
                }
            }
    }
}

/// A view of its own, so that a step of a card drag runs only this body. The
/// replies above the message field have one with a `CanvasBoardMotion` of their
/// own, so that no card runs for them.
struct CanvasBoardMotionWatch: View {
    let board: CanvasBoardState
    let motion: CanvasBoardMotion

    var body: some View {
        Color.clear
            .onChange(of: board.viewport) { _, _ in motion.boardMoved() }
            .onChange(of: board.cards.map(\.rect)) { _, _ in motion.boardMoved() }
            .onChange(of: board.liveGeometry.rects) { _, rects in
                motion.cardMoved(isHeld: !rects.isEmpty)
            }
            .onDisappear { motion.stop() }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
