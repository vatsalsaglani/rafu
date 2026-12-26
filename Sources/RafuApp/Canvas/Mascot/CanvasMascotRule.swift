import Foundation
import RafuCore

/// What the mascot of the board shows.
nonisolated enum CanvasMascotMood: Equatable, Sendable {
    case working, needsYou, done, asleep

    init(_ status: AgentCardStatus?, isStarting: Bool = false) {
        self =
            switch status {
            case .working: .working
            case .needsYou, .failed: .needsYou
            case .doneUnread, .done: .done
            case .inactive, .stopped: .asleep
            case nil: isStarting ? .working : .asleep
            }
    }

    /// The pose of the one drawing that Rafu has. Asleep is the idle pose with
    /// its eyes shut.
    var pose: RafuMascotMood {
        switch self {
        case .working: .working
        case .needsYou: .needsYou
        case .done: .replyReady
        case .asleep: .idle
        }
    }

    var word: String {
        switch self {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: "Done"
        case .asleep: "Asleep"
        }
    }
}

/// The one mascot of a board: on which card it sits, and its mood. Pure.
nonisolated struct CanvasMascotRule: Equatable, Sendable {
    let card: CanvasCardID
    let mood: CanvasMascotMood

    /// The agent that the user writes to has it. An agent that needs an
    /// approval takes it. When more than one needs it, the agent of the user
    /// goes first and then the order of the board, so it does not jump.
    static func resolve(messaged: CanvasCardID?, agents: [ChatAgentEntry]) -> CanvasMascotRule? {
        let asking = agents.filter { $0.status == .needsYou(.approval) }
        let own = agents.first { $0.id == messaged }
        guard let agent = asking.first(where: { $0.id == messaged }) ?? asking.first ?? own
        else { return nil }
        return CanvasMascotRule(
            card: agent.id, mood: CanvasMascotMood(agent.status, isStarting: agent.isStarting))
    }
}

/// Sizes and places, in board units, and the two short motions.
nonisolated enum CanvasMascotMetrics {
    static let size = 44.0
    /// Its left edge from the right edge of the card, and its first place from
    /// the left edge.
    static let restInset = 128.0
    static let startInset = 8.0
    /// Its feet are a little below the top edge of the card.
    static let overlap = 6.0

    /// It stays readable on a small card, but it does not grow without end.
    static func scale(zoom: Double) -> Double {
        min(max(0.72 / max(zoom, 0.01), 1), 2.2)
    }

    static func walkLength(cardWidth: Double) -> Double {
        max(0, cardWidth - restInset - startInset)
    }

    /// The left edge at rest, from the left edge of the card.
    static func restOffset(cardWidth: Double) -> Double {
        max(0, cardWidth - restInset)
    }
}

/// A motion with an end. There is no other one, so nothing loops.
nonisolated enum CanvasMascotMotion: Equatable, Sendable {
    /// One time along the top edge to its place.
    case walk
    /// The state changed. Twice when it needs the user.
    case hop(Int)

    struct Pose: Equatable, Sendable {
        /// The part of the way that is still in front of it: 1 to 0.
        var way = 0.0
        /// Points up.
        var lift = 0.0
        var tilt = 0.0
        static let rest = Pose()
    }

    var duration: Double {
        switch self {
        case .walk: 0.75
        case .hop(let count): 0.34 * Double(count)
        }
    }

    /// `part` is from 0 to 1. The end is always the pose at rest.
    func pose(at part: Double) -> Pose {
        guard part > 0, part < 1 else { return part <= 0 ? start : .rest }
        switch self {
        case .walk:
            // Ten steps: one foot, then the other.
            let step = Int(part * 10)
            return Pose(
                way: 1 - part, lift: step.isMultiple(of: 2) ? 0 : 2,
                tilt: step.isMultiple(of: 2) ? -5 : 5)
        case .hop(let count):
            let time = (part * Double(count)).truncatingRemainder(dividingBy: 1)
            let height = time < 0.45 ? time / 0.45 : (1 - time) / 0.55
            return Pose(lift: 7 * sin(height * .pi / 2))
        }
    }

    private var start: Pose { self == .walk ? Pose(way: 1) : .rest }

    /// Which motion a change gets. A key moves nothing, and Calm and Off show
    /// the new pose at once.
    static func resolve(
        from old: CanvasMascotRule?, to new: CanvasMascotRule?, level: RafuMotionLevel,
        isKeyboard: Bool
    ) -> CanvasMascotMotion? {
        guard level == .full, !isKeyboard, let new, old != new else { return nil }
        if old?.card != new.card { return .walk }
        return .hop(new.mood == .needsYou ? 2 : 1)
    }
}
