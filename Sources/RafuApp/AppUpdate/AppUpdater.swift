import Combine
import Foundation
import RafuCore
import Sparkle

/// The update engine behind `AppUpdateStore`. The app uses Sparkle; tests
/// use a fake. Nothing is created or started until `start` is called, so a
/// copy that must not update (Rafu Lightning, a `-dev` build, a build with
/// no feed) never makes a Sparkle object.
protocol AppUpdater: AnyObject {
    /// Starts the engine. The engine reads only `allowedChannels` from the
    /// appcast. It never installs without a click by the user.
    func start(allowedChannels: Set<String>) throws
    /// Shows the check and its result (the user asked for it).
    func checkForUpdates()
    /// The "Check for updates automatically" setting of the engine.
    var automaticallyChecksForUpdates: Bool { get set }
    /// Called each time the engine can or cannot start a check (false while
    /// a check or an install is in progress).
    var onCanCheckForUpdatesChange: ((Bool) -> Void)? { get set }
    /// Called when a check found an update or found none, when the user
    /// made a choice in the update alert, and when a session ended.
    var onUpdateEvent: ((AppUpdateEvent) -> Void)? { get set }
}

/// The Sparkle engine: the standard updater controller with Sparkle's own
/// update alert, which asks before it installs.
final class SparkleAppUpdater: AppUpdater {
    /// Sparkle's own defaults key for automatic checks.
    static let automaticChecksDefaultsKey = "SUEnableAutomaticChecks"

    var onCanCheckForUpdatesChange: ((Bool) -> Void)?
    var onUpdateEvent: ((AppUpdateEvent) -> Void)?

    private var controller: SPUStandardUpdaterController?
    private var delegate: SparkleUpdaterDelegate?
    private var canCheckObservation: AnyCancellable?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func start(allowedChannels: Set<String>) throws {
        guard controller == nil else { return }
        let delegate = SparkleUpdaterDelegate(allowedChannels: allowedChannels)
        delegate.onEvent = { [weak self] event in
            self?.onUpdateEvent?(event)
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: nil)
        let updater = controller.updater
        // Automatic checks are on by default (no Sparkle permission prompt);
        // the user's own choice, once made, is kept.
        if defaults.object(forKey: Self.automaticChecksDefaultsKey) == nil {
            updater.automaticallyChecksForUpdates = true
        }
        updater.updateCheckInterval = AppUpdatePolicy.checkInterval
        // Never install without a click, and send no system profile.
        updater.automaticallyDownloadsUpdates = false
        updater.sendsSystemProfile = false
        try updater.start()
        self.delegate = delegate
        self.controller = controller
        canCheckObservation = updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] canCheck in
                MainActor.assumeIsolated { self?.onCanCheckForUpdatesChange?(canCheck) }
            }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    var automaticallyChecksForUpdates: Bool {
        get {
            controller?.updater.automaticallyChecksForUpdates
                ?? (defaults.object(forKey: Self.automaticChecksDefaultsKey) as? Bool ?? true)
        }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
}

/// Sparkle calls its delegate on the main thread.
///
/// The event methods are optional Objective-C requirements: a method with a
/// wrong Swift name compiles and is never called. The names below match
/// Sparkle 2.10.1 (`SPUUpdaterDelegate.h`). No `SUAppcastItem` leaves this
/// type; only its display version does. Internal (not private) only so a
/// test can check the selectors.
final class SparkleUpdaterDelegate: NSObject, SPUUpdaterDelegate {
    private let allowedChannels: Set<String>
    var onEvent: ((AppUpdateEvent) -> Void)?

    init(allowedChannels: Set<String>) {
        self.allowedChannels = allowedChannels
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        allowedChannels
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? {
        []
    }

    // MARK: Update events

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        onEvent?(.found(version: item.displayVersionString))
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        onEvent?(.notFound)
    }

    func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState
    ) {
        switch choice {
        case .skip: onEvent?(.userChose(.skip))
        case .install: onEvent?(.userChose(.install))
        case .dismiss: onEvent?(.userChose(.remindLater))
        @unknown default: break
        }
    }

    func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        onEvent?(.cycleFinished)
    }
}
