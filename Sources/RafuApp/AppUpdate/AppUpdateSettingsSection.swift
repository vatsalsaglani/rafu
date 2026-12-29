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
        Section {
            if let version = store.pendingUpdateVersion {
                LabeledContent("Rafu \(version) is available") {
                    Button("Show Update…") {
                        store.checkForUpdates()
                    }
                    .disabled(!store.canCheckForUpdates)
                }
                .settingsAnchor(.availableUpdate)
            }
            Toggle("Check for updates automatically", isOn: $store.automaticallyChecksForUpdates)
                .disabled(!store.isRunning)
                .help("Rafu looks for a new version one time each day")
                .settingsAnchor(.automaticUpdates)
            LabeledContent("Version \(store.version)") {
                Button("Check for Updates…") {
                    store.checkForUpdates()
                }
                .disabled(!store.canCheckForUpdates)
            }
            .settingsAnchor(.checkForUpdates)
        } header: {
            Text("Updates").rafuFormHeader()
        } footer: {
            Text(
                store.unavailableExplanation
                    ?? "Rafu installs an update only after you click Install. It sends no information about your Mac."
            ).rafuFormFooter()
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
