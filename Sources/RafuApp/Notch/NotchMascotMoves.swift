import CoreGraphics
import Foundation

/// The moves of the yarn mascot. `script/mascot/moves.py` is their source: it
/// writes `Resources/Mascot/3D/moves.json`, and Blender uses the same table.
nonisolated enum RafuMascotMove: String, CaseIterable, Sendable {
    /// `work` is the walk of a mascot that has no room: it stays in its place.
    case idle, walk, work, jump, duck, roll, shake, nap
    case needsYou = "needs-you"
    case replyReady = "reply-ready"

    /// Frames a second. Slow moves need fewer: the breath of a nap is the
    /// slowest. A short trick gets 30, a quarter of a 120 Hz display's frames.
    var framesPerSecond: Double {
        switch self {
        case .nap: 8
        case .idle: 15
        case .walk: 20
        // It can go on for hours in the strip: at 20 it cost 3.9 % of a core.
        case .work: 14
        case .jump, .duck, .roll, .shake, .needsYou, .replyReady: 30
        }
    }
}

/// Where each part of the yarn mascot is at one moment. Lengths are points of
/// the 512-point design space, angles are degrees, clockwise.
nonisolated struct RafuMascotPose: Equatable, Sendable {
    nonisolated enum Channel: String, CaseIterable, Sendable {
        /// Travel to the right, and height above the ground.
        case x, lift
        /// Stretch, times the settled shape.
        case width = "sx"
        case height = "sz"
        /// Tilt round the point where it stands, and turn of the ball.
        case lean, roll
        /// Turn of the body toward its right side.
        case turn
        case leftFootX = "lx"
        case leftFootY = "ly"
        case rightFootX = "rx"
        case rightFootY = "ry"
        /// Size of the feet; 0 when they are tucked into the yarn.
        case feet
        case antennaTilt = "ant"
        /// Length of the antenna; 0 when it is wound in.
        case antennaLength = "reel"
        case blink
        case gazeX = "gx"
        case gazeY = "gy"
        /// The working trail, the needs-you bead and the reply-ready sparkles.
        case spin, bead, star
        /// The loose yarn on the ground, as a part of its full length.
        case tail

        var rest: Double {
            switch self {
            case .width, .height, .feet, .antennaLength, .blink, .bead, .star: 1
            default: 0
            }
        }
    }

    /// Only the channels that are not at rest.
    private var values: [Channel: Double] = [:]

    subscript(channel: Channel) -> Double {
        get { values[channel] ?? channel.rest }
        set { values[channel] = newValue == channel.rest ? nil : newValue }
    }

    /// From one pose to another. `amount` 0 or less is `start`, 1 or more is
    /// `end`, with a soft start and stop between them.
    static func mix(_ start: Self, _ end: Self, by amount: Double) -> Self {
        guard amount < 1 else { return end }
        guard amount > 0 else { return start }
        let eased = amount * amount * (3 - 2 * amount)
        var pose = Self()
        for channel in Channel.allCases {
            pose[channel] = start[channel] + (end[channel] - start[channel]) * eased
        }
        return pose
    }
}

/// `moves.json`: each channel of each move, sampled `fps` times a second.
nonisolated struct RafuMascotMoveTable: Decodable, Sendable {
    nonisolated struct Track: Decodable, Sendable {
        let seconds: Double
        /// The last sample is the first one again.
        let loops: Bool
        let channels: [String: [Double]]
    }

    let fps: Double
    let moves: [String: Track]

    func track(_ move: RafuMascotMove) -> Track? { moves[move.rawValue] }

    /// The pose `elapsed` seconds into a move. A looping move repeats; the
    /// others stay at their end, which is the pose at rest.
    func pose(_ move: RafuMascotMove, at elapsed: Double) -> RafuMascotPose {
        var pose = RafuMascotPose()
        guard let clip = track(move), clip.seconds > 0 else { return pose }
        let time =
            clip.loops
            ? max(elapsed, 0).truncatingRemainder(dividingBy: clip.seconds)
            : min(max(elapsed, 0), clip.seconds)
        let frame = Int(time * fps)
        let part = time * fps - Double(frame)
        for (name, samples) in clip.channels {
            guard let channel = RafuMascotPose.Channel(rawValue: name), let last = samples.last
            else { continue }
            let from = frame < samples.count ? samples[frame] : last
            let to = frame + 1 < samples.count ? samples[frame + 1] : last
            pose[channel] = from + (to - from) * part
        }
        return pose
    }
}

