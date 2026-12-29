import SwiftUI

/// Settings ▸ Usage: rings, the order at the notch, and the providers.
struct UsageSettingsPage: View {
    var body: some View {
        SettingsPage(.usage) {
            SettingsFormSections { UsageSettingsSection() }
        }
    }
}
