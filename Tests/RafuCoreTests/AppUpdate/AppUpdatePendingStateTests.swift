import Testing

@testable import RafuCore

/// The state behind the "Update available" status bar item.
struct AppUpdatePendingStateTests {
    private func state(stored: String? = nil, running: String = "0.1.31-beta")
        -> AppUpdatePendingState
    {
        AppUpdatePendingState(storedVersion: stored, runningVersion: running)
    }

    private func found(_ version: String = "0.1.32-beta") -> AppUpdatePendingState {
        var value = state()
        value.apply(.found(version: version))
        return value
    }

    @Test func aFoundUpdateShows() {
        let value = found()
        #expect(value.pendingVersion == "0.1.32-beta")
        #expect(value.visibleVersion == "0.1.32-beta")
        #expect(!value.isInstalling)
    }

    @Test func noUpdateClearsTheVersion() {
        var value = found()
        value.apply(.userChose(.install))
        value.apply(.notFound)
        #expect(value.pendingVersion == nil)
        #expect(!value.isInstalling)
        #expect(value.visibleVersion == nil)
    }

    @Test func skipClearsTheVersion() {
        var value = found()
        value.apply(.userChose(.skip))
        #expect(value.pendingVersion == nil)
        #expect(value.visibleVersion == nil)
    }

    @Test func remindLaterThenCycleFinishedKeepsTheVersion() {
        var value = found()
        value.apply(.userChose(.remindLater))
        value.apply(.cycleFinished)
        #expect(value.visibleVersion == "0.1.32-beta")
    }

    @Test func installHidesTheItemUntilTheCycleFinishes() {
        var value = found()
        value.apply(.userChose(.install))
        #expect(value.isInstalling)
        #expect(value.pendingVersion == "0.1.32-beta")
        #expect(value.visibleVersion == nil)
        // A failed or cancelled install shows the item again.
        value.apply(.cycleFinished)
        #expect(value.visibleVersion == "0.1.32-beta")
    }

    @Test func remindLaterResetsAnInstall() {
        var value = found()
        value.apply(.userChose(.install))
        value.apply(.userChose(.remindLater))
        #expect(value.visibleVersion == "0.1.32-beta")
    }

    @Test func aNewFoundUpdateReplacesTheVersionAndEndsAnInstall() {
        var value = found()
        value.apply(.userChose(.install))
        value.apply(.found(version: "0.1.33-beta"))
        #expect(value.visibleVersion == "0.1.33-beta")
    }

    @Test(arguments: ["", "  ", "\n"])
    func anEmptyFoundVersionIsIgnored(_ version: String) {
        var value = found()
        value.apply(.found(version: version))
        #expect(value.pendingVersion == "0.1.32-beta")
        var empty = state()
        empty.apply(.found(version: version))
        #expect(empty.pendingVersion == nil)
    }

    @Test func aStoredHigherVersionIsKept() {
        let value = state(stored: "0.1.32-beta", running: "0.1.31-beta")
        #expect(value.visibleVersion == "0.1.32-beta")
    }

    @Test(arguments: ["0.1.31-beta", "0.1.30", "0.1.31-alpha"])
    func aStoredEqualOrLowerVersionIsDropped(_ stored: String) {
        #expect(state(stored: stored, running: "0.1.31-beta").pendingVersion == nil)
    }

    @Test func anUnparsableVersionIsDropped() {
        #expect(state(stored: "", running: "0.1.31").pendingVersion == nil)
        #expect(state(stored: "soon", running: "0.1.31").pendingVersion == nil)
        #expect(state(stored: "0.1.32", running: "dev").pendingVersion == nil)
        #expect(state(stored: nil, running: "0.1.31").pendingVersion == nil)
    }
}
