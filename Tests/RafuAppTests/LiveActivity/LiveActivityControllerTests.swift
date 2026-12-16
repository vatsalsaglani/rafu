import Foundation
import RafuWidgetShared
import Testing

@testable import RafuApp

// The Live Activity controller with a fake backend and a hand-moved clock:
// lifecycle, start rules, sending and throttle, quit.

@MainActor
private func runsFeed(working: Int = 0) -> FakeActivityFeed {
    let feed = FakeActivityFeed(.agents)
    setRuns(feed, working: working)
    return feed
}

@MainActor
private func setRuns(_ feed: FakeActivityFeed, working: Int) {
    feed.content = working > 0
    feed.write = { state in
        state.runs = RafuActivityState.RunsPart(
            rows: (0..<working).map { index in
                .init(
                    agentID: "codex", terminalTitle: "Terminal \(index)", phase: .working,
                    since: Date(timeIntervalSince1970: 1_799_999_000))
            })
    }
}

@MainActor
@Suite("Live Activity controller: lifecycle")
struct LiveActivityControllerLifecycleTests {
    @Test("Launch ends old activities before the first start")
    func staleActivitiesEndFirst() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 40)])
        await harness.controller.launch()
        #expect(harness.backend.events.first == .endAll)
        #expect(harness.backend.starts.count == 1)
        #expect(harness.backend.starts.first?.scene == .usage)
        #expect(harness.controller.status == .active)
    }

    @Test("With the switch off, launch only ends old activities")
    func switchOffStartsNothing() async {
        let usage = fakeUsageFeed(percent: 40)
        let harness = LiveActivityHarness(feeds: [usage], enabled: false)
        await harness.controller.launch()
        #expect(harness.backend.events == [.endAll])
        #expect(harness.controller.status == .off)
        #expect(!usage.isRunning)
    }

    @Test("Without quiet face: the resolver starts and ends the activity")
    func resolverStartsAndEnds() async {
        let runs = runsFeed()
        let harness = LiveActivityHarness(feeds: [runs], keepsAliveWhenIdle: false)
        await harness.controller.launch()
        #expect(harness.backend.startAttempts == 0)
        #expect(harness.controller.status == .idle)

        setRuns(runs, working: 1)
        runs.fire()
        #expect(harness.backend.starts.map(\.scene) == [.agents])

        setRuns(runs, working: 0)
        runs.fire()
        await harness.controller.waitUntilSent()
        #expect(!harness.backend.hasActivity)
        #expect(harness.controller.current == nil)
    }

    @Test("With the quiet face: no content starts the idle scene")
    func quietFaceWithoutContent() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(), fakeUsageFeed()])
        await harness.controller.launch()
        #expect(harness.backend.starts.map(\.scene) == [.idle])
    }

    @Test("All states off, or the switch off, ends the activity")
    func settingsEndTheActivity() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 10)])
        await harness.controller.launch()
        #expect(harness.backend.hasActivity)
        harness.settings.updateScenes { scenes in
            for kind in RafuActivityScene.Kind.choosable { scenes.setOn(false, for: kind) }
        }
        #expect(harness.controller.status == .allStatesOff)
        #expect(harness.controller.current == nil)

        harness.settings.setScenes(.default)
        #expect(harness.backend.starts.count == 2)
        harness.settings.setEnabled(false)
        #expect(harness.controller.status == .off)
        #expect(harness.controller.current == nil)
    }

    @Test("A state that is off sends no part")
    func usageOffSendsNoUsage() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 10), runsFeed(working: 1)])
        harness.settings.updateScenes { $0.setOn(false, for: .usage) }
        await harness.controller.launch()
        #expect(harness.backend.starts.first?.scene == .agents)
        #expect(harness.backend.starts.first?.usage == nil)
    }
}

