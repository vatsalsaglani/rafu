import SwiftUI

/// Settings ▸ Providers & keys: the providers for commit messages, voice and theme design.
struct ProvidersSettingsPage: View {
    var body: some View {
        SettingsPage(.providers) {
            SettingsFormSections { AIProviderSettingsSection() }
        }
    }
}
