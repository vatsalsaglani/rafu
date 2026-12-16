import Foundation
import RafuCore
import RafuWidgetShared
import Testing

@testable import RafuApp

// Island buttons through the controller: a request answer goes through
// `AgentRequestStore.choose` only for the slot on screen, after the quiet
// time, with the request state on and buttons shown. Meeting buttons act
// only in the matching recorder state.

@MainActor
private struct RequestHarness {
    let fixture = RequestFeedFixture()
    let harness: LiveActivityHarness

    init(showsControls: Bool = true) {
        harness = LiveActivityHarness(
            feeds: [fixture.feed], showsControls: showsControls, clock: fixture.clock)
    }

    /// Launches, opens `request` and lets the quiet time pass.
    func show(_ request: CanvasAgentRequest, wait: TimeInterval = 0.6) async {
        await harness.controller.launch()
        fixture.open(request)
        fixture.clock.advance(by: wait)
    }

    func decision(_ request: CanvasAgentRequest) -> CanvasAgentRequestDecision? {
        fixture.store.decision(for: fixture.terminal, key: request.key)
    }
}

@MainActor
@Suite("Live Activity island buttons: requests")
struct LiveActivityRequestIntentTests {
    @Test("The slot on screen answers through the store")
    func rightSlotAnswers() async {
        let setup = RequestHarness()
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        await setup.show(request)
        #expect(setup.harness.controller.current?.scene == .request)
        #expect(await setup.harness.controller.perform(.answer(.allow, slot: 0)))
        #expect(setup.decision(request) == .accept)
        #expect(setup.harness.controller.current?.request?.sending == true)
    }

    @Test("Deny and Allow for session map to their decisions")
    func otherAnswers() async {
        let deny = RequestHarness()
        let first = CanvasAgentRequest(kind: .command, command: "ls")
        await deny.show(first)
        #expect(await deny.harness.controller.perform(.answer(.deny, slot: 0)))
        #expect(deny.decision(first) == .decline)

        let session = RequestHarness()
        let second = CanvasAgentRequest(kind: .command, command: "ls")
        await session.show(second)
        #expect(await session.harness.controller.perform(.answer(.allowForSession, slot: 0)))
        #expect(session.decision(second) == .acceptForSession)
    }

    @Test("A wrong slot answers nothing")
    func wrongSlot() async {
        let setup = RequestHarness()
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        await setup.show(request)
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 1))))
        #expect(!(await setup.harness.controller.perform(.answer(.deny, slot: 2))))
        #expect(setup.decision(request) == nil)
    }

    @Test("A tap inside 0.5 s after the card came on screen answers nothing")
    func earlyTap() async {
        let setup = RequestHarness()
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        await setup.show(request, wait: 0.2)
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 0))))
        #expect(setup.decision(request) == nil)
        setup.fixture.clock.advance(by: 0.4)
        #expect(await setup.harness.controller.perform(.answer(.allow, slot: 0)))
    }

    @Test("A request turned off answers nothing")
    func requestsOff() async {
        let setup = RequestHarness()
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        await setup.show(request)
        setup.harness.settings.updateScenes { $0.setOn(false, for: .request) }
        #expect(setup.harness.controller.current?.request == nil)
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 0))))
        #expect(setup.decision(request) == nil)
    }

    @Test("A build without buttons answers nothing")
    func noControls() async {
        let setup = RequestHarness(showsControls: false)
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        await setup.show(request)
        #expect(!(await setup.harness.controller.perform(.answer(.deny, slot: 0))))
        #expect(setup.decision(request) == nil)
    }

    @Test("Allow on a card that offers no Allow answers nothing")
    func allowNotOffered() async {
        let setup = RequestHarness()
        let request = CanvasAgentRequest(
            kind: .command, command: String(repeating: "x", count: 200))
        await setup.show(request)
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 0))))
        #expect(setup.decision(request) == nil)
    }

    @Test("A new request in place restarts the quiet time and moves the slot")
    func newRequestInPlace() async {
        let setup = RequestHarness()
        let first = CanvasAgentRequest(
            kind: .command, command: "one", receivedAt: Date(timeIntervalSince1970: 1))
        await setup.show(first)
        setup.fixture.store.close(controllerID: setup.fixture.terminal, key: first.key)
        let second = CanvasAgentRequest(
            kind: .command, command: "two", receivedAt: Date(timeIntervalSince1970: 2))
        setup.fixture.open(second)
        #expect(setup.harness.controller.current?.request?.slot == 1)
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 0))))
        #expect(!(await setup.harness.controller.perform(.answer(.allow, slot: 1))))
        setup.fixture.clock.advance(by: 0.6)
        #expect(await setup.harness.controller.perform(.answer(.allow, slot: 1)))
        #expect(setup.decision(second) == .accept)
    }
}

