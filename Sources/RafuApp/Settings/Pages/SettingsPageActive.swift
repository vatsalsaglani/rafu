import AppKit
import SwiftUI

extension View {
    /// Runs `action` when the page comes into view, and when Rafu becomes
    /// active while the page shows: the user can come back from System
    /// Settings with a changed permission. A page behind another reads nothing.
    func onSettingsPageActive(_ action: @escaping () -> Void) -> some View {
        modifier(SettingsPageActive(action: action))
    }
}

private struct SettingsPageActive: ViewModifier {
    @Environment(\.settingsPageIsShown) private var isShown
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onSettingsPageShown(action)
            .onReceive(
                NotificationCenter.default.publisher(
                    for: NSApplication.didBecomeActiveNotification)
            ) { _ in
                if isShown { action() }
            }
    }
}
