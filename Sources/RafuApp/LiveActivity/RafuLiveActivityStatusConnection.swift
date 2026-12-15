import Foundation

// The seam to the Settings section's status line. The Settings package
// declares `LiveActivityStatusProviding` and `LiveActivityStatusRegistry`;
// the controller already has its members (`statusText`, `canStartAgain`,
// `showsControls`, `startAgain()`). At the merge with that package this file
// declares the conformance and registers the controller:
//
//     extension RafuLiveActivityController: LiveActivityStatusProviding {
//         func connectSettingsStatus() {
//             LiveActivityStatusRegistry.provider = self
//         }
//     }
extension RafuLiveActivityController {
    /// Called once at launch by the app's controller.
    func connectSettingsStatus() {}
}
