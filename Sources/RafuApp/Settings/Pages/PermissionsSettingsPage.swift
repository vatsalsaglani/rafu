import SwiftUI

/// Settings ▸ Permissions: the macOS permissions that Rafu uses.
struct PermissionsSettingsPage: View {
    var body: some View {
        SettingsPage(.permissions) {
            SettingsFormSections { PermissionsSettingsSection() }
        }
    }
}