@MainActor
@Suite("Live Activity controller: start rules")
struct LiveActivityControllerStartTests {
    @Test("A refused start shows the reason and is not tried again")
    func requestErrorDoesNotRetry() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        harness.backend.startFailures = [.denied]
        await harness.controller.launch()
        #expect(harness.controller.status == .notAccepted(.denied))
        #expect(harness.controller.status.canStartAgain)

        setRuns(runs, working: 2)
        runs.fire()
        harness.controller.appDidBecomeActive()
        #expect(harness.backend.startAttempts == 1)

        harness.controller.startAgain()
        #expect(harness.backend.starts.count == 1)
        #expect(harness.controller.status == .active)
    }

    @Test("Not the front app: waits, then starts on the next activation")
    func waitsForTheFrontApp() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)], front: false)
        await harness.controller.launch()
        #expect(harness.backend.startAttempts == 0)
        #expect(harness.controller.status == .waitingForRafu)

        harness.front.isFront = true
        harness.controller.appDidBecomeActive()
        #expect(harness.backend.starts.count == 1)
        harness.controller.appDidBecomeActive()
        #expect(harness.backend.startAttempts == 1)
    }

    @Test("A visibility failure is tried once more on activation, not in a loop")
    func visibilityRetriesOnce() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)])
        harness.backend.startFailures = [.visibility, .visibility]
        await harness.controller.launch()
        #expect(harness.controller.status == .notAccepted(.visibility))

        harness.controller.appDidBecomeActive()
        #expect(harness.backend.startAttempts == 2)
        // No retry follows, so the status points to "Start Again".
        #expect(harness.controller.status == .notAccepted(.visibility, retryFailed: true))
        #expect(harness.controller.statusText.hasSuffix("Use Start Again."))
        #expect(harness.controller.canStartAgain)
        harness.controller.appDidBecomeActive()
        #expect(harness.backend.startAttempts == 2)
    }

    @Test("An end by macOS or the user is not followed by a new start")
    func dismissalDoesNotRestart() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        await harness.controller.launch()
        harness.backend.endBySystem()
        #expect(harness.controller.status == .ended)
        #expect(!runs.isRunning)

        runs.fire()
        harness.controller.appDidBecomeActive()
        harness.settings.setShowsRequestText(!harness.settings.showsRequestText)
        #expect(harness.backend.starts.count == 1)

        harness.controller.startAgain()
        #expect(harness.backend.starts.count == 2)
        #expect(harness.controller.status == .active)
    }
}

