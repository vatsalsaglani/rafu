import SwiftUI

/// "Start Live Activity again" in the workspace status bar. It shows only
/// when the activity ended or macOS did not accept it, and Rafu does not
/// try again by itself. All windows read the one controller, so one click
/// removes the item from every window.
struct LiveActivityStartAgainStatusItem: View {
    var controller: RafuLiveActivityController = .shared

    var body: some View {
        if controller.status.showsStartAgainInWindow {
            Button {
                controller.startAgain()
            } label: {
                Label(LiveActivityWindowPresentation.label, systemImage: "arrow.clockwise")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help(LiveActivityWindowPresentation.help(status: controller.status.text))
            .accessibilityLabel(LiveActivityWindowPresentation.label)
            .accessibilityValue(controller.status.text)
        }
    }
}

/// "Start Live Activity Again" in the app menu. A build without the feature
/// has no item; with nothing to start again it is disabled.
struct LiveActivityStartAgainCommand: View {
    var controller: RafuLiveActivityController = .shared

    var body: some View {
        if LiveActivitySettingsModel.isFeatureBuilt {
            Button(LiveActivityWindowPresentation.menuTitle) {
                controller.startAgain()
            }
            .disabled(!controller.canStartAgain)
        }
    }
}

/// The words of the status bar item and the menu item. A symbol and words,
/// never colour only.
nonisolated enum LiveActivityWindowPresentation {
    static let label = "Start Live Activity again"
    static let menuTitle = "Start Live Activity Again"

    /// `status` is the status line of Settings; some of these lines end
    /// with a full stop and some do not.
    static func help(status: String) -> String {
        let sentence = status.hasSuffix(".") ? status : status + "."
        return "\(sentence) Click to start the Live Activity again."
    }
}
