import SwiftUI

/// "Update available" in the workspace status bar, before the memory value.
/// It shows only when Sparkle found an update that the user did not install
/// (for example after "Remind Me Later"). A click runs the same check as
/// "Check for Updates…", so Sparkle shows its update window again. It is an
/// addition: Sparkle's own alert for a scheduled check stays as it is.
struct AppUpdateStatusItem: View {
    var store: AppUpdateStore = .shared

    var body: some View {
        if let version = store.pendingUpdateVersion {
            Button {
                store.checkForUpdates()
            } label: {
                Label(AppUpdateStatusPresentation.label, systemImage: "arrow.down.circle")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .disabled(!store.canCheckForUpdates)
            .help(AppUpdateStatusPresentation.help(version: version))
            .accessibilityLabel(AppUpdateStatusPresentation.accessibilityLabel(version: version))
            .accessibilityHint(AppUpdateStatusPresentation.accessibilityHint)
        }
    }
}

/// The words of the status bar item. A symbol and words, never colour only.
nonisolated enum AppUpdateStatusPresentation {
    static let label = "Update available"
    static let accessibilityHint = "Shows the update window"

    static func help(version: String) -> String {
        "Rafu \(version) is available. Click to see the update."
    }

    static func accessibilityLabel(version: String) -> String {
        "Update available, Rafu \(version)"
    }
}
