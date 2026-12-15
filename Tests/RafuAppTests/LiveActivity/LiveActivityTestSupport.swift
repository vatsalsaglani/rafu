import Foundation
import RafuWidgetShared

@testable import RafuApp

// Fakes for the Live Activity controller tests: a clock that moves only by
// hand, a backend that records every call, and a feed with set content.
// No test sleeps.

/// A clock that moves only with `advance(by:)`, which fires the due timers
/// in time order.
@MainActor
final class LiveActivityTestClock: RafuActivityClock {
    private(set) var now: Date
    private var items: [(id: Int, at: Date, action: @MainActor () -> Void)] = []
    private var nextID = 0

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        self.now = now
    }

    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void)
        -> RafuActivityTimer
    {
        nextID += 1
        let id = nextID
        items.append((id, now.addingTimeInterval(max(delay, 0)), action))
        return RafuActivityTimer { [weak self] in
            MainActor.assumeIsolated { self?.items.removeAll { $0.id == id } }
        }
    }

    var pendingTimers: Int { items.count }

    func advance(by seconds: TimeInterval) {
        let target = now.addingTimeInterval(seconds)
        while let next = items.filter({ $0.at <= target }).min(by: { $0.at < $1.at }) {
            items.removeAll { $0.id == next.id }
            now = max(now, next.at)
            next.action()
        }
        now = target
    }
}

/// Records each backend call. Updates and the end can be held open.
@MainActor
final class FakeActivityBackend: RafuActivityBackend {
    enum Event: Equatable {
        case endAll
        case start(RafuActivityState)
        case startFailed(RafuActivityStartFailure)
        case update(RafuActivityState, alert: RafuActivityAlert?)
        case end
    }

    var isSupported = true
    private(set) var hasActivity = false
    var onSystemEnd: (@MainActor () -> Void)?
    private(set) var events: [Event] = []
    /// The next start throws this.
    var startFailures: [RafuActivityStartFailure] = []
    /// Updates wait until `releaseUpdates()`.
    var holdsUpdates = false
    /// The end never returns (until `releaseEnd()`).
    var endHangs = false

    private var heldUpdates: [CheckedContinuation<Void, Never>] = []
    private var updateWaiters: [CheckedContinuation<Void, Never>] = []
    private var hungEnd: CheckedContinuation<Void, Never>?

    var starts: [RafuActivityState] {
        events.compactMap { if case .start(let state) = $0 { state } else { nil } }
    }
    var startAttempts: Int {
        events.count {
            switch $0 {
            case .start, .startFailed: true
            default: false
            }
        }
    }
    var updates: [(state: RafuActivityState, alert: RafuActivityAlert?)] {
        events.compactMap {
            if case .update(let state, let alert) = $0 { (state, alert) } else { nil }
        }
    }
    var ends: Int { events.count { $0 == .end } }

    func endAll() async { events.append(.endAll) }

    func start(_ state: RafuActivityState, staleDate: Date?) throws(RafuActivityStartFailure) {
        if !startFailures.isEmpty {
            let failure = startFailures.removeFirst()
            events.append(.startFailed(failure))
            throw failure
        }
        hasActivity = true
        events.append(.start(state))
    }

    func update(_ state: RafuActivityState, staleDate: Date?, alert: RafuActivityAlert?) async {
        events.append(.update(state, alert: alert))
        let waiters = updateWaiters
        updateWaiters = []
        for waiter in waiters { waiter.resume() }
        if holdsUpdates {
            await withCheckedContinuation { heldUpdates.append($0) }
        }
    }

    func detach() -> (@MainActor () async -> Void)? {
        guard hasActivity else { return nil }
        hasActivity = false
        events.append(.end)
        return { [self] in
            if endHangs {
                await withCheckedContinuation { hungEnd = $0 }
            }
        }
    }

    /// Waits until the backend receives its next update.
    func nextUpdate() async {
        await withCheckedContinuation { updateWaiters.append($0) }
    }

    func releaseUpdates() {
        holdsUpdates = false
        let held = heldUpdates
        heldUpdates = []
        for continuation in held { continuation.resume() }
    }

    func releaseEnd() {
        hungEnd?.resume()
        hungEnd = nil
    }

    /// macOS or the user ended the activity.
    func endBySystem() {
        hasActivity = false
        onSystemEnd?()
    }
}

/// A feed with content set by the test.
@MainActor
final class FakeActivityFeed: RafuActivityFeeding {
    let kind: RafuActivityScene.Kind
    var content: Bool
    var write: (inout RafuActivityState) -> Void
    private(set) var startCount = 0
    private(set) var isRunning = false
    private var onChange: (@MainActor (RafuActivityAlert?) -> Void)?

    init(
        _ kind: RafuActivityScene.Kind, content: Bool = false,
        write: @escaping (inout RafuActivityState) -> Void = { _ in }
    ) {
        self.kind = kind
        self.content = content
        self.write = write
    }

    func hasContent(now: Date) -> Bool { content }

    func contribute(to state: inout RafuActivityState, now: Date) {
        if content { write(&state) }
    }

    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void) {
        startCount += 1
        isRunning = true
        self.onChange = onChange
    }

    func stop() {
        isRunning = false
        onChange = nil
    }

    func fire(_ alert: RafuActivityAlert? = nil) { onChange?(alert) }
}

/// A usage feed whose session percent the test sets.
@MainActor
func fakeUsageFeed(percent: Int? = nil) -> FakeActivityFeed {
    let feed = FakeActivityFeed(.usage, content: percent != nil)
    feed.write = { state in
        state.usage = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: percent ?? 0, weekly: 10)
        ])
    }
    return feed
}

@MainActor
func setUsage(_ feed: FakeActivityFeed, percent: Int) {
    feed.content = true
    feed.write = { state in
        state.usage = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: percent, weekly: 10)
        ])
    }
}

/// Settings in a private defaults suite, switch on.
@MainActor
func liveActivityTestSettings(enabled: Bool = true) -> RafuLiveActivitySettings {
    let defaults = UserDefaults(suiteName: TestDefaultsSuite.name("liveActivity"))!
    let settings = RafuLiveActivitySettings(defaults: defaults, observesDefaults: false)
    settings.setEnabled(enabled)
    return settings
}

/// Everything one controller test needs.
@MainActor
struct LiveActivityHarness {
    let controller: RafuLiveActivityController
    let backend: FakeActivityBackend
    let clock: LiveActivityTestClock
    let settings: RafuLiveActivitySettings
    let front: FrontFlag

    @MainActor
    final class FrontFlag {
        var isFront: Bool
        init(_ isFront: Bool) { self.isFront = isFront }
    }

    init(
        feeds: [any RafuActivityFeeding], enabled: Bool = true, front: Bool = true,
        keepsAliveWhenIdle: Bool = true, showsControls: Bool = true,
        clock: LiveActivityTestClock = LiveActivityTestClock(),
        backend: FakeActivityBackend = FakeActivityBackend()
    ) {
        let settings = liveActivityTestSettings(enabled: enabled)
        let flag = FrontFlag(front)
        self.backend = backend
        self.clock = clock
        self.settings = settings
        self.front = flag
        controller = RafuLiveActivityController(
            settings: settings, backend: backend, clock: clock, feeds: feeds,
            showsControls: showsControls, isStaged: true, isFrontmost: { flag.isFront },
            keepsAliveWhenIdle: keepsAliveWhenIdle, connectsSystem: false)
    }
}
