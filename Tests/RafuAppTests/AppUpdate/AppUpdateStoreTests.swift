import Foundation
import RafuCore
import Testing

@testable import RafuApp

@MainActor
private final class FakeAppUpdater: AppUpdater {
    var startedChannels: [Set<String>] = []
    var checks = 0
    var startError: (any Error)?
    var automaticallyChecksForUpdates = true
    var onCanCheckForUpdatesChange: ((Bool) -> Void)?
    var onUpdateEvent: ((AppUpdateEvent) -> Void)?

    func start(allowedChannels: Set<String>) throws {
        if let startError { throw startError }
        startedChannels.append(allowedChannels)
    }

    func checkForUpdates() {
        checks += 1
    }
}

private struct StartFailure: Error {}

@MainActor
struct AppUpdateStoreTests {
    private func store(
        _ updater: FakeAppUpdater, _ availability: AppUpdateAvailability,
        version: String = "0.1.31",
        defaults: UserDefaults? = nil
    ) -> AppUpdateStore {
        AppUpdateStore(
            updater: updater, availability: { availability }, version: version,
            defaults: defaults ?? Self.scratchDefaults())
    }

    /// A defaults suite of its own. Never the real `.standard`.
    private static func scratchDefaults() -> UserDefaults {
        let name = "rafu-update-store-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Runs `body` with a scratch suite and removes the suite at the end.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "rafu-update-store-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    private let key = AppUpdatePendingState.defaultsKey

    // MARK: Pending update

    @Test func aFoundUpdateShowsAndIsStored() {
        withDefaults { defaults in
            let updater = FakeAppUpdater()
            let store = store(updater, .available, version: "0.1.31-beta", defaults: defaults)
            store.start()
            #expect(store.pendingUpdateVersion == nil)
            updater.onUpdateEvent?(.found(version: "0.1.32-beta"))
            #expect(store.pendingUpdateVersion == "0.1.32-beta")
            #expect(defaults.string(forKey: key) == "0.1.32-beta")
            updater.onUpdateEvent?(.userChose(.remindLater))
            updater.onUpdateEvent?(.cycleFinished)
            #expect(store.pendingUpdateVersion == "0.1.32-beta")
        }
    }

    @Test func skipClearsTheItemAndTheKey() {
        withDefaults { defaults in
            let updater = FakeAppUpdater()
            let store = store(updater, .available, defaults: defaults)
            store.start()
            updater.onUpdateEvent?(.found(version: "0.1.32"))
            updater.onUpdateEvent?(.userChose(.skip))
            #expect(store.pendingUpdateVersion == nil)
            #expect(defaults.object(forKey: key) == nil)
        }
    }

    @Test func installHidesTheItemButKeepsTheKey() {
        withDefaults { defaults in
            let updater = FakeAppUpdater()
            let store = store(updater, .available, defaults: defaults)
            store.start()
            updater.onUpdateEvent?(.found(version: "0.1.32"))
            updater.onUpdateEvent?(.userChose(.install))
            #expect(store.pendingUpdateVersion == nil)
            #expect(defaults.string(forKey: key) == "0.1.32")
            updater.onUpdateEvent?(.notFound)
            #expect(defaults.object(forKey: key) == nil)
        }
    }

    @Test func aStoredHigherVersionShowsAfterARestart() {
        withDefaults { defaults in
            defaults.set("0.1.32", forKey: key)
            let store = store(FakeAppUpdater(), .available, version: "0.1.31", defaults: defaults)
            #expect(store.pendingUpdateVersion == nil)
            store.start()
            #expect(store.pendingUpdateVersion == "0.1.32")
            #expect(defaults.string(forKey: key) == "0.1.32")
        }
    }

    @Test func aStoredVersionThatIsNotHigherIsRemoved() {
        withDefaults { defaults in
            defaults.set("0.1.31", forKey: key)
            let store = store(FakeAppUpdater(), .available, version: "0.1.31", defaults: defaults)
            store.start()
            #expect(store.pendingUpdateVersion == nil)
            #expect(defaults.object(forKey: key) == nil)
        }
    }

    @Test(arguments: [
        AppUpdateAvailability.lightning, .developmentBuild, .notConfigured,
    ])
    func aGuardedCopyNeverReadsOrWritesTheKey(_ availability: AppUpdateAvailability) {
        withDefaults { defaults in
            defaults.set("0.0.1", forKey: key)
            let updater = FakeAppUpdater()
            let store = store(updater, availability, version: "0.1.31", defaults: defaults)
            store.start()
            #expect(updater.onUpdateEvent == nil)
            #expect(store.pendingUpdateVersion == nil)
            // A lower stored version is left as it is: nothing touched it.
            #expect(defaults.string(forKey: key) == "0.0.1")
        }
    }

    @Test func anEngineThatFailsToStartShowsNoItem() {
        withDefaults { defaults in
            defaults.set("0.1.32", forKey: key)
            let updater = FakeAppUpdater()
            updater.startError = StartFailure()
            let store = store(updater, .available, version: "0.1.31", defaults: defaults)
            store.start()
            #expect(store.pendingUpdateVersion == nil)
            #expect(updater.onUpdateEvent == nil)
        }
    }

    @Test func theStatusItemWords() {
        #expect(AppUpdateStatusPresentation.label == "Update available")
        #expect(
            AppUpdateStatusPresentation.help(version: "0.1.32")
                == "Rafu 0.1.32 is available. Click to see the update.")
        #expect(
            AppUpdateStatusPresentation.accessibilityLabel(version: "0.1.32")
                == "Update available, Rafu 0.1.32")
        #expect(AppUpdateStatusPresentation.accessibilityHint == "Shows the update window")
    }

    @Test(arguments: [
        AppUpdateAvailability.lightning, .developmentBuild, .notConfigured,
    ])
    func aGuardedCopyNeverStartsTheEngine(_ availability: AppUpdateAvailability) {
        let updater = FakeAppUpdater()
        let store = store(updater, availability)
        store.start()
        store.checkForUpdates()
        #expect(updater.startedChannels.isEmpty)
        #expect(updater.checks == 0)
        #expect(!store.isRunning)
        #expect(!store.canCheckForUpdates)
        #expect(store.unavailableExplanation != nil)
    }

    @Test func aBuildWithNoFeedSaysUpdatesAreNotSetUp() {
        let store = store(FakeAppUpdater(), .notConfigured)
        store.start()
        #expect(store.unavailableExplanation == "Updates are not set up in this build.")
    }

    @Test func aReleaseBuildStartsOnceWithNoExtraChannel() {
        let updater = FakeAppUpdater()
        let store = store(updater, .available, version: "0.1.31")
        store.start()
        store.start()
        #expect(updater.startedChannels == [[]])
        #expect(store.isRunning)
        #expect(store.canCheckForUpdates)
        #expect(store.unavailableExplanation == nil)
    }

    @Test func aBetaBuildAlsoReadsTheBetaChannel() {
        let updater = FakeAppUpdater()
        store(updater, .available, version: "0.1.31-beta").start()
        #expect(updater.startedChannels == [["beta"]])
    }

    @Test func theMenuItemFollowsTheEngine() {
        let updater = FakeAppUpdater()
        let store = store(updater, .available)
        store.start()
        updater.onCanCheckForUpdatesChange?(false)
        #expect(!store.canCheckForUpdates)
        store.checkForUpdates()
        #expect(updater.checks == 0)
        updater.onCanCheckForUpdatesChange?(true)
        store.checkForUpdates()
        #expect(updater.checks == 1)
    }

    @Test func theSwitchWritesToTheEngine() {
        let updater = FakeAppUpdater()
        let store = store(updater, .available)
        store.start()
        #expect(store.automaticallyChecksForUpdates)
        store.automaticallyChecksForUpdates = false
        #expect(!updater.automaticallyChecksForUpdates)
    }

    @Test func anEngineThatFailsToStartLeavesTheMenuItemDisabled() {
        let updater = FakeAppUpdater()
        updater.startError = StartFailure()
        let store = store(updater, .available)
        store.start()
        #expect(!store.isRunning)
        #expect(!store.canCheckForUpdates)
        #expect(store.unavailableExplanation == "The updater could not start.")
    }

    /// The Sparkle event methods are optional Objective-C requirements: a
    /// wrong Swift name compiles and is never called. Each selector must be
    /// there.
    @Test func theSparkleDelegateImplementsTheEventSelectors() {
        let delegate = SparkleUpdaterDelegate(allowedChannels: [])
        for selector in [
            "updater:didFindValidUpdate:",
            "updaterDidNotFindUpdate:error:",
            "updater:userDidMakeChoice:forUpdate:state:",
            "updater:didFinishUpdateCycleForUpdateCheck:error:",
        ] {
            #expect(delegate.responds(to: NSSelectorFromString(selector)), "\(selector)")
        }
    }

    @Test func theSparkleEngineIsOffByDefaultInTheTestProcess() {
        // The shared store resolves from the test host bundle, which has no
        // feed URL: it must never start Sparkle in tests.
        let availability = AppUpdatePolicy.availability(
            identity: .current, version: RafuBuildInformation.version, bundle: .main)
        #expect(!availability.isAvailable)
    }
}
