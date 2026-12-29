import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("Permission guide store")
struct PermissionGuideStoreTests {
    @MainActor
    @Test("Refresh reads states without triggering prompts and tracks older copy after update")
    func refreshAndVersionTracking() throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-version")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let fakeStatus = FakeSystemPermissionStatus(
            accessibility: true, screenRecording: true, microphone: .allowed)
        let fakeActions = FakePermissionSystemActions()

        // First launch on 0.1.30-beta with both permissions allowed stores the version.
        let store1 = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: fakeActions,
            defaults: defaults,
            versionChange: .firstLaunch(current: "0.1.30-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu Lightning.app"),
            appName: "Rafu Lightning")

        #expect(store1.accessibilityStatus == .allowed)
        #expect(store1.screenRecordingStatus == .allowed)
        #expect(store1.microphoneAccess == .allowed)
        #expect(fakeStatus.snapshot().accessibilityRequests == 0)
        #expect(fakeStatus.snapshot().screenRecordingRequests == 0)
        #expect(fakeStatus.snapshot().microphoneRequests == 0)
        #expect(
            defaults.string(forKey: ManagedPermission.accessibility.allowedInVersionDefaultsKey)
                == "0.1.30-beta")

        // After an update to 0.1.31-beta, macOS returns false for the new ad-hoc CDHash.
        fakeStatus.set(accessibility: false, screenRecording: false, microphone: .allowed)
        let store2 = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: fakeActions,
            defaults: defaults,
            versionChange: .changed(from: "0.1.30-beta", to: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu Lightning.app"),
            appName: "Rafu Lightning")

        #expect(store2.accessibilityStatus == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
        #expect(
            store2.screenRecordingStatus == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))

        // A second launch of 0.1.31-beta still flags the older copy until repaired or reset.
        let store3 = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: fakeActions,
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu Lightning.app"),
            appName: "Rafu Lightning")

        #expect(store3.accessibilityStatus == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
        #expect(
            store3.screenRecordingStatus == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
    }

    @MainActor
    @Test("Manual revoke in the same version clears stored version and reads Not allowed")
    func sameVersionRevokeClearsMarker() throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-revoke")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(
            "0.1.31-beta", forKey: ManagedPermission.accessibility.allowedInVersionDefaultsKey)

        let fakeStatus = FakeSystemPermissionStatus(
            accessibility: false, screenRecording: false, microphone: .notAsked)
        let store = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: FakePermissionSystemActions(),
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu.app"),
            appName: "Rafu")

        #expect(store.accessibilityStatus == .notAllowed)
        #expect(
            defaults.string(forKey: ManagedPermission.accessibility.allowedInVersionDefaultsKey)
                == nil)
    }

    @MainActor
    @Test("Request methods ask macOS only on explicit call and refresh state")
    func explicitRequestsOnlyOnClick() async throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-requests")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let fakeStatus = FakeSystemPermissionStatus(
            accessibility: false, screenRecording: false, microphone: .notAsked)
        let store = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: FakePermissionSystemActions(),
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu.app"),
            appName: "Rafu")

        #expect(fakeStatus.snapshot().accessibilityRequests == 0)
        store.request(.accessibility)
        #expect(fakeStatus.snapshot().accessibilityRequests == 1)

        store.request(.screenRecording)
        #expect(fakeStatus.snapshot().screenRecordingRequests == 1)

        await store.requestMicrophone()
        #expect(fakeStatus.snapshot().microphoneRequests == 1)
    }

    @MainActor
    @Test("The state of the notifications is read without a question, and asked on a click")
    func notifications() async throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-notifications")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let fakeStatus = FakeSystemPermissionStatus()
        let store = PermissionGuideStore(
            systemStatus: fakeStatus, actions: FakePermissionSystemActions(), defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu.app"), appName: "Rafu")

        // The launch and the guide read nothing about notifications.
        store.refresh()
        #expect(store.notificationAccess == nil)
        #expect(fakeStatus.snapshot().notificationReads == 0)

        await store.refreshNotifications()
        #expect(store.notificationAccess == .notAsked)
        #expect(store.pageState.notifications == .notAsked)
        #expect(fakeStatus.snapshot().notificationRequests == 0)

        await store.requestNotifications()
        #expect(store.notificationAccess == .allowed)
        #expect(fakeStatus.snapshot().notificationRequests == 1)
    }

    @MainActor
    @Test("A test process has no app bundle, thus it never reaches the notification center")
    func notificationCenterNeedsAnAppBundle() async {
        #expect(await SystemTerminalAttentionNotifier.access() == nil)
        await SystemTerminalAttentionNotifier.request()
    }

    @MainActor
    @Test("Screen Recording needs a restart only after it was turned on while Rafu ran")
    func needsRestart() throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-needs-restart")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        func makeStore(_ status: FakeSystemPermissionStatus) -> PermissionGuideStore {
            PermissionGuideStore(
                systemStatus: status, actions: FakePermissionSystemActions(), defaults: defaults,
                versionChange: .unchanged(current: "0.1.31-beta"),
                bundleIdentifier: "dev.vatsalsaglani.rafu",
                bundleURL: URL(fileURLWithPath: "/Applications/Rafu.app"), appName: "Rafu")
        }
        let atLaunch = makeStore(FakeSystemPermissionStatus(screenRecording: true))
        atLaunch.refresh()
        #expect(!atLaunch.screenRecordingNeedsRestart)

        let status = FakeSystemPermissionStatus()
        let store = makeStore(status)
        #expect(!store.screenRecordingNeedsRestart)
        status.set(accessibility: true, screenRecording: true, microphone: .notAsked)
        store.refresh()
        #expect(store.screenRecordingNeedsRestart)
        #expect(store.needsRestart(.screenRecording) && !store.needsRestart(.accessibility))
        store.refresh()
        #expect(store.screenRecordingNeedsRestart)
        status.set(accessibility: true, screenRecording: false, microphone: .notAsked)
        store.refresh()
        #expect(!store.screenRecordingNeedsRestart)
    }

    @MainActor
    @Test("Remove Old Entry runs tccutil reset, clears version marker, and shows guide notice")
    func removeOldEntrySuccessAndFailure() async throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-reset")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(
            "0.1.30-beta", forKey: ManagedPermission.screenRecording.allowedInVersionDefaultsKey)

        let fakeStatus = FakeSystemPermissionStatus(
            accessibility: false, screenRecording: false, microphone: .allowed)
        let fakeActions = FakePermissionSystemActions(nextCommandStatus: 0)
        let store = PermissionGuideStore(
            systemStatus: fakeStatus,
            actions: fakeActions,
            defaults: defaults,
            versionChange: .changed(from: "0.1.30-beta", to: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(fileURLWithPath: "/Applications/Rafu Lightning.app"),
            appName: "Rafu Lightning")

        #expect(
            store.screenRecordingStatus == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))

        await store.removeOldEntry(for: .screenRecording)

        let actionsState = fakeActions.snapshot()
        #expect(
            actionsState.ranCommands == [
                PermissionProcessCommand(
                    executableURL: URL(fileURLWithPath: "/usr/bin/tccutil"),
                    arguments: ["reset", "ScreenCapture", "dev.vatsalsaglani.rafu.lightning"])
            ])
        #expect(
            defaults.string(forKey: ManagedPermission.screenRecording.allowedInVersionDefaultsKey)
                == nil)
        #expect(store.screenRecordingStatus == .notAllowed)
        #expect(store.notice(for: .screenRecording)?.isError == false)
        #expect(store.notice(for: .screenRecording)?.message.contains("guide") == true)

        // Non-zero exit keeps an error notice with fallback steps.
        fakeActions.setNextCommandStatus(64)
        await store.removeOldEntry(for: .accessibility)
        #expect(store.notice(for: .accessibility)?.isError == true)
        #expect(store.notice(for: .accessibility)?.message.contains("exit 64") == true)
    }

    @MainActor
    @Test("Remove Old Entry refuses when bundle identifier is missing")
    func removeOldEntryRefusesWithoutBundleID() async throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-nobundle")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let fakeActions = FakePermissionSystemActions()
        let store = PermissionGuideStore(
            systemStatus: FakeSystemPermissionStatus(),
            actions: fakeActions,
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.0-dev"),
            bundleIdentifier: nil,
            bundleURL: URL(fileURLWithPath: "/tmp/RafuApp"),
            appName: "Rafu")

        await store.removeOldEntry(for: .accessibility)
        #expect(fakeActions.snapshot().ranCommands.isEmpty)
        #expect(store.notice(for: .accessibility)?.isError == true)
    }

    @MainActor
    @Test("Restart launches relaunch command then terminates, and stays open on failure")
    func restartAppBehavior() throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-restart")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let bundleURL = URL(fileURLWithPath: "/Applications/Rafu.app")
        let fakeActions = FakePermissionSystemActions()
        let store = PermissionGuideStore(
            systemStatus: FakeSystemPermissionStatus(),
            actions: fakeActions,
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: bundleURL,
            appName: "Rafu")

        store.restartApp()
        let okState = fakeActions.snapshot()
        #expect(
            okState.detachedCommands == [
                PermissionProcessCommand(
                    executableURL: URL(fileURLWithPath: "/bin/sh"),
                    arguments: AppRelauncher.arguments(
                        processIdentifier: ProcessInfo.processInfo.processIdentifier,
                        appURL: bundleURL))
            ])
        #expect(okState.terminateCount == 1)
        #expect(store.restartError == nil)

        // When launching the helper fails, terminateApp is never called.
        let failingActions = FakePermissionSystemActions(launchShouldFail: true)
        let failingStore = PermissionGuideStore(
            systemStatus: FakeSystemPermissionStatus(),
            actions: failingActions,
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: bundleURL,
            appName: "Rafu")

        failingStore.restartApp()
        #expect(failingActions.snapshot().terminateCount == 0)
        #expect(failingStore.restartError != nil)
    }

    @MainActor
    @Test("Open System Settings and Show in Finder forward exact URLs")
    func openURLsAndRevealFinder() throws {
        let suite = TestDefaultsSuite.name("PermissionGuideStore-urls")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let bundleURL = URL(fileURLWithPath: "/Applications/Rafu.app")
        let fakeActions = FakePermissionSystemActions()
        let store = PermissionGuideStore(
            systemStatus: FakeSystemPermissionStatus(),
            actions: fakeActions,
            defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu",
            bundleURL: bundleURL,
            appName: "Rafu")

        for anchor in SystemPermissionAnchor.allCases {
            store.openSystemSettings(for: anchor)
        }
        store.revealAppInFinder()

        let state = fakeActions.snapshot()
        #expect(state.openedURLs == SystemPermissionAnchor.allCases.map(\.settingsURL))
        #expect(state.revealedURLs == [bundleURL])
    }
}

