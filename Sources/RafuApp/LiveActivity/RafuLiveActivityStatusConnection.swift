import Foundation

// The seam to the Settings section's status line (the Settings package
// declares `LiveActivityStatusProviding` and `LiveActivityStatusRegistry`).
// The app's controller calls `connectSettingsStatus()` once at launch.
extension RafuLiveActivityController: LiveActivityStatusProviding {
    /// Called once at launch by the app's controller.
    func connectSettingsStatus() {
        LiveActivityStatusRegistry.provider = self
    }
}