/// What the yarn mascot does, and for how long. Pure, so the schedule is
/// testable.
nonisolated enum RafuMascotRoutine {
    nonisolated struct Act: Equatable, Sendable {
        let move: RafuMascotMove
        let seconds: Double
    }

    /// The time from the pose of one act into the next one, when the mascot
    /// is near the place where the next act starts.
    static let blendSeconds = 0.35

    /// The longest blend: from the far end of a roll, when the mood changes
    /// there.
    static let longestBlendSeconds = 0.9

    /// The travel of a full roll, in design points. `TURN` in
    /// `script/mascot/moves.py`.
    static let farthestTravel: Double = 2 * .pi * 160

    /// Frames a second while one act goes into the next one, at least. The
    /// ball falls asleep in a third of a second, too fast for a nap's rate.
    static let blendFramesPerSecond: Double = 15

    /// The time for the way from one pose to another: longer when the ball
    /// has farther to go, so it rolls home and does not shoot across the panel.
    static func blendSeconds(from start: RafuMascotPose, to end: RafuMascotPose) -> Double {
        let travel = hypot(end[.x] - start[.x], end[.lift] - start[.lift])
        let part = min(travel / farthestTravel, 1)
        return blendSeconds + (longestBlendSeconds - blendSeconds) * part
    }

    /// A hop when the panel opens, then a trick now and then, then a nap.
    /// About a minute and a half. Tricks take under a sixth of that time. It
    /// plays one time: `step(after:mood:)`.
    static let idle: [Act] = [
        Act(move: .idle, seconds: 1.2),
        Act(move: .jump, seconds: 1.9),
        Act(move: .idle, seconds: 5),
        Act(move: .roll, seconds: 5.2),
        Act(move: .idle, seconds: 10),
        Act(move: .duck, seconds: 2.8),
        Act(move: .idle, seconds: 10),
        Act(move: .shake, seconds: 1.7),
        Act(move: .idle, seconds: 10),
        Act(move: .nap, seconds: 40),
    ]

    /// The act number `step`, from 0, of a mood.
    static func act(_ step: Int, mood: RafuMascotMood) -> Act {
        switch mood {
        case .idle: idle[step % idle.count]
        case .working: Act(move: .walk, seconds: 8.4)
        case .needsYou: Act(move: .needsYou, seconds: 2.8)
        // One hop for a reply, then the happy face waits.
        case .replyReady:
            step == 0
                ? Act(move: .replyReady, seconds: 4) : Act(move: .idle, seconds: 10)
        }
    }

    /// The act after act `step`, or `nil` at the end. Idle ends with its nap:
    /// the mascot stays asleep and costs nothing. The other moods go on for as
    /// long as they are true.
    static func step(after step: Int, mood: RafuMascotMood) -> Int? {
        mood == .idle && step + 1 >= idle.count ? nil : step + 1
    }

    /// The act number `step`, from 0, in the strip, or `nil` at the end. Only
    /// `working` and `needsYou` go on; at rest nothing runs.
    /// - Parameters:
    ///   - engaged: The strip is hovered, expanded or pinned: some breaths.
    ///   - hops: This reply is new.
    static func stripAct(_ step: Int, mood: RafuMascotMood, engaged: Bool, hops: Bool) -> Act? {
        switch mood {
        case .idle: engaged && step == 0 ? Act(move: .idle, seconds: 10) : nil
        case .working: Act(move: .work, seconds: 8.4)
        case .needsYou: Act(move: .needsYou, seconds: 2.8)
        case .replyReady: hops && step == 0 ? Act(move: .replyReady, seconds: 4) : nil
        }
    }

    /// Plays a mood as Up next does.
    @MainActor
    static func play<C: Clock>(
        _ mood: RafuMascotMood, from start: RafuMascotPose, moves: RafuMascotMoveTable, clock: C,
        begin: (Act) -> Void = { _ in }, write: (RafuMascotPose) -> Void
    ) async where C.Duration == Duration {
        await play(
            { $0 == 0 || step(after: $0 - 1, mood: mood) != nil ? act($0, mood: mood) : nil },
            from: start, moves: moves, clock: clock, begin: begin, write: write)
    }

    /// Plays the acts 0, 1 and so on from the pose `start`: one `write` for each
    /// frame that has another pose than the one before. It returns when `acts`
    /// gives `nil`, and the pose of the last write stays. It also returns when
    /// the task is cancelled, with no write after that. `begin` hears of each act
    /// before its first frame.
    @MainActor
    static func play<C: Clock>(
        _ acts: (Int) -> Act?, from start: RafuMascotPose, moves: RafuMascotMoveTable, clock: C,
        begin: (Act) -> Void = { _ in }, write: (RafuMascotPose) -> Void
    ) async where C.Duration == Duration {
        var pose = start
        var step = 0
        while let act = acts(step) {
            begin(act)
            let from = pose
            let blend = blendSeconds(from: from, to: moves.pose(act.move, at: 0))
            let began = clock.now
            var elapsed = 0.0
            while elapsed < act.seconds {
                let rate = act.move.framesPerSecond
                let frame = 1 / (elapsed < blend ? max(rate, blendFramesPerSecond) : rate)
                do {
                    try await clock.sleep(for: .seconds(frame), tolerance: .milliseconds(8))
                    // A sleep that ended before the cancel does not throw.
                    try Task.checkCancellation()
                } catch {
                    return
                }
                elapsed = min(began.duration(to: clock.now) / .seconds(1), act.seconds)
                let now = RafuMascotPose.mix(
                    from, moves.pose(act.move, at: elapsed), by: elapsed / blend)
                guard now != pose else { continue }
                pose = now
                write(pose)
            }
            step += 1
        }
    }
}
