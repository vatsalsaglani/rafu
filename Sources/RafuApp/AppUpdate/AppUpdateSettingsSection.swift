import SwiftUI

/// Settings section "Updates": the automatic-check switch and a manual
/// check. Rafu installs an update only after the user clicks Install in the
/// update alert.
struct AppUpdateSettingsSection: View {
    @Bindable var store: AppUpdateStore

    init(store: AppUpdateStore = .shared) {
        self.store = store
    }

    var body: some View {
        let reason = GeneralSettingsPresentation.updateReason(
            isRunning: store.isRunning, explanation: store.unavailableExplanation)
        SettingsSection(SettingsRowID.automaticUpdates.info.section) {
            if let version = store.pendingUpdateVersion {
                SettingsRow(
                    .availableUpdate, title: "Rafu \(version) is available",
                    text: GeneralSettingsPresentation.availableUpdate
                ) {
                    Button("Show Update…") { store.checkForUpdates() }
                        .buttonStyle(RafuProminentButtonStyle(compact: true))
                        .disabled(!store.canCheckForUpdates)
                }
            }
            automaticUpdates(reason: reason)
            SettingsRow(
                .checkForUpdates,
                text: GeneralSettingsPresentation.checkNow(
                    version: store.version, isBusy: store.isRunning && !store.canCheckForUpdates),
                reason: reason
            ) {
                Button("Check for Updates…") { store.checkForUpdates() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!store.canCheckForUpdates)
            }
        }
    }

    /// The request tells nothing about this Mac, thus the info button says it
    /// and the row has no mark.
    private func automaticUpdates(reason: String?) -> some View {
        // A copy that cannot update itself does not check each day.
        let text =
            reason == nil
            ? GeneralSettingsPresentation.automaticUpdates(store.automaticallyChecksForUpdates)
            : nil
        return SettingsRow(
            .automaticUpdates, text: text, reason: reason, leavesNow: false, isSpokenByControl: true
        ) {
            Toggle(
                SettingsRowID.automaticUpdates.title, isOn: $store.automaticallyChecksForUpdates
            )
            .toggleStyle(CustomizeSwitchStyle())
            .accessibilityHint(SettingsRowSpeech.hint(marks: [], text: text, reason: reason))
        }
    }
}

/// "Check for Updates…" in the app menu. It is disabled when the updater
/// did not start (Rafu Lightning, a development build, or a build without
/// an update feed) and while a check runs.
struct CheckForUpdatesCommand: View {
    var store: AppUpdateStore = .shared

    var body: some View {
        Button("Check for Updates…") {
            store.checkForUpdates()
        }
        .disabled(!store.canCheckForUpdates)
    }
}
