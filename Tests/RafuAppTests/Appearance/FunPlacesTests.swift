import AppKit
import RafuCore
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

/// A window that never shows, with one view in it.
@MainActor
final class FunRig {
    let hosting: NSHostingView<AnyView>
    private let window: NSWindow

    init(width: CGFloat, height: CGFloat, _ content: some View) {
        hosting = NSHostingView(rootView: AnyView(content))
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window = NSWindow(
            contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hosting
    }

    func show(_ content: some View) { hosting.rootView = AnyView(content) }

    func bitmap(pixels: Int = 1) throws -> NSBitmapImageRep {
        hosting.layoutSubtreeIfNeeded()
        return try #require(PreviewRig.draw(hosting, pixels: pixels))
    }

    func picture() async throws -> Data {
        await PreviewRig.settle(hosting, 5)
        return try #require(try bitmap().representation(using: .png, properties: [:]))
    }

    /// Waits for `picture` to show, or with `isShown` false for another one,
    /// with a bound. A loaded Mac can need more than one layout turn.
    func waits(for picture: Data, isShown: Bool = true) async throws -> Bool {
        for _ in 0..<60 {
            if (try await self.picture() == picture) == isShown { return true }
        }
        return false
    }
}

@MainActor
private func themed(
    _ view: some View, fun: Bool, hold: Double = 600, motion: RafuMotionLevel = .off,
    theme: RafuTheme = RafuThemeCatalog.indigo
) -> some View {
    view
        .environment(\.funThreadHold, hold)
        .environment(\.rafuFunMode, fun)
        .environment(\.rafuMotionLevel, motion)
        .rafuStopsAnimations(motion == .off)
        .rafuTheme(theme)
        .environment(\.colorScheme, theme.colorScheme)
        .background(theme.palette.appBackground)
}

// MARK: - Motion

@Suite("Fun mode: one drawing that runs once")
struct FunThreadPlanTests {
    private func plan(_ level: RafuMotionLevel, reduceMotion: Bool = false) -> FunThreadPlan {
        FunThreadPlan(
            level: level, reduceMotion: reduceMotion, draw: 0.2, hold: 1, fade: 0.25)
    }

    @Test("Full draws the thread; Calm only fades; Off does not move")
    func levels() {
        #expect(plan(.full).draw == 0.2)
        #expect(plan(.full).fadeIn == 0)
        #expect(plan(.calm).draw == 0)
        #expect(plan(.calm).fadeIn == FunThreadPlan.shortFade)
        #expect(plan(.off).draw == 0)
        #expect(plan(.off).fadeIn == 0 && plan(.off).fadeOut == 0)
    }

    @Test("Reduce Motion gives the Calm form")
    func reduceMotion() {
        #expect(plan(.full, reduceMotion: true) == plan(.calm))
        #expect(plan(.off, reduceMotion: true) == plan(.off))
    }

    @Test("A drawing tells its owner when it has ended")
    @MainActor
    func ended() async throws {
        var isEnded = false
        let rig = FunRig(
            width: 40, height: 40,
            FunThread(draw: 0.2, hold: 0.05, fade: 0.05, ended: { isEnded = true }) { _ in
                Color.red
            })
        for _ in 0..<60 where !isEnded { await PreviewRig.settle(rig.hosting, 5) }
        #expect(isEnded)
    }

    @Test("Each level shows the result and has an end")
    func end() {
        for level in RafuMotionLevel.allCases {
            #expect(plan(level).hold == 1)
            #expect(plan(level).lifetime.isFinite && plan(level).lifetime < 3)
        }
    }
}

// MARK: - Rev counter

@Suite("Fun mode: the usage ring as a rev counter", .serialized)
@MainActor
struct UsageRevCounterTests {
    @Test("The needle sweeps the scale and the red zone starts at the warning level")
    func angles() {
        #expect(UsageRevCounterMath.angle(of: 0) == -135)
        #expect(UsageRevCounterMath.angle(of: 0.5) == 0)
        #expect(UsageRevCounterMath.angle(of: 1) == 135)
        #expect(UsageRevCounterMath.angle(of: 1.4) == 135)
        #expect(UsageRevCounterMath.angle(of: -1) == -135)
        #expect(UsageRevCounterMath.redFrom == UsageLevelThresholds.high / 100)
    }

    @Test("Two windows at one percent have needles of different lengths")
    func lengths() {
        let lengths = (0..<3).map { UsageRevCounterMath.needleLength($0, radius: 40) }
        #expect(lengths[0] > lengths[1] && lengths[1] > lengths[2])
    }

    private func arc(_ fraction: Double?) -> RafuProgressRing.Arc {
        .init(fraction: fraction, color: .orange)
    }

