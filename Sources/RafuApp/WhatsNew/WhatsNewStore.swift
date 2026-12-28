import Foundation
import RafuCore
import SwiftUI

/// Opens the What's New window: from Help at any time, and by itself one time
/// after an update (`WhatsNewPolicy`). It keeps one key of its own and takes the
/// version change from `AppVersionChange`.
@MainActor
@Observable
final class WhatsNewStore {
    static let shared = WhatsNewStore()

    struct Release {
        let version: String
        let content: WhatsNewContent
    }

    private(set) var release: Release?
    /// The window opened by itself, so it can speak about the update.
    private(set) var isAfterUpdate = false

    @ObservationIgnored let assets: WhatsNewAssets
    @ObservationIgnored private let change: () -> AppVersionChange
    @ObservationIgnored private let isLightning: Bool
    @ObservationIgnored private let introductionIsComplete: () -> Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var didOffer = false
    @ObservationIgnored private var isShown = false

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
        let opens = WhatsNewPolicy.opensAfterLaunch(
            change: change(), isLightning: isLightning,
            introductionIsComplete: introductionIsComplete(),
            lastShownVersion: defaults.string(forKey: WhatsNewPolicy.lastShownVersionKey),
            contentVersions: assets.versions())
        guard opens, load() else { return false }
        isAfterUpdate = true
        return true
    }

    /// Help > What's New in Rafu.
    func open(with openWindow: OpenWindowAction) {
        if !isShown { isAfterUpdate = false }
        openWindow(id: WhatsNewWindow.id)
    }

    /// The content of this version, else the newest one.
    @discardableResult
    func load() -> Bool {
        guard release == nil else { return true }
        guard
            let version = WhatsNewPolicy.versionToShow(
                current: change().current, contentVersions: assets.versions()),
            let content = assets.content(of: version)
        else { return false }
        release = Release(version: version, content: content)
        return true
    }

    /// At the opening and not at the close: after a crash the window does not
    /// come again.
    func windowAppeared() {
        isShown = true
        load()
        guard let release, release.version == change().current else { return }
        defaults.set(release.version, forKey: WhatsNewPolicy.lastShownVersionKey)
    }

    func windowDisappeared() { isShown = false }
}
