import Foundation
import OSLog
import Observation
import RafuCore

/// The app-level update state shared by the app menu and the Settings
/// section. It applies the guards of `AppUpdatePolicy` and then starts the
/// update engine. One store serves every window.
@Observable
final class AppUpdateStore {
    static let shared = AppUpdateStore(
        updater: SparkleAppUpdater(),
        availability: {
            AppUpdatePolicy.availability(
                identity: .current, version: RafuBuildInformation.version, bundle: .main)
        },
        version: RafuBuildInformation.version)

    /// Why the updater can or cannot start. `nil` until `start()`.
    private(set) var availability: AppUpdateAvailability?
    /// True after the engine started without an error.
    private(set) var isRunning = false
    /// False while a check or an install is in progress, and always false
    /// when the engine did not start. Drives "Check for Updates…".
    private(set) var canCheckForUpdates = false
    /// The version of a found update that is not installed. Drives the
    /// "Update available" status bar item and the Settings row. Always nil
    /// when the engine did not start.
    private(set) var pendingUpdateVersion: String?
    /// The "Check for updates automatically" switch.
    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    let version: String

    @ObservationIgnored private let updater: any AppUpdater
    @ObservationIgnored private let resolveAvailability: () -> AppUpdateAvailability
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pending: AppUpdatePendingState?
    @ObservationIgnored private let logger = Logger(
        subsystem: "dev.vatsalsaglani.rafu", category: "AppUpdate")

    init(
        updater: any AppUpdater,
        availability: @escaping () -> AppUpdateAvailability,
        version: String,
        defaults: UserDefaults = .standard
    ) {
        self.updater = updater
        self.resolveAvailability = availability
        self.version = version
        self.defaults = defaults
        self.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
    }

    /// Applies the guards and starts the engine one time. A copy that must
    /// not update makes no engine object and no network request.
    func start() {
        guard availability == nil else { return }
        let availability = resolveAvailability()
        self.availability = availability
        guard availability.isAvailable else {
            logger.info(
                "Updater not started: \(String(describing: availability), privacy: .public)")
            return
        }
        updater.onCanCheckForUpdatesChange = { [weak self] canCheck in
            self?.canCheckForUpdates = canCheck
        }
        // Sparkle checks one time each 24 hours, not at each launch, so a
        // found update is kept over a restart. Only a copy that may update
        // reads or writes the key.
        pending = AppUpdatePendingState(
            storedVersion: defaults.string(forKey: AppUpdatePendingState.defaultsKey),
            runningVersion: version)
        updater.onUpdateEvent = { [weak self] event in
            self?.handle(event)
        }
        do {
            try updater.start(allowedChannels: AppUpdatePolicy.allowedChannels(for: version))
            isRunning = true
            canCheckForUpdates = true
            automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
            publishPending()
        } catch {
            updater.onCanCheckForUpdatesChange = nil
            updater.onUpdateEvent = nil
            pending = nil
            pendingUpdateVersion = nil
            let failure = error as NSError
            logger.error(
                "Updater did not start: domain=\(failure.domain, privacy: .public) code=\(failure.code) \(error.localizedDescription, privacy: .private)"
            )
        }
    }

    /// Applies one engine event, then shows and stores the result.
    private func handle(_ event: AppUpdateEvent) {
        guard var state = pending else { return }
        state.apply(event)
        pending = state
        logger.info("Update event: \(Self.kind(of: event), privacy: .public)")
        publishPending()
    }

    /// Shows the visible version, and writes the pending version to the
    /// defaults only when it changed (a stale key is removed).
    private func publishPending() {
        guard let pending else { return }
        if pendingUpdateVersion != pending.visibleVersion {
            pendingUpdateVersion = pending.visibleVersion
        }
        let key = AppUpdatePendingState.defaultsKey
        let stored = defaults.string(forKey: key)
        guard stored != pending.pendingVersion else { return }
        if let version = pending.pendingVersion {
            defaults.set(version, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func kind(of event: AppUpdateEvent) -> String {
        switch event {
        case .found(let version): "found \(version)"
        case .notFound: "not found"
        case .userChose(.install): "install"
        case .userChose(.skip): "skip"
        case .userChose(.remindLater): "remind later"
        case .cycleFinished: "cycle finished"
        }
    }

    /// The menu item, the Settings button and the status bar item.
    func checkForUpdates() {
        guard isRunning, canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    /// The text under the Settings switch when the updater does not run.
    var unavailableExplanation: String? {
        switch availability {
        case .available: isRunning ? nil : "The updater could not start."
        case .lightning: "Rafu Lightning does not update itself."
        case .developmentBuild: "Development builds do not update themselves."
        case .notConfigured: "Updates are not set up in this build."
        case nil: nil
        }
    }
}