    @Test("A window with no percent has no needle")
    func absent() async throws {
        func counter(_ arcs: [RafuProgressRing.Arc]) -> some View {
            themed(UsageRevCounter(arcs: arcs, size: 92), fun: true)
        }
        let rig = FunRig(width: 92, height: 92, counter([]))
        let empty = try await rig.picture()
        rig.show(counter([arc(nil)]))
        #expect(try await rig.picture() == empty)
        rig.show(counter([arc(0.4)]))
        #expect(try await rig.picture() != empty)
    }

    private func title(fun: Bool) -> some View {
        themed(
            TerminalTitleUsageRings(
                value: .init(
                    fiveHourUsedPercent: 62, weeklyUsedPercent: 35, terminalSharePercent: 20),
                layout: .rings,
                ink: .settings(theme: RafuThemeCatalog.indigo)),
            fun: fun)
    }

    private func cluster(fun: Bool) throws -> some View {
        let cluster = try #require(
            UsageRingClusterBuilder.make(
                windows: [.init(label: "5h", percent: 62, tokens: nil, resetsAt: nil)],
                observedAt: nil, mode: .used, displayName: "Claude", now: .now))
        return themed(
            UsageRingClusterView(
                cluster: cluster, ink: .settings(theme: RafuThemeCatalog.indigo), compact: false),
            fun: fun)
    }

    @Test("The title bar marks and the usage card change only with Fun mode on")
    func onAndOff() async throws {
        let marks = FunRig(width: 80, height: 24, title(fun: false))
        let off = try await marks.picture()
        marks.show(title(fun: true))
        #expect(try await marks.picture() != off)
        marks.show(title(fun: false))
        #expect(try await marks.picture() == off)

        let card = FunRig(width: 260, height: 100, try cluster(fun: false))
        let plain = try await card.picture()
        card.show(try cluster(fun: true))
        #expect(try await card.picture() != plain)
        card.show(try cluster(fun: false))
        #expect(try await card.picture() == plain)
    }
}

// MARK: - Commit

@Suite("Fun mode: the sewn check mark of a commit", .serialized)
@MainActor
struct CommitStitchTests {
    @Test("Only a new commit sews, and only in Fun mode")
    func rule() {
        #expect(CommitStitch.sews(funMode: true, oldCount: 0, newCount: 1))
        #expect(!CommitStitch.sews(funMode: false, oldCount: 0, newCount: 1))
        #expect(!CommitStitch.sews(funMode: true, oldCount: 1, newCount: 1))
        #expect(CommitStitch.drawSeconds == 0.2)
    }

    private func git(_ arguments: [String], at root: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    private func repository() async throws -> (URL, WorkspaceSession) {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "rafu-fun-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"], at: root)
        try git(["config", "user.name", "Rafu Tests"], at: root)
        try git(["config", "user.email", "rafu-tests@example.invalid"], at: root)
        try git(["config", "commit.gpgsign", "false"], at: root)
        try git(["config", "core.hooksPath", "/dev/null"], at: root)
        try Data("thread\n".utf8).write(to: root.appending(path: "a.txt"))
        let session = WorkspaceSession()
        session.descriptor = WorkspaceDescriptor(
            displayName: "Fun", location: .local(LocalWorkspaceReference(path: root.path)))
        await session.refreshGit()
        return (root, session)
    }

    @Test("A commit that Git makes counts once; a commit that fails does not")
    func successAndFailure() async throws {
        let (root, session) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }

        session.gitCommitMessage = "Nothing is staged"
        await session.commit()
        #expect(session.gitCommitSuccessCount == 0)
        #expect(session.gitCommitMessage == "Nothing is staged")

        await session.stageAll()
        await session.commit()
        #expect(session.gitCommitSuccessCount == 1)

        session.gitCommitMessage = "Nothing is left"
        await session.commit()
        #expect(session.gitCommitSuccessCount == 1)
    }

    @Test("The check mark shows after a commit, goes away, and is not there with Fun mode off")
    func composer() async throws {
        for fun in [true, false] {
            let (root, session) = try await repository()
            defer { try? FileManager.default.removeItem(at: root) }
            await session.stageAll()
            session.gitCommitMessage = "Sew one mark"
            func panel(hold: Double) -> some View {
                themed(
                    VStack(spacing: 0) {
                        Color.clear
                        GitCommitComposerView(session: session)
                    }, fun: fun, hold: hold)
            }
            // The mark of this run stays, however long the commit takes.
            let rig = FunRig(width: 260, height: 200, panel(hold: 600))
            _ = try await rig.picture()
            // A tree with no change and no message: the composer is gone.
            let blank = try await FunRig(
                width: 260, height: 200, themed(Color.clear, fun: fun)
            ).picture()

            await session.commit()
            try #require(session.gitCommitSuccessCount == 1)
            guard fun else {
                #expect(try await rig.waits(for: blank), "with Fun mode off the panel is as today")
                continue
            }
            #expect(try await rig.waits(for: blank, isShown: false), "the sewn check mark shows")

            // The next commit sews again. This one has a short hold, and ends.
            rig.show(panel(hold: 0))
            try Data("needle\n".utf8).write(to: root.appending(path: "b.txt"))
            await session.refreshGit()
            await session.stageAll()
            session.gitCommitMessage = "Sew one more"
            await session.commit()
            try #require(session.gitCommitSuccessCount == 2)
            #expect(try await rig.waits(for: blank), "and it has an end")
        }
    }
}