@MainActor
private final class MeetingFixture {
    let link = LiveActivityMeetingLink()
    let session = MeetingsSessionModel()
    let clock = LiveActivityTestClock()
    var calls: [String] = []
    let feed: LiveActivityMeetingFeed

    init() {
        feed = LiveActivityMeetingFeed(link: link, clock: clock)
        link.attach(session)
        session.handlers.pause = { [unowned self] in self.calls.append("pause") }
        session.handlers.resume = { [unowned self] in self.calls.append("resume") }
        session.handlers.stop = { [unowned self] in self.calls.append("stop") }
        session.handlers.start = { [unowned self] _ in self.calls.append("start") }
    }

    func set(_ state: MeetingRecorderState, elapsed: TimeInterval = 0) {
        session.liveElapsed = elapsed
        session.recorderState = state
        feed.refresh()
    }
}

@MainActor
@Suite("Live Activity island buttons: meeting")
struct LiveActivityMeetingIntentTests {
    @Test("Pause, resume and stop each act only in the matching recorder state")
    func matchingStates() async {
        let meeting = MeetingFixture()
        let harness = LiveActivityHarness(feeds: [meeting.feed], clock: meeting.clock)
        await harness.controller.launch()
        let controller = harness.controller
        let id = MeetingID()

        meeting.set(.recording(id), elapsed: 30)
        #expect(controller.current?.scene == .meeting)
        #expect(!(await controller.perform(.resumeMeeting)))
        #expect(await controller.perform(.pauseMeeting))

        meeting.set(.paused(id), elapsed: 42)
        #expect(controller.current?.meeting?.paused == true)
        #expect(controller.current?.meeting?.pausedElapsed == 42)
        #expect(!(await controller.perform(.pauseMeeting)))
        #expect(await controller.perform(.resumeMeeting))
        #expect(await controller.perform(.stopMeeting))

        meeting.set(.idle)
        #expect(!(await controller.perform(.stopMeeting)))
        #expect(!(await controller.perform(.pauseMeeting)))
        #expect(meeting.calls == ["pause", "resume", "stop"])
    }

    @Test("The timer starts at the recorded time and no title goes out")
    func timerStart() async {
        let meeting = MeetingFixture()
        meeting.session.liveTitle = "Secret plans"
        let harness = LiveActivityHarness(feeds: [meeting.feed], clock: meeting.clock)
        await harness.controller.launch()
        meeting.set(.recording(MeetingID()), elapsed: 90)
        let part = harness.controller.current?.meeting
        #expect(part?.started == meeting.clock.now.addingTimeInterval(-90))
        let json = String(
            decoding: try! JSONEncoder().encode(harness.controller.current), as: UTF8.self)
        #expect(!json.contains("Secret"))
    }

    @Test("Meeting buttons do nothing while another scene is on screen")
    func otherScene() async {
        let meeting = MeetingFixture()
        let harness = LiveActivityHarness(
            feeds: [meeting.feed, fakeUsageFeed(percent: 10)], clock: meeting.clock)
        harness.settings.updateScenes { $0.setOn(false, for: .meeting) }
        await harness.controller.launch()
        meeting.set(.recording(MeetingID()))
        #expect(harness.controller.current?.scene == .usage)
        #expect(!(await harness.controller.perform(.stopMeeting)))
        #expect(meeting.calls.isEmpty)
    }
}

@MainActor
@Suite("Live Activity island buttons: names")
struct LiveActivityIntentNameTests {
    @Test("Every intent type name maps to one action")
    func namesMapBack() {
        #expect(RafuActivityIntentNames.all.count == 17)
        for action in RafuActivityIntentAction.all {
            #expect(
                RafuActivityIntentNames.action(forIntentTypeName: action.intentTypeName) == action)
        }
    }

    #if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
        @Test("The app's intent types have the contract's names")
        func appTypesMatchTheContract() {
            guard #available(macOS 27.3, *) else { return }
            let types: [Any.Type] = [
                RafuAllow0Intent.self, RafuAllow1Intent.self, RafuAllow2Intent.self,
                RafuAllowSession0Intent.self, RafuAllowSession1Intent.self,
                RafuAllowSession2Intent.self, RafuDeny0Intent.self, RafuDeny1Intent.self,
                RafuDeny2Intent.self, RafuPauseMeetingIntent.self, RafuResumeMeetingIntent.self,
                RafuStopMeetingIntent.self, RafuShowPage0Intent.self, RafuShowPage1Intent.self,
                RafuShowPage2Intent.self, RafuShowPage3Intent.self, RafuShowPage4Intent.self,
            ]
            #expect(Set(types.map { String(describing: $0) }) == Set(RafuActivityIntentNames.all))
        }
    #endif
}
