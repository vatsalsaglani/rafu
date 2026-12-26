import CoreGraphics
import Foundation

/// The moves of the yarn mascot. `script/mascot/moves.py` is their source: it
/// writes `Resources/Mascot/3D/moves.json`, and Blender uses the same table.
nonisolated enum RafuMascotMove: String, CaseIterable, Sendable {
    case idle, walk, jump, duck, roll, shake, nap
    case needsYou = "needs-you"
    case replyReady = "reply-ready"

    /// Frames a second. Slow moves need fewer. A short trick gets 30, a
    /// quarter of a 120 Hz display's frames.
    var framesPerSecond: Double {
        switch self {
        case .idle, .nap: 15
        case .walk: 20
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

    /// The time from the pose of one act into the next one.
    static let blendSeconds = 0.35

    /// A hop when the panel opens, then a trick now and then, then a nap. It
    /// repeats after about a minute and a half. Tricks take under a sixth of
    /// that time.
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
}
