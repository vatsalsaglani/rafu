import AppKit
import RafuCore
import SwiftUI

/// The sections of Settings ▸ Permissions: a card for each macOS permission
/// that Rafu uses, and the restart.
///
/// The states are read only while the page shows. A read never makes macOS
/// ask; only a click does.
struct PermissionsSettingsSection: View {
    private let store: PermissionGuideStore
    private let panelController: PermissionGuidePanelController
    @State private var pendingResetPermission: ManagedPermission?
    @State private var isRestartConfirmPresented = false

    init(
        store: PermissionGuideStore = .shared,
        panelController: PermissionGuidePanelController = .shared
    ) {
        self.store = store
        self.panelController = panelController
    }

    var body: some View {
        Group {
            if let restartError = store.restartError {
                SettingsStateBox(
                    icon: "exclamationmark.triangle", title: "Rafu did not restart",
                    text: restartError, needsUser: true)
            } else if store.screenRecordingNeedsRestart {
                SettingsStateBox(
                    .appliesAfterRestart, text: PermissionGuidePolicy.needsRestartNote,
                    button: .init("Restart Rafu…") { isRestartConfirmPresented = true })
            }
            PermissionCardGroup(
                title: SettingsRowID.accessibility.info.section,
                note: PermissionGuidePolicy.helperAppNote
            ) {
                managedCard(.accessibility, row: .accessibility)
                managedCard(.screenRecording, row: .screenRecording)
                card(.automation, anchor: .automation)
            }
            PermissionCardGroup(title: SettingsRowID.microphonePermission.info.section) {
                card(.microphonePermission, anchor: .microphone) {
                    Task { await store.requestMicrophone() }
                }
                card(.systemAudioPermission, anchor: .systemAudio)
            }
            PermissionCardGroup(title: SettingsRowID.notificationsPermission.info.section) {
                card(.notificationsPermission, anchor: .notifications) {
                    Task { await store.requestNotifications() }
                }
            }
            SettingsSection(SettingsRowID.restart.info.section) {
                SettingsAdvanced([.restart]) {
                    SettingsRow(.restart, text: PermissionGuidePolicy.restartNote) {
                        Button("Restart Rafu…") { isRestartConfirmPresented = true }
                            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
        .onSettingsPageActive {
            store.refresh()
            Task { await store.refreshNotifications() }
        }
        .sheet(
            isPresented: Binding(
                get: { pendingResetPermission != nil },
                set: { if !$0 { pendingResetPermission = nil } })
        ) {
            if let permission = pendingResetPermission {
                PermissionConfirmation(
                    copy: PermissionGuidePolicy.resetConfirmation(
                        for: permission, appName: store.appName),
                    confirm: {
                        pendingResetPermission = nil
                        Task { await store.removeOldEntry(for: permission) }
                    }, cancel: { pendingResetPermission = nil })
            }
        }
        .sheet(isPresented: $isRestartConfirmPresented) {
            PermissionConfirmation(
                copy: PermissionGuidePolicy.restartConfirmation(),
                confirm: {
                    isRestartConfirmPresented = false
                    store.restartApp()
                }, cancel: { isRestartConfirmPresented = false })
        }
    }

    /// Accessibility and Screen Recording: Rafu has a guide for them.
    @ViewBuilder
    private func managedCard(_ permission: ManagedPermission, row: SettingsRowID) -> some View {
        if let content = PermissionCardContent.content(row, state: store.pageState) {
            let openGuide = { panelController.show(permission: permission, store: store) }
            PermissionCard(
                row: row, content: content, notice: store.notice(for: permission),
                isWorking: store.resettingPermission == permission,
                perform: { step in
                    if step == .restart { isRestartConfirmPresented = true } else { openGuide() }
                },
                openSystemSettings: {
                    store.openSystemSettings(for: SystemPermissionAnchor(permission))
                },
                menu: {
                    Button("Open the Guide…", action: openGuide)
                    if !store.status(for: permission).isAllowed {
                        Button("Ask macOS") { store.request(permission) }
                        Button("Remove Old Entry…") { pendingResetPermission = permission }
                            .disabled(store.resettingPermission != nil)
                    }
                })
        }
    }

    @ViewBuilder
    private func card(
        _ row: SettingsRowID, anchor: SystemPermissionAnchor, ask: @escaping () -> Void = {}
    ) -> some View {
        if let content = PermissionCardContent.content(row, state: store.pageState) {
            PermissionCard(
                row: row, content: content, perform: { _ in ask() },
                openSystemSettings: { store.openSystemSettings(for: anchor) })
        }
    }
}

/// The question before a reset or a restart.
struct PermissionConfirmation: View {
    let copy: PermissionConfirmationCopy
    let confirm: () -> Void
    let cancel: () -> Void

    var body: some View {
        RafuConfirmPopup(
            title: copy.title, message: copy.message,
            actions: [.init(copy.confirmButtonTitle, isDestructive: true, perform: confirm)],
            cancel: cancel)
    }
}

/// Goes to the settings of a feature that uses a permission.
enum PermissionUsePage {
    static func open(_ page: SettingsPane) {
        switch page {
        case .voice: SettingsPaneRouter.shared.request(.voice)
        case .meetings: SettingsPaneRouter.shared.request(.meetings)
        default: SettingsPaneRouter.shared.request(page, row: .terminalAttention)
        }
    }
}