@MainActor
@Suite("Live Activity controller: sending")
struct LiveActivityControllerSendingTests {
    @Test("Equal content sends nothing")
    func equalStateSendsNothing() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        await harness.controller.launch()
        harness.clock.advance(by: 5)
        runs.fire()
        runs.fire()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.isEmpty)
    }

    @Test("The newest state wins while an update is on its way")
    func latestWins() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        await harness.controller.launch()
        harness.backend.holdsUpdates = true

        setRuns(runs, working: 2)
        runs.fire()
        await harness.backend.nextUpdate()
        setRuns(runs, working: 3)
        runs.fire()
        setRuns(runs, working: 4)
        runs.fire()
        harness.backend.releaseUpdates()
        await harness.controller.waitUntilSent()

        #expect(harness.backend.updates.map { $0.state.runs?.workingCount } == [2, 4])
    }

    @Test("A page tab during a usage update keeps both")
    func pageStepKeepsUsage() async {
        let usage = fakeUsageFeed(percent: 10)
        let harness = LiveActivityHarness(feeds: [usage])
        await harness.controller.launch()
        harness.backend.holdsUpdates = true
        harness.clock.advance(by: 31)

        setUsage(usage, percent: 50)
        usage.fire()
        await harness.backend.nextUpdate()
        let stepped = await harness.controller.perform(.showPage(1))
        harness.backend.releaseUpdates()
        await harness.controller.waitUntilSent()

        #expect(stepped)
        let last = harness.backend.updates.last?.state
        #expect(last?.page == 1)
        #expect(last?.usage?.agents.first?.session == 50)
    }

    @Test("Usage-only changes go at most once in 30 seconds")
    func usageThrottle() async {
        let usage = fakeUsageFeed(percent: 10)
        let harness = LiveActivityHarness(feeds: [usage])
        await harness.controller.launch()

        setUsage(usage, percent: 20)
        usage.fire()
        harness.clock.advance(by: 10)
        setUsage(usage, percent: 30)
        usage.fire()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.isEmpty)

        harness.clock.advance(by: 20)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.map { $0.state.usage?.agents.first?.session } == [30])
    }

    @Test("A scene change is sent at once, also inside the usage interval")
    func sceneChangeIsImmediate() async {
        let usage = fakeUsageFeed(percent: 10)
        let runs = runsFeed()
        let harness = LiveActivityHarness(feeds: [usage, runs])
        await harness.controller.launch()
        setRuns(runs, working: 1)
        runs.fire()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.map(\.state.scene) == [.agents])
    }

    @Test("The name beside the mascot: none by default, sent at once when it changes")
    func wordmarkFollowsTheSetting() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        await harness.controller.launch()
        #expect(harness.backend.starts.first?.wordmark == nil)

        harness.settings.setNameStyle(.gujarati)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.last?.state.wordmark == "રફૂ")

        harness.settings.setNameStyle(.custom)
        harness.settings.setCustomName("Rafu")
        await harness.controller.waitUntilSent()
        #expect(harness.settings.wordmark == "Ra")
        #expect(harness.backend.updates.last?.state.wordmark == "Ra")

        harness.settings.setNameStyle(.off)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.last?.state.wordmark == nil)
    }

    @Test("The same state goes again after 15 minutes")
    func keepAlive() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)])
        await harness.controller.launch()
        harness.clock.advance(by: 14 * 60)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.isEmpty)
        harness.clock.advance(by: 60)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.count == 1)
        harness.clock.advance(by: 15 * 60)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.count == 2)
    }

    @Test("Only the usage scene has a stale date")
    func staleDate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = RafuActivityState(scene: .usage, writtenAt: now)
        #expect(RafuActivityPolicy.staleDate(for: usage) == now.addingTimeInterval(20 * 60))
        for scene in [RafuActivityScene.Kind.request, .meeting, .agents, .idle] {
            #expect(RafuActivityPolicy.staleDate(for: .init(scene: scene, writtenAt: now)) == nil)
        }
    }
}

/// A usage feed with `count` agents.
@MainActor
private func usageFeed(agents count: Int) -> FakeActivityFeed {
    FakeActivityFeed(.usage, content: true) { state in
        state.usage = RafuActivityState.UsagePart(
            agents: (0..<count).map { index in
                .init(id: "agent\(index)", name: "Agent \(index)", session: 10, weekly: 10)
            })
    }
}

@MainActor
@Suite("Live Activity controller: page tabs")
struct LiveActivityControllerPageTabTests {
    @Test("A page tab shows its page")
    func showsPage() async {
        let harness = LiveActivityHarness(feeds: [usageFeed(agents: 3)])
        await harness.controller.launch()
        #expect(harness.controller.current?.pageCount == 4)
        #expect(await harness.controller.perform(.showPage(2)))
        await harness.controller.waitUntilSent()
        #expect(harness.controller.current?.page == 2)
        #expect(harness.backend.updates.last?.state.page == 2)
    }

    @Test("A tab past the last page does nothing")
    func pagePastTheEnd() async {
        let harness = LiveActivityHarness(feeds: [usageFeed(agents: 2)])
        await harness.controller.launch()
        #expect(await harness.controller.perform(.showPage(1)))
        await harness.controller.waitUntilSent()
        #expect(!(await harness.controller.perform(.showPage(4))))
        await harness.controller.waitUntilSent()
        #expect(harness.controller.current?.page == 1)
    }

