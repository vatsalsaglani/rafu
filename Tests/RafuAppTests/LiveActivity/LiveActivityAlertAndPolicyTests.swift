import Foundation
import RafuCore
import RafuWidgetShared
import Testing

@testable import RafuApp

// Alerts (a new request, a finished agent, a ready summary; at most one in
// 10 s), the agent runs feed, and the pure policy.

@MainActor
private final class RowsBox {
    var rows: [NotchAgentRow] = []
}

@MainActor
private func agentRow(_ id: UUID, _ phase: NotchAgentPhase, cli: ConductorCLIID = .codex)
    -> NotchAgentRow
{
    NotchAgentRow(id: id, title: "rafu · tests", cli: cli, phase: phase, windowID: UUID())
}

@MainActor
@Suite("Live Activity alerts")
struct LiveActivityAlertTests {
    @Test("A new request alerts once, without its text")
    func requestAlert() async {
        let fixture = RequestFeedFixture()
        let harness = LiveActivityHarness(
            feeds: [fixture.feed, fakeUsageFeed(percent: 5)], clock: fixture.clock)
        await harness.controller.launch()
        fixture.open(CanvasAgentRequest(kind: .command, command: "rm -rf build"))
        await harness.controller.waitUntilSent()
        let alert = harness.backend.updates.last?.alert
        #expect(alert?.title == "Claude Code needs you")
        #expect(alert?.body.contains("build") == false)
        #expect(alert?.title.contains("build") == false)

        fixture.clock.advance(by: 1)
        fixture.feed.refresh()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.compactMap(\.alert).count == 1)
    }

    @Test("A finished agent alerts and shows Done for 60 seconds")
    func finishedAlert() async {
        let box = RowsBox()
        let id = UUID()
        box.rows = [agentRow(id, .working)]
        let clock = LiveActivityTestClock()
        let feed = LiveActivityRunsFeed(rows: { box.rows }, clock: clock)
        let harness = LiveActivityHarness(feeds: [feed], clock: clock)
        await harness.controller.launch()
        #expect(harness.controller.current?.scene == .agents)

        clock.advance(by: 30)
        box.rows = [agentRow(id, .replyReady)]
        feed.refresh()
        await harness.controller.waitUntilSent()
        let update = harness.backend.updates.last
        #expect(
            update?.alert
                == RafuActivityPresentation.finishedAlert(
                    agentID: "codex", terminalTitle: "rafu · tests"))
        #expect(update?.state.runs?.finished == "codex")
        #expect(update?.state.runs?.rows.first?.phase == .done)
        #expect(update?.state.runs?.rows.first?.since == clock.now)

        clock.advance(by: 61)
        await harness.controller.waitUntilSent()
        #expect(harness.controller.current?.runs?.finished == nil)
        #expect(harness.controller.current?.scene == .idle)
    }

    @Test("A ready summary alerts with no title, for 60 seconds")
    func summaryAlert() async {
        let link = LiveActivityMeetingLink()
        let session = MeetingsSessionModel()
        session.liveTitle = "Board meeting"
        link.attach(session)
        let clock = LiveActivityTestClock()
        let feed = LiveActivityMeetingFeed(link: link, clock: clock)
        let harness = LiveActivityHarness(feeds: [feed], clock: clock)
        await harness.controller.launch()
        let meeting = MeetingID()

        session.summaryStates = [meeting: .generating]
        feed.refresh()
        #expect(harness.controller.current?.scene == .idle)
        session.summaryStates = [meeting: .ready]
        feed.refresh()
        await harness.controller.waitUntilSent()
        let update = harness.backend.updates.last
        #expect(update?.alert == RafuActivityPresentation.summaryReadyAlert)
        #expect(update?.state.meeting?.summaryReady == true)
        #expect(update?.alert?.body.isEmpty == true)

        clock.advance(by: 61)
        #expect(harness.controller.current?.scene == .idle)
    }

    @Test("A summary that was already ready does not alert")
    func knownSummaryDoesNotAlert() async {
        let link = LiveActivityMeetingLink()
        let session = MeetingsSessionModel()
        link.attach(session)
        let clock = LiveActivityTestClock()
        let feed = LiveActivityMeetingFeed(link: link, clock: clock)
        let harness = LiveActivityHarness(feeds: [feed], clock: clock)
        await harness.controller.launch()
        session.summaryStates = [MeetingID(): .ready]
        feed.refresh()
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.isEmpty)
    }

    @Test("At most one alert in 10 seconds")
    func rateLimit() async {
        let feed = FakeActivityFeed(.agents, content: true)
        var count = 1
        feed.write = { state in
            state.runs = .init(
                rows: (0..<count).map { _ in
                    .init(agentID: "codex", terminalTitle: "", phase: .working, since: .distantPast)
                })
        }
        let harness = LiveActivityHarness(feeds: [feed])
        await harness.controller.launch()
        let alert = RafuActivityAlert(title: "Codex finished", body: "")

        // Each update is sent before the next one, so the newest-wins rule
        // does not merge them.
        count = 2
        feed.fire(alert)
        await harness.controller.waitUntilSent()
        harness.clock.advance(by: 5)
        count = 3
        feed.fire(alert)
        await harness.controller.waitUntilSent()
        harness.clock.advance(by: 6)
        count = 4
        feed.fire(alert)
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.map { $0.alert != nil } == [true, false, true])
    }

    @Test("An alert about a state that is not on screen is dropped")
    func offSceneAlert() async {
        let request = FakeActivityFeed(.request, content: false)
        let runs = FakeActivityFeed(.agents, content: true)
        runs.write = { state in
            state.runs = .init(rows: [
                .init(agentID: "codex", terminalTitle: "", phase: .working, since: .distantPast)
            ])
        }
        let harness = LiveActivityHarness(feeds: [request, runs])
        await harness.controller.launch()
        runs.write = { state in
            state.runs = .init(
                rows: [
                    .init(agentID: "codex", terminalTitle: "", phase: .waiting, since: .distantPast)
                ], finished: "codex")
        }
        request.fire(RafuActivityAlert(title: "Claude Code needs you", body: ""))
        await harness.controller.waitUntilSent()
        #expect(harness.backend.updates.allSatisfy { $0.alert == nil })
    }
}

