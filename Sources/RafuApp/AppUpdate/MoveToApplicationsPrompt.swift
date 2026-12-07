import AppKit
import OSLog
import RafuCore
import SwiftUI

/// The one-time "Move Rafu to your Applications folder?" sheet. It shows
/// when Rafu runs from Downloads, the Desktop or an App Translocation copy,
/// never in Rafu Lightning. It is a sheet on the first window, never a modal
/// run loop; with no window yet, it waits for the first main window.
final class MoveToApplicationsPrompt {
    private let defaults: UserDefaults
    private let mover = AppMover()
    private var windowObserver: (any NSObjectProtocol)?
    private var pendingMove: (source: URL, destination: URL, updaterAvailable: Bool)?
    private let logger = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "AppUpdate")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Shows the sheet one time when the policy asks for it.
    func startIfNeeded(
        identity: RafuAppIdentity = .current, bundleURL: URL = Bundle.main.bundleURL
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard
            AppLocationPolicy.shouldOfferMove(
                isLightning: identity.isLightning,
                bundlePath: bundleURL.path(percentEncoded: false),
                homeDirectory: home.path(percentEncoded: false),
                offerAlreadyShown: defaults.bool(forKey: AppLocationPolicy.offerShownKey))
        else { return }
        // A translocated copy is read-only; move the original instead.
        let source: URL
        if bundleURL.path(percentEncoded: false).contains("/AppTranslocation/") {
            guard let original = AppTranslocation.originalURL(of: bundleURL) else {
                logger.info("Move to Applications: the original path is not known")
                return
            }
            source = original
        } else {
            source = bundleURL
        }
        let destination = AppLocationPolicy.destination(for: source, homeDirectory: home)
        let updaterAvailable =
            AppUpdatePolicy.availability(
                identity: identity, version: RafuBuildInformation.version, bundle: .main
            ).isAvailable
        pendingMove = (source, destination, updaterAvailable)
        if RafuPopupPresenter.parentWindow() != nil {
            presentPendingMove()
            return
        }
        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard RafuPopupPresenter.parentWindow() != nil else { return }
                self?.presentPendingMove()
            }
        }
    }

    private func presentPendingMove() {
        if let observer = windowObserver {
            NotificationCenter.default.removeObserver(observer)
            windowObserver = nil
        }
        guard let (source, destination, updaterAvailable) = pendingMove else { return }
        pendingMove = nil
        offerMove(source: source, destination: destination, updaterAvailable: updaterAvailable)
    }

    /// A Rafu popup sheet (the decision record about Rafu popups, ADR 0033).
    /// Cancel is the "Not Now" answer. The offer is marked as shown only
    /// after a move that worked or after this answer, so a failed move shows
    /// the offer again at the next launch.
    private func offerMove(source: URL, destination: URL, updaterAvailable: Bool) {
        let message = AppLocationPolicy.offerMessage(
            sourceFolder: source.deletingLastPathComponent().path(percentEncoded: false),
            updaterAvailable: updaterAvailable,
            copyInApplications: FileManager.default.fileExists(
                atPath: AppLocationPolicy.systemApplicationsCopy(for: source)
                    .path(percentEncoded: false)))
        RafuPopupPresenter.presentSheet(size: NSSize(width: 420, height: 220)) { dismiss in
            RafuConfirmPopup(
                symbol: "folder",
                title: "Move Rafu to your Applications folder?",
                message: message,
                actions: [
                    .init("Move and Restart") { [weak self] in
                        dismiss()
                        self?.moveConfirmed(source: source, destination: destination)
                    }
                ],
                defaultActionID: "Move and Restart",
                cancel: { [weak self] in
                    self?.markOfferAnswered()
                    dismiss()
                })
        }
    }

    private func moveConfirmed(source: URL, destination: URL) {
        guard mover.destinationExists(destination) else {
            performMove(source: source, destination: destination, replace: false)
            return
        }
        let message = String(
            format: "Rafu moves the copy at “%@” to the Trash and puts this copy in its place.",
            destination.path(percentEncoded: false))
        RafuPopupPresenter.presentSheet(size: NSSize(width: 420, height: 200)) { dismiss in
            RafuConfirmPopup(
                symbol: "trash",
                title: String(
                    format: "“%@” is already in ~/Applications.", destination.lastPathComponent),
                message: message,
                actions: [
                    .init("Move to Trash and Replace", isDestructive: true) { [weak self] in
                        dismiss()
                        self?.performMove(source: source, destination: destination, replace: true)
                    }
                ],
                cancel: { [weak self] in
                    self?.markOfferAnswered()
                    dismiss()
                })
        }
    }

    private func markOfferAnswered() {
        defaults.set(true, forKey: AppLocationPolicy.offerShownKey)
    }

    private func performMove(source: URL, destination: URL, replace: Bool) {
        let mover = self.mover
        Task {
            do {
                try await mover.move(
                    source: source, to: destination, replaceExisting: replace,
                    trash: { url in _ = try await NSWorkspace.shared.recycle([url]) })
                markOfferAnswered()
                // The terminal link and the Antigravity tool entry now point
                // at a path that is gone. Repair them before the restart, so
                // they are correct also when the quit is cancelled. A failed
                // repair does not stop the restart.
                await AppBundlePathRepair.run(
                    bundledCLI: destination.appending(path: "Contents/SharedSupport/bin/rafu"))
                try AppRelauncher.scheduleRelaunch(of: destination)
                NSApp.terminate(nil)
                // The call returns only when the quit was cancelled (for
                // example, a window asked to save). The move is done.
                RafuPopupPresenter.presentMessage(
                    kind: .info, title: "Rafu moved to ~/Applications.",
                    message: AppLocationPolicy.movedButStillOpenMessage(
                        destinationPath: destination.path(percentEncoded: false)))
            } catch {
                let failure = error as NSError
                logger.error(
                    "Move to Applications failed: domain=\(failure.domain, privacy: .public) code=\(failure.code) \(error.localizedDescription, privacy: .private)"
                )
                RafuPopupPresenter.presentMessage(
                    title: "Rafu could not move to ~/Applications.",
                    message: error.localizedDescription)
            }
        }
    }
}