// MARK: - Fakes

nonisolated final class FakeSystemPermissionStatus: SystemPermissionStatus {
    struct State: Sendable {
        var accessibility: Bool
        var screenRecording: Bool
        var microphone: SystemMicrophoneAccess
        var accessibilityRequests = 0
        var screenRecordingRequests = 0
        var microphoneRequests = 0
        var notifications = SystemMicrophoneAccess.notAsked
        var notificationReads = 0
        var notificationRequests = 0
    }

    private let state: Mutex<State>

    init(
        accessibility: Bool = false,
        screenRecording: Bool = false,
        microphone: SystemMicrophoneAccess = .notAsked
    ) {
        self.state = Mutex(
            State(
                accessibility: accessibility,
                screenRecording: screenRecording,
                microphone: microphone))
    }

    func set(accessibility: Bool, screenRecording: Bool, microphone: SystemMicrophoneAccess) {
        state.withLock { value in
            value.accessibility = accessibility
            value.screenRecording = screenRecording
            value.microphone = microphone
        }
    }

    func snapshot() -> State {
        state.withLock { $0 }
    }

    func isAccessibilityAllowed() -> Bool {
        state.withLock { $0.accessibility }
    }

    func isScreenRecordingAllowed() -> Bool {
        state.withLock { $0.screenRecording }
    }

    func microphoneAccess() -> SystemMicrophoneAccess {
        state.withLock { $0.microphone }
    }

    @MainActor @discardableResult
    func requestAccessibility() -> Bool {
        state.withLock { value in
            value.accessibilityRequests += 1
            return value.accessibility
        }
    }

    @MainActor @discardableResult
    func requestScreenRecording() -> Bool {
        state.withLock { value in
            value.screenRecordingRequests += 1
            return value.screenRecording
        }
    }

    func requestMicrophone() async -> Bool {
        state.withLock { value in
            value.microphoneRequests += 1
            return value.microphone == .allowed
        }
    }

    func notificationAccess() async -> SystemMicrophoneAccess? {
        state.withLock { value in
            value.notificationReads += 1
            return value.notifications
        }
    }

    func requestNotifications() async {
        state.withLock { value in
            value.notificationRequests += 1
            value.notifications = .allowed
        }
    }
}

