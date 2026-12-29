import SwiftUI

/// Settings ▸ Voice: talk to Rafu, what goes to OpenAI, and the cost.
struct VoiceSettingsPage: View {
    var body: some View {
        SettingsPage(.voice) {
            SettingsFormSections { VoiceSettingsSection() }
        }
    }
}
