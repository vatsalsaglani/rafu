import RafuCore
import SwiftUI

/// Settings ▸ Ensemble ▸ Views in replies: lets an agent correct a view that Rafu
/// cannot draw, and deletes the copies that Rafu keeps of the views.
struct SavedViewsSettingsSection: View {
    let views: ChatRichViews
    @Bindable var check: ChatViewCheckSwitch
    @State private var count: Int?
    @State private var isConfirming = false
    @State private var isDeleting = false
    @State private var result: Result?

    private enum Result {
        case deleted
        case failed(String)
    }

    var body: some View {
        SettingsSection(SettingsRowID.savedViews.info.section) {
            SettingsSwitchRow(
                .correctViews, isOn: $check.isOn,
                text: EnsembleSettingsPresentation.correctViews(
                    check.isOn, areViewsOn: check.areViewsOn))
            SettingsRow(
                .savedViews, text: EnsembleSettingsPresentation.savedViews(count),
                control: { EmptyView() },
                actions: {
                    Button("Delete Saved Views…", role: .destructive) { isConfirming = true }
                        .buttonStyle(RafuDestructiveButtonStyle())
                        .disabled((count ?? 0) == 0 || isDeleting)
                },
                below: {
                    switch result {
                    case .deleted:
                        SettingsNoticeLine(
                            symbol: "checkmark.circle", text: "The saved views are deleted.")
                    case .failed(let message):
                        SettingsNoticeLine(symbol: "exclamationmark.triangle", text: message)
                    case nil: EmptyView()
                    }
                })
        }
        .task { count = await views.savedCount() }
        .sheet(isPresented: $isConfirming) {
            RafuConfirmPopup(
                symbol: "trash", title: "Delete all saved views?",
                message: EnsembleSettingsPresentation.deleteSavedViews,
                actions: [
                    .init("Delete Saved Views", isDestructive: true) {
                        isConfirming = false
                        delete()
                    }
                ]
            ) {
                isConfirming = false
            }
        }
    }

    private func delete() {
        isDeleting = true
        result = nil
        Task(name: "Delete all saved views") {
            do throws(ChatViewStoreError) {
                try await views.removeAll()
                result = .deleted
            } catch {
                result = .failed(error.message)
            }
            count = await views.savedCount()
            isDeleting = false
        }
    }
}
