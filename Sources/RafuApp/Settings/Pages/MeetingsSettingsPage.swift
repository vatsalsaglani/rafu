import SwiftUI

/// Settings ▸ Meetings: the settings hook of the Meetings feature.
struct MeetingsSettingsPage: View {
    var body: some View {
        SettingsPage(.meetings) {
            SettingsFormSections { MeetingsSettingsPaneHost() }
        }
    }
}
