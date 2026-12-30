import Foundation
import RafuCore
import SwiftUI

/// Opens the What's New window: from Help at any time, and by itself one time
/// after an update (`WhatsNewPolicy`). An update over more than one version shows
/// one tour. It keeps two keys of its own and takes the version change from
/// `AppVersionChange`.
@MainActor
@Observable
final class WhatsNewStore {
    static let shared = WhatsNewStore()

    private(set) var tour: WhatsNewTour?
    /// The window opened by itself, so it can speak about the update.
    private(set) var isAfterUpdate = false

    @ObservationIgnored let assets: WhatsNewAssets
    @ObservationIgnored private let change: () -> AppVersionChange
    @ObservationIgnored private let isLightning: Bool
    @ObservationIgnored private let introductionIsComplete: () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var didOffer = false
    @ObservationIgnored private var isShown = false
    /// The version that the user came from, while the automatic tour is in `tour`.
    @ObservationIgnored private var tourFloor: String?

    init(
        assets: WhatsNewAssets = .bundled,
        change: @escaping () -> AppVersionChange = { AppVersionChange.thisLaunch },
        isLightning: Bool = RafuAppIdentity.current.isLightning,
        introductionIsComplete: @escaping () -> Bool = { OnboardingCompletionStore().hasCompleted },
        defaults: UserDefaults = .standard
    ) {
        self.assets = assets
        self.change = change
        self.isLightning = isLightning
        self.introductionIsComplete = introductionIsComplete
        self.defaults = defaults
    }

    // MARK: Opening

    /// Each workspace window calls this after its restoration. Only the first
    /// call of the process does something, so a second window opens nothing.
    func offerAfterLaunch(with openWindow: OpenWindowAction) {
        guard takeOffer() else { return }
        Task {
            // The restored workspace draws and gets the keyboard first.
            try? await Task.sleep(for: .milliseconds(700))
            openWindow(id: WhatsNewWindow.id)
        }
    }

    /// True when the window must open now.
    func takeOffer() -> Bool {
        guard !didOffer else { return false }
        didOffer = true
        guard
            let new = WhatsNewPolicy.versionsAfterLaunch(
                change: change(), isLightning: isLightning,
                introductionIsComplete: introductionIsComplete(),
                lastShownVersion: defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey),
                contentVersions: assets.versions()),
            let tour = tour(of: new.versions)
        else { return false }
        self.tour = tour
        tourFloor = new.floor
        isAfterUpdate = true
        return true
    }

    /// Help > What's New in Rafu.
    func open(with openWindow: OpenWindowAction) {
        if !isShown { isAfterUpdate = false }
        openWindow(id: WhatsNewWindow.id)
    }

    /// The tour for Help, when no tour is there yet.
    private func load() {
        guard tour == nil else { return }
        tour = tour(
            of: WhatsNewPolicy.versionsForMenu(
                current: change().current,
                lastShownVersion: defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey),
                lastTourFloor: defaults.string(forKey: WhatsNewPolicy.lastTourFloorKey),
                contentVersions: assets.versions()))
    }

    /// A version with a file that is not valid gives no page.
    private func tour(of versions: [String]) -> WhatsNewTour? {
        WhatsNewTour(
            releases: versions.compactMap { version in
                assets.content(of: version).map { (version, $0) }
            })
    }

    /// At the opening and not at the close: after a crash the window does not
    /// come again.
    func windowAppeared() {
        isShown = true
        load()
        let current = change().current
        guard let newest = tour?.versions.first,
            WhatsNewPolicy.recordsShown(
                current: current, newestInTour: newest,
                lastShownVersion: defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey))
        else { return }
        defaults.set(current, forKey: WhatsNewPolicy.lastShownVersionKey)
        // Nil removes the key: the tour of an older update is over.
        defaults.set(tourFloor, forKey: WhatsNewPolicy.lastTourFloorKey)
    }

    func windowDisappeared() { isShown = false }
}
