import SwiftUI

/// Settings ▸ Notch & Island: the companion at the top of the screen, alerts
/// and the Dynamic Island.
struct NotchSettingsPage: View {
    var body: some View {
        SettingsPage(.notch) {
            SettingsFormSections {
                NotchSettingsSection()
                TerminalAttentionSettingsSection()
                LiveActivitySettingsSection()
            }
        }
    }
}

/// Where a terminal in the background tells that it needs the user.
struct TerminalAttentionSettingsSection: View {
    @AppStorage("terminalAttentionSurface") private var terminalAttentionSurface =
        TerminalAttentionSurface.both.rawValue

    var body: some View {
        Section {
            LabeledContent("Terminal attention") {
                Picker("Terminal attention", selection: $terminalAttentionSurface) {
                    ForEach(TerminalAttentionSurface.allCases, id: \.rawValue) { surface in
                        Text(surface.displayName).tag(surface.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .rafuFrame(
                    minWidth: SettingsPresentationLayout.minimumPopupWidth,
                    alignment: .trailing
                )
            }
            .help(
                "Where to surface a background terminal session that bells (e.g. an agent CLI finishing or needing input): a system notification, a HUD below the notch, both, or neither. Replies you type are sent to that terminal. macOS will ask to allow notifications the first time a notification would post."
            )
            .settingsAnchor(.terminalAttention)
        } header: {
            Text("Alerts").rafuFormHeader()
        }
    }
}