@MainActor
@Suite("Live Activity agent runs feed")
struct LiveActivityRunsFeedTests {
    @Test("At most four rows, working first, fixed words, no stopped agent")
    func rows() {
        let box = RowsBox()
        box.rows =
            [agentRow(UUID(), .replyReady), agentRow(UUID(), .stopped)]
            + (0..<4).map { _ in agentRow(UUID(), .working, cli: .claudeCode) }
        let feed = LiveActivityRunsFeed(rows: { box.rows }, clock: LiveActivityTestClock())
        feed.refresh()
        let part = feed.part(now: Date())
        #expect(part.rows.count == 4)
        #expect(part.rows.allSatisfy { $0.phase == .working })
        #expect(LiveActivityRunsFeed.phase(.needsYou) == .waiting)
        #expect(LiveActivityRunsFeed.phase(.idle) == .waiting)
        #expect(LiveActivityRunsFeed.phase(.replyReady) == .done)
        #expect(LiveActivityRunsFeed.phase(.stopped) == nil)
        #expect(LiveActivityRunsFeed.phase(.background(2)) == .background)
    }

    @Test("Work in the background keeps its start time, and its end is the end of the agent")
    func background() {
        let box = RowsBox()
        let id = UUID()
        let clock = LiveActivityTestClock()
        let feed = LiveActivityRunsFeed(rows: { box.rows }, clock: clock)
        var alerts = 0
        feed.start { if $0 != nil { alerts += 1 } }
        defer { feed.stop() }
        box.rows = [agentRow(id, .background(2))]
        feed.refresh()
        let start = feed.part(now: clock.now).rows.first?.since
        clock.advance(by: 10)
        box.rows = [agentRow(id, .background(1))]
        feed.refresh()
        #expect(feed.part(now: clock.now).rows.first?.since == start)
        #expect(feed.hasContent(now: clock.now) && alerts == 0)
        box.rows = [agentRow(id, .replyReady)]
        feed.refresh()
        #expect(alerts == 1)
    }

    @Test("Since: the last hook event at first sight, then each phase change")
    func since() {
        let box = RowsBox()
        let id = UUID()
        let event = Date(timeIntervalSince1970: 1_799_999_000)
        box.rows = [
            NotchAgentRow(
                id: id, title: "t", cli: .codex, phase: .working, updatedAt: event,
                lastMessage: "secret text")
        ]
        let clock = LiveActivityTestClock()
        let feed = LiveActivityRunsFeed(rows: { box.rows }, clock: clock)
        feed.refresh()
        #expect(feed.part(now: clock.now).rows.first?.since == event)
        clock.advance(by: 10)
        box.rows = [agentRow(id, .needsYou)]
        feed.refresh()
        #expect(feed.part(now: clock.now).rows.first?.since == clock.now)
    }
}

