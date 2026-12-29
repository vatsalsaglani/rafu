import SwiftUI

/// Settings ▸ Permissions: the macOS permissions that Rafu uses, with the next
/// step for each one.
struct PermissionsSettingsPage: View {
    /// The first use of the shared store reads the states, thus only here.
    var store: PermissionGuideStore?

    var body: some View {
        SettingsPage(.permissions) { PermissionsSettingsSection(store: store ?? .shared) }
    }
}