    @Test("A page tab does nothing while another scene is on screen")
    func otherScene() async {
        let harness = LiveActivityHarness(feeds: [usageFeed(agents: 3), runsFeed(working: 1)])
        await harness.controller.launch()
        #expect(harness.controller.current?.scene == .agents)
        #expect(!(await harness.controller.perform(.showPage(1))))
        await harness.controller.waitUntilSent()
        #expect(harness.controller.current?.page == 0)
    }
}

@MainActor
@Suite("Live Activity controller: quit")
struct LiveActivityControllerQuitTests {
    @Test("Quit returns within the limit when the end hangs, and nothing follows")
    func quitWithinLimit() async {
        let runs = runsFeed(working: 1)
        let harness = LiveActivityHarness(feeds: [runs])
        await harness.controller.launch()
        #expect(harness.controller.needsEndAtQuit)
        harness.backend.endHangs = true

        await harness.controller.endForQuit(limit: .milliseconds(20))
        #expect(harness.backend.ends == 1)
        #expect(!harness.controller.needsEndAtQuit)

        setRuns(runs, working: 2)
        runs.fire()
        harness.controller.appDidBecomeActive()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.isEmpty)
        #expect(harness.backend.starts.count == 1)
        harness.backend.releaseEnd()
    }

    @Test("After a cancelled quit, a Settings change brings the activity back")
    func cancelledQuitResumesOnSettings() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)], enabled: false)
        await harness.controller.launch()
        await harness.controller.endForQuit()
        harness.settings.setEnabled(true)
        #expect(harness.backend.starts.count == 1)
        #expect(harness.controller.status == .active)
    }

    @Test("A cancelled quit shows its own status, and Start Again starts")
    func cancelledQuitStatus() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)])
        await harness.controller.launch()
        await harness.controller.endForQuit()
        #expect(harness.controller.status == .endedAtQuit)
        #expect(harness.controller.statusText == "Ended when Rafu tried to quit")
        #expect(harness.controller.canStartAgain)

        harness.controller.startAgain()
        #expect(harness.backend.starts.count == 2)
        #expect(harness.controller.status == .active)
    }

    @Test("Quit waits for an end that is already in progress")
    func quitWaitsForEndInProgress() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)])
        await harness.controller.launch()
        harness.backend.endHangs = true
        harness.settings.setEnabled(false)
        #expect(!harness.backend.hasActivity)
        #expect(harness.controller.needsEndAtQuit)

        let quit = Task { @MainActor in
            await harness.controller.endForQuit(limit: .seconds(30))
        }
        // The end hangs, so the quit cannot have finished.
        for _ in 0..<20 { await Task.yield() }
        #expect(harness.controller.needsEndAtQuit)
        harness.backend.releaseEnd()
        await quit.value
        #expect(!harness.controller.needsEndAtQuit)
        #expect(harness.backend.ends == 1)
        // No activity was on screen at quit: the status stays "off".
        #expect(harness.controller.status == .off)
    }

    @Test("An end in progress that hangs keeps quit within the limit")
    func quitLimitCoversEndInProgress() async {
        let harness = LiveActivityHarness(feeds: [runsFeed(working: 1)])
        await harness.controller.launch()
        harness.backend.endHangs = true
        harness.settings.setEnabled(false)
        #expect(harness.controller.needsEndAtQuit)
        await harness.controller.endForQuit(limit: .milliseconds(20))
        #expect(harness.backend.ends == 1)
        harness.backend.releaseEnd()
        await harness.controller.waitUntilSent()
        #expect(!harness.controller.needsEndAtQuit)
    }

    @Test("Quit without an activity returns at once")
    func quitWithoutActivity() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed()], enabled: false)
        await harness.controller.launch()
        #expect(!harness.controller.needsEndAtQuit)
        await harness.controller.endForQuit()
        #expect(harness.backend.ends == 0)
    }
}