@Suite("Live Activity policy")
struct LiveActivityPolicyTests {
    @Test("A Team ID and the metadata give buttons; each missing gives none")
    func controls() {
        #expect(
            RafuActivityPolicy.showsControls(teamIdentifier: "ABCDE12345", hasIntentsMetadata: true)
        )
        #expect(!RafuActivityPolicy.showsControls(teamIdentifier: nil, hasIntentsMetadata: true))
        #expect(!RafuActivityPolicy.showsControls(teamIdentifier: "", hasIntentsMetadata: true))
        #expect(
            !RafuActivityPolicy.showsControls(
                teamIdentifier: "ABCDE12345", hasIntentsMetadata: false))
    }

    @Test("Send timing: equal, usage-only, other changes, keep-alive")
    func sendTiming() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: 10, weekly: nil)
        ])
        let base = RafuActivityState(scene: .usage, usage: usage, writtenAt: start)
        var moreUsage = base
        moreUsage.usage = .init(agents: [
            .init(id: "claude", name: "Claude", session: 11, weekly: nil)
        ])
        var paged = base
        paged.page = 1
        let later = start.addingTimeInterval(5)

        #expect(
            RafuActivityPolicy.sendTiming(new: base, lastSent: nil, lastSentAt: nil, now: later)
                == .now)
        var rewritten = base
        rewritten.writtenAt = later
        #expect(
            RafuActivityPolicy.sendTiming(
                new: rewritten, lastSent: base, lastSentAt: start, now: later) == .skip)
        #expect(
            RafuActivityPolicy.sendTiming(
                new: moreUsage, lastSent: base, lastSentAt: start, now: later)
                == .at(start.addingTimeInterval(30)))
        #expect(
            RafuActivityPolicy.sendTiming(
                new: moreUsage, lastSent: base, lastSentAt: start, now: start.addingTimeInterval(30)
            ) == .now)
        #expect(
            RafuActivityPolicy.sendTiming(new: paged, lastSent: base, lastSentAt: start, now: later)
                == .now)
        #expect(
            RafuActivityPolicy.sendTiming(
                new: base, lastSent: base, lastSentAt: start, now: start.addingTimeInterval(15 * 60)
            ) == .now)
    }

    @Test("At most one alert in 10 seconds")
    func alertWindow() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(RafuActivityPolicy.allowsAlert(lastAlertAt: nil, now: start))
        #expect(
            !RafuActivityPolicy.allowsAlert(lastAlertAt: start, now: start.addingTimeInterval(9)))
        #expect(
            RafuActivityPolicy.allowsAlert(lastAlertAt: start, now: start.addingTimeInterval(10)))
    }

    @Test("Status texts name no internal word")
    func texts() {
        let statuses: [RafuLiveActivityStatus] = [
            .off, .unsupported, .notStaged, .allStatesOff, .idle, .waitingForRafu, .active, .ended,
            .endedAtQuit, .notAccepted(.visibility), .notAccepted(.visibility, retryFailed: true),
            .notAccepted(.denied), .notAccepted(.unsupportedTarget), .notAccepted(.tooMany),
            .notAccepted(.other("x")),
        ]
        for status in statuses {
            #expect(!status.text.contains("Canvas"))
            #expect(!status.text.contains("Conductor"))
        }
        #expect(RafuLiveActivityStatus.active.text == "Active")
        #expect(RafuLiveActivityStatus.ended.text == "Ended by macOS")
        #expect(RafuLiveActivityStatus.endedAtQuit.text == "Ended when Rafu tried to quit")
        #expect(RafuLiveActivityStatus.endedAtQuit.canStartAgain)
        #expect(
            RafuLiveActivityStatus.notAccepted(.visibility).text.contains("tries again"))
        let afterRetry = RafuLiveActivityStatus.notAccepted(.visibility, retryFailed: true)
        #expect(afterRetry.text.hasSuffix("Use Start Again."))
        #expect(!afterRetry.text.contains("tries again"))
        #expect(afterRetry.canStartAgain)
        #expect(RafuLiveActivityStatus.notAccepted(.denied).text.hasPrefix("Not accepted: "))
        #expect(RafuLiveActivityStatus.off.text.isEmpty)
    }

    @MainActor
    @Test("Settings read the keys and their defaults")
    func settingsDefaults() {
        let defaults = UserDefaults(suiteName: TestDefaultsSuite.name("liveActivity"))!
        var settings = RafuLiveActivitySettings(defaults: defaults, observesDefaults: false)
        #expect(!settings.isEnabled)
        #expect(settings.scenes == .default)
        #expect(settings.showsRequestText)

        var changes = 0
        settings.onChange = { changes += 1 }
        defaults.set(true, forKey: "liveActivity.enabled")
        defaults.set(false, forKey: "liveActivity.showsRequestText")
        defaults.set(Data("not json".utf8), forKey: "liveActivity.scenes")
        settings.reload()
        settings.reload()
        #expect(changes == 1)
        #expect(settings.isEnabled)
        #expect(!settings.showsRequestText)
        #expect(settings.scenes == .default)

        var scenes = RafuActivitySceneSettings.default
        scenes.moveDown(.request)
        defaults.set(scenes.encoded(), forKey: "liveActivity.scenes")
        settings = RafuLiveActivitySettings(defaults: defaults, observesDefaults: false)
        #expect(settings.scenes.order.first == .meeting)
    }
}
