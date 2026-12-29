import SwiftUI

/// Settings ▸ Ensemble: what agents may do on the board, images from the web
/// and haptics.
struct EnsembleSettingsPage: View {
    var body: some View {
        SettingsPage(.ensemble) {
            SettingsFormSections {
                EnsembleSettingsSection()
                ImageTrustSettingsSection()
                EnsembleHapticsSettingsSection()
            }
        }
    }
}

/// The haptics of the board.
struct EnsembleHapticsSettingsSection: View {
    @AppStorage(RafuHaptics.canvasHapticsDefaultsKey) private var canvasHapticsEnabled = true

    var body: some View {
        Section {
            Toggle("Haptic feedback on the Ensemble", isOn: $canvasHapticsEnabled)
                .settingsAnchor(.haptics)
        } header: {
            Text("Feel").rafuFormHeader()
        } footer: {
            Text("Plays only on Force Touch trackpads.").rafuFormFooter()
        }
    }
}
