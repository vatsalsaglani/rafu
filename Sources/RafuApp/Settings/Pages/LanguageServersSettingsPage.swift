import SwiftUI

/// Settings ▸ Language Servers: servers, packs and trusted workspaces.
struct LanguageServersSettingsPage: View {
    var body: some View {
        SettingsPage(.languageServers) {
            SettingsFormSections { LanguageServersSettingsSection() }
        }
    }
}