// MARK: - Card stitch

@Suite("Fun mode: one stitch when a long turn ends", .serialized)
@MainActor
struct CanvasTurnStitchTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private let long = CanvasTurnClock.longTurnSeconds

    /// Feeds statuses to one clock, each at a time in seconds.
    private func stitches(_ steps: [(AgentCardStatus?, TimeInterval)]) -> Int {
        var clock = CanvasTurnClock()
        clock.seed(nil, remembered: nil, now: start)
        return steps.count { status, time in
            clock.observe(status, now: start.addingTimeInterval(time))
        }
    }

    @Test("A long turn that ends as done sews one time")
    func longTurn() {
        #expect(stitches([(.working, 0), (.doneUnread, long), (.done, long + 5)]) == 1)
        #expect(stitches([(.working, 0), (.done, long), (.doneUnread, long + 1)]) == 1)
    }

    @Test("A short turn, a failed turn and an agent that stops do not sew")
    func noStitch() {
        #expect(stitches([(.working, 0), (.done, long - 1)]) == 0)
        #expect(stitches([(.working, 0), (.failed, long)]) == 0)
        #expect(stitches([(.working, 0), (.stopped, long), (.done, long + 1)]) == 0)
        #expect(stitches([(.done, long)]) == 0)
    }

    @Test("A turn with work in the background ends when that work ends")
    func background() {
        #expect(stitches([(.working, 0), (.background(1), 5), (.doneUnread, long)]) == 1)
        #expect(stitches([(.working, 0), (.background(1), long)]) == 0)
    }

    @Test("A question to the person does not restart the turn or end it")
    func question() {
        #expect(
            stitches([(.working, 0), (.needsYou(.approval), 50), (.working, 55), (.done, long)])
                == 1)
        // A wait that nothing answers reads as done later. No turn ended.
        #expect(stitches([(.working, 0), (.needsYou(.approval), 5), (.done, 400)]) == 0)
    }

    @Test("A card that shows again keeps the start of its turn")
    func remembered() {
        var clock = CanvasTurnClock()
        clock.seed(.working, remembered: start, now: start.addingTimeInterval(long - 5))
        let sews = clock.observe(.done, now: start.addingTimeInterval(long))
        #expect(sews)
        // A turn that ended while the card was away does not sew.
        clock.seed(.done, remembered: start, now: start.addingTimeInterval(long))
        #expect(clock.start == nil)
        let later = clock.observe(.doneUnread, now: start.addingTimeInterval(long))
        #expect(!later)
    }

    private func border(
        _ status: AgentCardStatus, card: CanvasCardID, fun: Bool, hold: Double = 600
    ) -> some View {
        themed(
            CanvasCardBorder(
                look: .init(), status: status, cli: nil,
                palette: .of(RafuThemeCatalog.indigo), increaseContrast: false,
                strongBorder: .gray
            )
            .environment(\.canvasStitchCard, card)
            .padding(16),
            fun: fun, hold: hold)
    }

    /// The border after a turn of `turnSeconds` ended, and the border at rest.
    private func ended(
        turnSeconds: TimeInterval, fun: Bool, hold: Double = 600
    ) async throws -> (rig: FunRig, rest: Data) {
        let card = CanvasCardID()
        CanvasTurnMemory.starts[card] = Date.now.addingTimeInterval(-turnSeconds)
        let rig = FunRig(
            width: 260, height: 120, border(.working, card: card, fun: fun, hold: hold))
        _ = try await rig.picture()
        let rest = try await FunRig(
            width: 260, height: 120, border(.done, card: card, fun: false)
        ).picture()
        rig.show(border(.done, card: card, fun: fun, hold: hold))
        CanvasTurnMemory.starts[card] = nil
        return (rig, rest)
    }

    @Test("The border of a card sews after a long turn only, in Fun mode only, and ends")
    func border() async throws {
        let sewn = try await ended(turnSeconds: long + 30, fun: true)
        #expect(try await sewn.rig.waits(for: sewn.rest, isShown: false), "the stitch shows")

        let short = try await ended(turnSeconds: 5, fun: true)
        #expect(try await short.rig.picture() == short.rest, "a short turn")
        let off = try await ended(turnSeconds: long + 30, fun: false)
        #expect(try await off.rig.picture() == off.rest, "Fun mode off")

        let brief = try await ended(turnSeconds: long + 30, fun: true, hold: 0)
        #expect(try await brief.rig.waits(for: brief.rest), "the stitch ends")
    }
}