nonisolated final class FakePermissionSystemActions: PermissionSystemActions {
    struct FakeLaunchError: Error {}

    struct State: Sendable {
        var nextCommandStatus: Int32
        var launchShouldFail: Bool
        var ranCommands: [PermissionProcessCommand] = []
        var detachedCommands: [PermissionProcessCommand] = []
        var openedURLs: [URL] = []
        var revealedURLs: [URL] = []
        var terminateCount = 0
    }

    private let state: Mutex<State>

    init(nextCommandStatus: Int32 = 0, launchShouldFail: Bool = false) {
        self.state = Mutex(
            State(nextCommandStatus: nextCommandStatus, launchShouldFail: launchShouldFail))
    }

    func setNextCommandStatus(_ status: Int32) {
        state.withLock { $0.nextCommandStatus = status }
    }

    func snapshot() -> State {
        state.withLock { $0 }
    }

    func runCommand(_ command: PermissionProcessCommand) async throws -> PermissionCommandOutcome {
        let status = state.withLock { value -> Int32 in
            value.ranCommands.append(command)
            return value.nextCommandStatus
        }
        return PermissionCommandOutcome(terminationStatus: status)
    }

    func launchDetached(_ command: PermissionProcessCommand) throws {
        let shouldFail = state.withLock { value -> Bool in
            value.detachedCommands.append(command)
            return value.launchShouldFail
        }
        if shouldFail {
            throw FakeLaunchError()
        }
    }

    @MainActor
    func openURL(_ url: URL) {
        state.withLock { $0.openedURLs.append(url) }
    }

    @MainActor
    func revealInFinder(_ url: URL) {
        state.withLock { $0.revealedURLs.append(url) }
    }

    @MainActor
    func terminateApp() {
        state.withLock { $0.terminateCount += 1 }
    }
}
