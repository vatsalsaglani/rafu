import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import RafuApp

/// The runtime of the yarn mascot: its first frame, its colours, when it moves
/// and when it stops.
@Suite("Yarn mascot view")
@MainActor
struct NotchMascotYarnViewTests {
    private static let idle = RafuMascotState.resolve(agents: [])
    private static let working = RafuMascotState(
        mood: .working, label: "Agents are running", replyID: nil)

    // MARK: The first frame and the colours

    @Test("The first frame has the mascot, with no task run before it")
    func firstFrame() throws {
        for level in [RafuMotionLevel.off, .calm, .full] {
            let stage = MascotStage(Self.idle, level: level)
            let picture = try stage.picture()
            #expect(picture.opaquePixels > 2000, "\(level): \(picture.opaquePixels)")
        }
    }

    @Test("Two themes with one accent and another appearance have other colours")
    func colours() throws {
        let dark = try Self.indigo(appearance: "dark")
        let light = try Self.indigo(appearance: "light")
        #expect(dark.palette.accent == light.palette.accent)
        #expect(
            RafuMascotTints(RafuMascotColors(theme: dark))
                != RafuMascotTints(RafuMascotColors(theme: light)))

        // One view that changes its theme, so a stale picture shows.
        let stage = MascotStage(Self.idle, level: .off, theme: dark)
        let first = try stage.picture()
        stage.model.theme = light
        let second = try stage.picture()
        #expect(first != second)
        stage.model.theme = dark
        #expect(try stage.picture() == first)
    }

    @Test("An error colour of its own gives a theme its own blush")
    func blush() throws {
        let plain = RafuMascotTints(
            RafuMascotColors(theme: try Self.indigo(appearance: "dark")))
        let other = RafuMascotTints(
            RafuMascotColors(theme: try Self.indigo(appearance: "dark", error: "#0000FF")))
        #expect(plain.body == other.body && plain.rim == other.rim)
        #expect(plain != other)
    }

    @Test("The paint keeps a dark theme, and a light one for the notch and the board")
    func paint() throws {
        let assets = try #require(RafuMascotYarnAssets.shared)
        let paint = RafuMascotYarnPaint()
        let colours = [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi, RafuThemeCatalog.moss]
            .map { RafuMascotColors(theme: $0) }
        let tints = colours.map { RafuMascotTints($0) }
        let board = RafuMascotSurface.board(RafuThemeCatalog.khadi)
        let onBoard = RafuMascotTints(colours[1], on: board)
        #expect(Set(tints + [onBoard]).count == 4)
        #expect(RafuMascotSurface.board(RafuThemeCatalog.indigo) == .notch)
        #expect(paint.images(assets, colours[0]).count == RafuMascotLayer.allCases.count)
        _ = paint.images(assets, colours[1])
        // Used again, so the second one is the oldest now.
        _ = paint.images(assets, colours[0])
        #expect(paint.entries.map(\.tints) == [tints[1], tints[0]])
        _ = paint.images(assets, colours[1], on: board)
        #expect(paint.entries.map(\.tints) == [tints[1], tints[0], onBoard])
        _ = paint.images(assets, colours[2])
        #expect(paint.entries.map(\.tints) == [tints[1], tints[0], onBoard, tints[2]])
        #expect(RafuMascotYarnPaint.capacity == 6)
        let more = [RafuThemeCatalog.slate, RafuThemeCatalog.chalk, RafuThemeCatalog.dracula]
            .map { RafuMascotColors(theme: $0) }
        for colors in more { _ = paint.images(assets, colors) }
        // The seventh one takes the place of the oldest.
        #expect(
            paint.entries.map(\.tints)
                == [tints[0], onBoard, tints[2]] + more.map { RafuMascotTints($0) })
    }

    @Test("A dye is worked out one time, and again when a theme changes and keeps its name")
    func dyes() throws {
        let paint = RafuMascotYarnPaint()
        for theme in [try Self.indigo(appearance: "dark"), RafuThemeCatalog.khadi] {
            let body = RafuMascotColors(theme: theme).body
            #expect(paint.dye(.theme, base: body, theme: theme) == nil)
            let before = paint.dyeCount
            let first = try #require(paint.dye(.dipDyed, base: body, theme: theme))
            #expect(
                paint.dye(.dipDyed, base: RafuMascotColors(theme: theme).body, theme: theme)
                    == first)
            #expect(paint.dyeCount == before + 1, "\(theme.name)")
        }
        let theme = try Self.indigo(appearance: "dark")
        let changed = try Self.indigo(appearance: "dark", code: "#00C8FF")
        #expect(theme.name == changed.name && theme.palette.accent == changed.palette.accent)
        let body = RafuMascotColors(theme: theme).body
        #expect(
            paint.dye(.dipDyed, base: body, theme: theme)
                != paint.dye(.dipDyed, base: body, theme: changed))
        #expect(paint.dyeCount <= RafuMascotYarnPaint.dyeCapacity)
    }

    @Test("A white pixel takes the bytes of the theme colour, and keeps its transparency")
    func tint() throws {
        let color = Color(.sRGB, red: 0x40 / 255.0, green: 0x80 / 255.0, blue: 0xC0 / 255.0)
            .resolve(in: EnvironmentValues())
        // White, white at half, mid grey, nothing. Premultiplied, sRGB.
        let grey: [UInt8] = [
            255, 255, 255, 255, 128, 128, 128, 128, 128, 128, 128, 255, 0, 0, 0, 0,
        ]
        let image = try Self.image(grey)
        let result = try #require(RafuMascotLight.tinted(image, color))
        #expect(result.colorSpace?.name == CGColorSpace.sRGB)
        let bytes = try Self.bytes(result)
        let expected: [UInt8] = [
            0x40, 0x80, 0xC0, 255, 32, 64, 96, 128, 32, 64, 96, 255, 0, 0, 0, 0,
        ]
        for (index, (got, want)) in zip(bytes, expected).enumerated() {
            #expect(abs(Int(got) - Int(want)) <= 1, "byte \(index): \(got), not \(want)")
        }

        // In the brightest light: 0.2 times 1.35 in linear light is 0.27, which
        // is byte 142 in sRGB.
        let lit = RafuMascotLight.lit(Color(.sRGBLinear, red: 0.2, green: 0.2, blue: 0.2))
        let white = try Self.bytes(#require(RafuMascotLight.tinted(image, lit)))
        #expect(abs(Int(white[0]) - 142) <= 1, "\(white[0])")
    }

    @Test("Increase Contrast shows the vector artwork")
    func contrast() throws {
        let plain = try MascotStage(Self.idle, level: .off).picture()
        let contrast = try MascotStage(Self.idle, level: .off, contrast: .increased).picture()
        let vector = try MascotStage(
            Self.idle, level: .off, contrast: .increased, showsVector: true
        ).picture()
        #expect(contrast == vector)
        #expect(contrast != plain)

        let strip = RafuMascotStrip(engaged: false, claimBounce: { _ in false })
        let small = try MascotStage(
            Self.idle, level: .off, contrast: .increased, strip: strip
        ).picture()
        #expect(
            try small
                == MascotStage(
                    Self.idle, level: .off, contrast: .increased, showsVector: true, strip: strip
                ).picture())
        #expect(try small != MascotStage(Self.idle, level: .off, strip: strip).picture())
    }

    // MARK: When it moves

    @Test("Calm, Off and a closed gate hold the pose at rest while Full moves")
    func still() async throws {
        // With Reduce Motion on this Mac, Full is Calm.
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let still = [
            MascotStage(Self.working, level: .calm), MascotStage(Self.working, level: .off),
            MascotStage(Self.working, level: .full, gateOpen: false),
        ]
        let moving = MascotStage(Self.working, level: .full)
        let atRest = try still[0].picture()
        for stage in still.dropFirst() { _ = try stage.picture() }
        #expect(try moving.picture() == atRest)
        // The task of the view runs in this window: it asks its clock for a frame.
        try await moving.waitForFrame()
        moving.clock.advance(by: .seconds(1))
        try await moving.waitForFrame()
        try await until("the moving mascot") {
            (try? moving.picture()).map { $0 != atRest } == true
        }
        for stage in still {
            #expect(try stage.picture() == atRest)
            #expect(stage.clock.sleeps == 0, "no task asks for a frame")
        }
    }

    @Test("The idle routine ends asleep, after one play of every act")
    func ends() async throws {
        let log = await Self.play(.idle)
        #expect(log.acts == RafuMascotRoutine.idle)
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        #expect(log.poses.last == moves.pose(.nap, at: 0))
        let last = try #require(log.poses.last)
        #expect(RafuMascotYarnGeometry.eyesAreClosed(blink: last[.blink], height: last[.height]))

        #expect(RafuMascotRoutine.step(after: 0, mood: .idle) == 1)
        #expect(RafuMascotRoutine.step(after: RafuMascotRoutine.idle.count - 1, mood: .idle) == nil)
        for mood in RafuMascotMood.allCases where mood != .idle {
            #expect(RafuMascotRoutine.step(after: 500, mood: mood) == 501, "\(mood)")
        }
    }

    @Test("A nap wakes 8 times a second, a walk 20, and nothing more than 30")
    func rates() async throws {
        let log = await Self.play(.idle)
        #expect(log.wakes.count == RafuMascotRoutine.idle.count)
        for (act, (wakes, writes)) in zip(log.acts, zip(log.wakes, log.writes)) {
            let rate = Double(wakes) / act.seconds
            // The blend into a nap keeps the rate of breathing.
            #expect(abs(rate - act.move.framesPerSecond) < 0.7, "\(act.move): \(rate)")
            // A frame that is equal to the last one is not written.
            #expect(writes > 0 && writes <= wakes, "\(act.move): \(writes) of \(wakes)")
        }
        #expect(RafuMascotMove.nap.framesPerSecond == 8)
        #expect(RafuMascotMove.walk.framesPerSecond == 20)
        #expect(RafuMascotMove.allCases.allSatisfy { $0.framesPerSecond <= 30 })
    }

    @Test("A cancelled task writes no pose, also when its sleep had ended")
    func cancels() async {
        let log = await Self.play(.working, cancelAfter: 7)
        #expect(log.poses.count == 7)
    }

    // MARK: The strip

    private static let strip = { (mood: RafuMascotMood, engaged: Bool, hops: Bool) in
        { RafuMascotRoutine.stripAct($0, mood: mood, engaged: engaged, hops: hops) }
    }

    @Test("In the strip only working and needs you go on")
    func stripEnds() async {
        #expect(Self.strip(.idle, false, false)(0) == nil)
        #expect(Self.strip(.replyReady, false, false)(0) == nil)
        #expect(Self.strip(.replyReady, true, false)(0) == nil)
        for step in [0, 1, 900] {
            #expect(Self.strip(.working, false, false)(step)?.move == .work)
            #expect(Self.strip(.needsYou, false, false)(step)?.move == .needsYou)
        }

        // At rest: no act, no sleep and no write.
        let still = await Self.play(Self.strip(.idle, false, false))
        #expect(still.poses.isEmpty && still.acts.isEmpty && still.sleeps == 0)
        // Hovered: some breaths for 10 seconds, and one hop for a new reply.
        for (acts, move, seconds) in [
            (Self.strip(.idle, true, false), RafuMascotMove.idle, 10.0),
            (Self.strip(.replyReady, false, true), .replyReady, 4),
        ] {
            let log = await Self.play(acts)
            #expect(log.acts == [.init(move: move, seconds: seconds)])
            #expect(log.poses.last == RafuMascotPose(), "\(move) ends at rest")
            #expect(Double(log.sleeps) <= seconds * move.framesPerSecond + 1)
        }
    }

    @Test("Work writes 14 times a second and stays in its place")
    func work() async throws {
        let log = await Self.play(Self.strip(.working, false, false), cancelAfter: 400)
        // Each wake writes. The last sleep is the one that sees the cancel.
        #expect(log.sleeps == 401)
        #expect(log.writes.first.map { abs($0 - 118) <= 1 } == true, "8.4 seconds")
        for channel in [RafuMascotPose.Channel.x, .lift, .turn, .roll] {
            #expect(log.poses.allSatisfy { $0[channel] == 0 }, "\(channel)")
        }
        #expect(log.poses.contains { $0[.antennaTilt] > 11 })
        #expect(log.poses.contains { $0[.blink] < 0.5 })
    }

    @Test("A pose that is equal to the last one makes no write")
    func noEqualWrites() async {
        let log = await Self.play(Self.strip(.needsYou, false, false), cancelAfter: 200)
        for (now, next) in zip(log.poses, log.poses.dropFirst()) { #expect(now != next) }
        // It stands still for a moment after the two hops. One sleep more than the
        // writes is the one that sees the cancel.
        #expect(log.sleeps > 201, "\(log.sleeps)")
    }

    @Test("The strip view: still at rest, moving while it works, one claim for a reply")
    func stripView() async throws {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let reply = UUID()
        var ledger = MascotBounceLedger()
        var claims = 0
        let strip = RafuMascotStrip(engaged: false) {
            claims += 1
            return ledger.claim($0)
        }
        let rest = MascotStage(Self.idle, level: .full, strip: strip)
        let working = MascotStage(Self.working, level: .full, strip: strip)
        let calm = MascotStage(
            RafuMascotState(mood: .replyReady, label: "", replyID: UUID()), level: .calm,
            strip: strip)
        let done = MascotStage(
            RafuMascotState(mood: .replyReady, label: "", replyID: reply), level: .full,
            strip: strip)
        let first = try (rest.picture(), working.picture(), calm.picture())
        #expect(first.0.opaquePixels > 60 && first.0.opaquePixels < 700)
        _ = try done.picture()
        // The hop of `done` and the work of `working` ask their clocks for a
        // frame; `stripEnds` has the frames of the hop.
        try await working.waitForFrame()
        try await done.waitForFrame()
        working.clock.advance(by: .seconds(1))
        try await working.waitForFrame()
        try await until("the working mascot") {
            (try? working.picture()).map { $0 != first.1 } == true
        }
        #expect(claims == 1 && !ledger.claim(reply))
        #expect(try rest.picture() == first.0)
        #expect(try calm.picture() == first.2)
        #expect(rest.clock.sleeps == 0 && calm.clock.sleeps == 0)
    }

    // MARK: From one act into the next

    @Test("The blend is longer when the ball has farther to go, and has a limit")
    func blend() throws {
        let rest = RafuMascotPose()
        func away(_ x: Double) -> RafuMascotPose {
            var pose = RafuMascotPose()
            pose[.x] = x
            return pose
        }
        let steps = [0, 150, 500, 1005.3, 9000].map {
            RafuMascotRoutine.blendSeconds(from: away($0), to: rest)
        }
        #expect(steps[0] == RafuMascotRoutine.blendSeconds)
        #expect(steps == steps.sorted() && steps[1] > steps[0] && steps[2] > steps[1])
        #expect(abs(steps[3] - 0.9) < 0.001 && steps[4] == 0.9)

        // It is the travel of the roll in the table.
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        let travel = try #require(moves.track(.roll)?.channels["x"]?.max())
        #expect(abs(travel - RafuMascotRoutine.farthestTravel) < 0.1)
    }

    @Test("A mood change at the far end of a roll brings the ball home with no jump")
    func rollsHome() async throws {
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        let far = moves.pose(.roll, at: 2.3)
        #expect(far[.x] > 1000)
        let log = await Self.play(.working, from: far, cancelAfter: 40)
        var last = far[.x]
        var largest = 0.0
        for pose in log.poses {
            largest = max(largest, abs(pose[.x] - last))
            last = pose[.x]
        }
        // 0.9 s at 20 a second. In 0.35 s, one step was 210 points and more.
        #expect(largest < 100, "\(largest)")
        #expect(abs(last) < 160)
    }

    // MARK: Travel, eyes and yarn colour

    /// Half of a panel of this many points, in design points, at 88 points.
    private static func half(_ width: Double) -> Double {
        width / 88 * RafuMascotGeometry.designSize / 2
    }

    @Test("The walk has its full length where it fits, and the feet never slip")
    func walkTravel() throws {
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        let track = try #require(moves.track(.walk))
        #expect(track.channels["x"]?.max() == RafuMascotYarnGeometry.walkTravel)
        let times = stride(from: 0, to: track.seconds, by: 1 / moves.fps)
        for width in [408.0, 348, 240, 130, 100, 60] {
            let places = times.map { time in
                let pose = moves.pose(.walk, at: time)
                let travel = RafuMascotYarnGeometry.travel(
                    pose, halfWidth: Self.half(width), radius: 160)
                return (
                    pose: pose, travel: travel,
                    left: travel.x + pose[.leftFootX] * travel.step,
                    right: travel.x + pose[.rightFootX] * travel.step
                )
            }
            if width >= 130 {
                #expect(places.allSatisfy { $0.travel.step == 1 && $0.travel.x == $0.pose[.x] })
            }
            // A foot on the ground stays where it is, in the even part of a leg.
            var planted = 0
            for (now, next) in zip(places, places.dropFirst()) {
                let elapsed = Double(places.firstIndex { $0.pose == now.pose } ?? 0) / moves.fps
                guard (0.7..<1.6).contains(elapsed) || (2.8..<5.1).contains(elapsed) else {
                    continue
                }
                for (foot, height) in [
                    (next.left - now.left, RafuMascotPose.Channel.leftFootY),
                    (next.right - now.right, .rightFootY),
                ] where now.pose[height] == 0 && next.pose[height] == 0 {
                    planted += 1
                    #expect(abs(foot) < 0.6, "\(width) pt, \(elapsed) s: \(foot)")
                }
            }
            #expect(planted > 40)
        }
    }

    @Test("A roll fits each panel, and the blend into a walk has no jump of the ball")
    func rollIntoWalk() throws {
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        let far = moves.pose(.roll, at: 2.3)
        let walk = moves.pose(.walk, at: 1.9)
        for width in [408.0, 348, 240, 100] {
            func x(_ pose: RafuMascotPose) -> Double {
                RafuMascotYarnGeometry.travel(pose, halfWidth: Self.half(width), radius: 160).x
            }
            #expect(x(far) + 210.5 < Self.half(width))
            #expect(x(far) > 0)
            // Even steps of the blend give even steps on the screen.
            let steps = (0...200).map { step in
                x(RafuMascotPose.mix(far, walk, by: Double(step) / 200))
            }
            let largest = zip(steps, steps.dropFirst()).map { abs($1 - $0) }.max() ?? 0
            #expect(largest <= abs(x(far) - x(walk)) * 1.5 / 200 + 0.01, "\(width)")
        }
    }

    @Test("Half-closed eyes show as closed ones, and a duck keeps its eyes open")
    func eyes() throws {
        let moves = try #require(RafuMascotYarnAssets.shared).moves
        func closed(_ move: RafuMascotMove, _ time: Double) -> Bool {
            let pose = moves.pose(move, at: time)
            return RafuMascotYarnGeometry.eyesAreClosed(
                blink: pose[.blink], height: pose[.height])
        }
        // The frames with a lid across the shine of the eye.
        #expect(closed(.jump, 0.98))
        for time in [0.24, 1.95, 4.45] { #expect(closed(.roll, time), "\(time)") }
        // The squash alone does not close the eyes.
        for move in RafuMascotMove.allCases where move != .nap {
            for time in stride(from: 0, to: try #require(moves.track(move)).seconds, by: 1 / 60) {
                guard moves.pose(move, at: time)[.blink] == 1 else { continue }
                #expect(!closed(move, time), "\(move) \(time)")
            }
        }
    }

    @Test("Only yarn that is too dark takes more light, and it keeps its hue")
    func readableYarn() throws {
        var lifted: Set<String> = []
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let lit = RafuMascotLight.lit(RafuMascotColors(theme: theme).body)
            let yarn = RafuMascotLight.readable(lit)
            #expect(RafuMascotLight.luminance(yarn) >= RafuMascotLight.leastYarnLuminance - 0.002)
            #expect(
                (yarn != lit)
                    == (RafuMascotLight.luminance(lit) < RafuMascotLight.leastYarnLuminance),
                "\(theme.name)")
            if yarn != lit { lifted.insert(theme.name) }
            let turn = abs(Self.hue(yarn) - Self.hue(lit))
            #expect(min(turn, 360 - turn) < 6, "\(theme.name): \(turn) degrees")
        }
        // The themes of Rafu. The colours of the others follow their own products.
        #expect(lifted.isSuperset(of: ["Khadi", "Chalk"]))
        #expect(lifted.isDisjoint(with: ["Indigo", "Moss", "Slate"]))
    }

    private static func hue(_ color: Color.Resolved) -> Double {
        let plain = NSColor(
            srgbRed: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue),
            alpha: 1)
        return Double(plain.hueComponent) * 360
    }

    // MARK: Cost

    /// No limit: the number is for the reports.
    @Test("The time of the first load and of one theme")
    func cost() throws {
        let clock = ContinuousClock()
        let colors = RafuMascotColors(theme: RafuThemeCatalog.indigo)
        var assets: RafuMascotYarnAssets?
        let load = clock.measure { assets = RafuMascotYarnAssets.load() }
        let loaded = try #require(assets)
        let tint = clock.measure { _ = loaded.painted(RafuMascotTints(colors)) }
        print("yarn mascot, this build: load \(load), tint \(tint)")
        let theme = RafuThemeCatalog.indigo
        let runs = 200
        let dye = clock.measure {
            for _ in 0..<runs {
                _ = RafuMascotDye(.dipDyed, base: colors.body, theme: theme)
            }
        }
        let paint = RafuMascotYarnPaint()
        let kept = clock.measure {
            for _ in 0..<runs {
                _ = paint.dye(.dipDyed, base: colors.body, theme: theme)
            }
        }
        print("yarn mascot, this build: one dye \(dye / runs), a kept one \(kept / runs)")
    }

    // MARK: Helpers

    /// Plays a mood on a clock that does not wait.
    private static func play(
        _ mood: RafuMascotMood, from start: RafuMascotPose = RafuMascotPose(),
        cancelAfter limit: Int = .max
    ) async -> PlayLog {
        await play(
            {
                $0 == 0 || RafuMascotRoutine.step(after: $0 - 1, mood: mood) != nil
                    ? RafuMascotRoutine.act($0, mood: mood) : nil
            }, from: start, cancelAfter: limit)
    }

    private static func play(
        _ acts: @escaping (Int) -> RafuMascotRoutine.Act?,
        from start: RafuMascotPose = RafuMascotPose(), cancelAfter limit: Int = .max
    ) async -> PlayLog {
        // A task of its own: the test cancels it from inside.
        await Task {
            var log = PlayLog()
            guard let moves = RafuMascotYarnAssets.shared?.moves else { return log }
            let clock = SkipClock()
            var starts: [Int] = []
            await RafuMascotRoutine.play(
                acts, from: start, moves: moves, clock: clock,
                begin: {
                    log.acts.append($0)
                    log.writes.append(0)
                    starts.append(clock.sleeps)
                },
                write: {
                    log.poses.append($0)
                    log.writes[log.writes.count - 1] += 1
                    if log.poses.count == limit { withUnsafeCurrentTask { $0?.cancel() } }
                })
            log.sleeps = clock.sleeps
            log.wakes = zip(starts, starts.dropFirst() + [log.sleeps]).map { $1 - $0 }
            return log
        }.value
    }

    private struct PlayLog: Sendable {
        var acts: [RafuMascotRoutine.Act] = []
        /// The writes of each act.
        var writes: [Int] = []
        /// The sleeps of each act.
        var wakes: [Int] = []
        var poses: [RafuMascotPose] = []
        var sleeps = 0
    }

    private static func indigo(
        appearance: String, error: String? = nil, code: String? = nil
    ) throws -> RafuTheme {
        let url = try #require(RafuThemeCatalog.resourceURL(for: .indigo))
        var json = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["appearance"] = appearance
        if let error {
            var colors = try #require(json["ui"] as? [String: Any])
            colors["error"] = error
            json["ui"] = colors
        }
        if let code {
            let syntax = try #require(json["syntax"] as? [String: Any])
            json["syntax"] = syntax.mapValues { _ in ["color": code] }
        }
        return try JSONDecoder().decode(
            RafuTheme.self, from: JSONSerialization.data(withJSONObject: json))
    }

    /// One row of pixels.
    private static func image(_ bytes: [UInt8]) throws -> CGImage {
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(
            CGImage(
                width: bytes.count / 4, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: bytes.count, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private static func bytes(_ image: CGImage) throws -> [UInt8] {
        [UInt8](try #require(image.dataProvider?.data) as Data)
    }
}

/// Time that goes on only while a task sleeps, and then at once. It does not
/// look at a cancel, as a sleep that has just ended.
private final class SkipClock: Clock {
    struct Instant: InstantProtocol {
        var offset = Duration.zero
        func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
        func duration(to other: Self) -> Duration { other.offset - offset }
        static func < (left: Self, right: Self) -> Bool { left.offset < right.offset }
    }

    private let time = Mutex(Instant())
    private let count = Mutex(0)
    var sleeps: Int { count.withLock { $0 } }
    var now: Instant { time.withLock { $0 } }
    var minimumResolution: Duration { .zero }
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        time.withLock { $0 = max($0, deadline) }
        count.withLock { $0 += 1 }
    }
}

@Observable @MainActor private final class MascotStageModel {
    var theme: RafuTheme
    init(theme: RafuTheme) { self.theme = theme }
}

/// The mascot in a window that never shows.
@MainActor private final class MascotStage {
    struct Picture: Equatable {
        let bytes: Data
        let opaquePixels: Int
    }

    let model: MascotStageModel
    let clock = HandClock()
    private let window: NSWindow
    private let hosting: NSHostingView<Page>

    init(
        _ state: RafuMascotState, level: RafuMotionLevel, gateOpen: Bool = true,
        theme: RafuTheme = RafuThemeCatalog.indigo,
        contrast: ColorSchemeContrast = .standard, showsVector: Bool = false,
        strip: RafuMascotStrip? = nil
    ) {
        let model = MascotStageModel(theme: theme)
        let frame = CGRect(x: 0, y: 0, width: 320, height: 160)
        let hosting = NSHostingView(
            rootView: Page(
                model: model, state: state, level: level, gateOpen: gateOpen,
                contrast: contrast, showsVector: showsVector, strip: strip, clock: clock))
        hosting.frame = frame
        let window = NSWindow(
            contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        self.model = model
        self.window = window
        self.hosting = hosting
    }

    /// Waits until the task of the view waits for its next frame. The view's
    /// updates run when the window lays out.
    func waitForFrame() async throws {
        try await until("a frame of the mascot") {
            hosting.layoutSubtreeIfNeeded()
            return clock.isAwaited
        }
    }

    func picture() throws -> Picture {
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        let data = try #require(bitmap.bitmapData)
        memset(data, 0, bitmap.bytesPerRow * bitmap.pixelsHigh)
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let samples = bitmap.samplesPerPixel
        var opaque = 0
        for row in 0..<bitmap.pixelsHigh {
            for column in 0..<bitmap.pixelsWide
            where data[row * bitmap.bytesPerRow + column * samples + samples - 1] > 200 {
                opaque += 1
            }
        }
        return Picture(
            bytes: Data(bytes: data, count: bitmap.bytesPerRow * bitmap.pixelsHigh),
            opaquePixels: opaque)
    }

    private struct Page: View {
        let model: MascotStageModel
        let state: RafuMascotState
        let level: RafuMotionLevel
        let gateOpen: Bool
        let contrast: ColorSchemeContrast
        let showsVector: Bool
        let strip: RafuMascotStrip?
        let clock: HandClock

        var body: some View {
            Group {
                if showsVector {
                    RafuMascotView(
                        state: state, engaged: strip == nil, size: strip == nil ? 88 : 20,
                        claimBounce: { _ in false })
                } else {
                    RafuMascotYarnView(
                        state: state, size: strip == nil ? 88 : 20, strip: strip, clock: clock)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rafuTheme(model.theme)
            .environment(\.rafuMotionLevel, level)
            .environment(\.rafuMotionAllowed, level.allowsLoop(gateOpen: gateOpen))
            // `colorSchemeContrast` has no setter. The high contrast appearance
            // of a window does not change it.
            .environment(\._colorSchemeContrast, contrast)
        }
    }
}
