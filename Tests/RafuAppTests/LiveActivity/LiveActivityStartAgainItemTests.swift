import Testing

@testable import RafuApp

// "Start again" outside Settings: when the status bar shows it, what a click
// does, and the words.

private let shownStatuses: [RafuLiveActivityStatus] = [
    .ended,
    .endedAtQuit,
    .notAccepted(.denied),
    .notAccepted(.unsupportedTarget),
    .notAccepted(.tooMany),
    .notAccepted(.other("error")),
    .notAccepted(.visibility, retryFailed: true),
]

private let hiddenStatuses: [RafuLiveActivityStatus] = [
    .off,
    .unsupported,
    .notStaged,
    .allStatesOff,
    .idle,
    .active,
    .waitingForRafu,
    .notAccepted(.visibility),
]

@MainActor
@Suite("Live Activity: Start again in the window")
struct LiveActivityStartAgainItemTests {
    @Test("The status bar shows the item", arguments: shownStatuses)
    func shows(status: RafuLiveActivityStatus) {
        #expect(status.showsStartAgainInWindow)
        #expect(status.canStartAgain)
    }

    @Test("The status bar hides the item", arguments: hiddenStatuses)
    func hides(status: RafuLiveActivityStatus) {
        #expect(!status.showsStartAgainInWindow)
    }

    @Test("With the switch off there is no item")
    func switchOffHidesTheItem() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 40)], enabled: false)
        await harness.controller.launch()
        #expect(!harness.controller.status.showsStartAgainInWindow)
    }

    @Test("After macOS ends the activity, Start again brings it back and hides the item")
    func startAgainAfterSystemEnd() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 40)])
        await harness.controller.launch()
        #expect(!harness.controller.status.showsStartAgainInWindow)

        harness.backend.endBySystem()
        #expect(harness.controller.status.showsStartAgainInWindow)

        harness.controller.startAgain()
        #expect(harness.controller.status == .active)
        #expect(!harness.controller.status.showsStartAgainInWindow)
        #expect(harness.backend.starts.count == 2)
    }

    @Test("A denied start shows the item")
    func deniedStartShowsTheItem() async {
        let harness = LiveActivityHarness(feeds: [fakeUsageFeed(percent: 40)])
        harness.backend.startFailures = [.denied]
        await harness.controller.launch()
        #expect(harness.controller.status.showsStartAgainInWindow)
    }

    @Test("The words")
    func words() {
        let label = LiveActivityWindowPresentation.label
        let menuTitle = LiveActivityWindowPresentation.menuTitle
        #expect(label == "Start Live Activity again")
        #expect(menuTitle == "Start Live Activity Again")
        #expect(
            LiveActivityWindowPresentation.help(status: "Ended by macOS")
                == "Ended by macOS. Click to start the Live Activity again.")
        #expect(
            LiveActivityWindowPresentation.help(status: "Not accepted: too many.")
                == "Not accepted: too many. Click to start the Live Activity again.")
        for text in [label, menuTitle, LiveActivityWindowPresentation.help(status: "")] {
            #expect(!text.contains("Canvas"))
            #expect(!text.contains("Conductor"))
        }
    }
}
