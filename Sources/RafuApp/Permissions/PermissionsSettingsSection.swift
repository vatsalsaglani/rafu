import AppKit
import RafuCore
import SwiftUI

/// Accessible state badge showing both an SF Symbol icon and a state word,
/// never colour alone.
struct PermissionStatusBadge: View {
    let presentation: PermissionStatusPresentation

    var body: some View {
        HStack(spacing: RafuMetrics.space1) {
            Image(systemName: presentation.symbolName)
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            Text(presentation.word)
                .font(.rafu(.callout).weight(.medium))
                .foregroundStyle(textColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.word)
    }

    private var iconColor: Color {
        switch presentation.tone {
        case .positive: .green
        case .warning: .orange
        case .muted: .secondary
        }
    }

    private var textColor: Color {
        switch presentation.tone {
        case .positive: .primary
        case .warning: .primary
        case .muted: .secondary
        }
    }
}

/// Settings ▸ Permissions. Returns grouped `Form` sections for Accessibility,
/// Screen Recording, Automation, Microphone, System Audio, and Restart.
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
        Section {
            ManagedPermissionRow(
                permission: .accessibility,
                store: store,
                onOpenGuide: { panelController.show(permission: .accessibility, store: store) },
                onRequestReset: { pendingResetPermission = .accessibility }
            )
            .settingsAnchor(.accessibility)

            ManagedPermissionRow(
                permission: .screenRecording,
                store: store,
                onOpenGuide: { panelController.show(permission: .screenRecording, store: store) },
                onRequestReset: { pendingResetPermission = .screenRecording }
            )
            .settingsAnchor(.screenRecording)

            AutomationPermissionRow(store: store)
                .settingsAnchor(.automation)
        } header: {
            Text("Computer Use").rafuFormHeader()
        } footer: {
            Text(PermissionGuidePolicy.helperAppNote).rafuFormFooter()
        }

        Section {
            MicrophonePermissionRow(store: store)
                .settingsAnchor(.microphonePermission)
            SystemAudioPermissionRow(store: store)
                .settingsAnchor(.systemAudioPermission)
        } header: {
            Text("Audio").rafuFormHeader()
        } footer: {
            Text(
                "Voice and Meetings keep their own settings in Settings ▸ Voice and Settings ▸ Meetings."
            ).rafuFormFooter()
        }

        Section {
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                Text(
                    "Screen Recording takes effect after you restart Rafu. Restarting stops all terminals and agents in Rafu."
                )
                .font(.rafu(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                Button("Restart Rafu") {
                    isRestartConfirmPresented = true
                }
                .accessibilityLabel("Restart Rafu")
                .accessibilityHint("Stops all terminals and agents in Rafu, then opens Rafu again.")

                if let restartError = store.restartError {
                    PermissionInlineNotice(
                        notice: PermissionActionNotice(message: restartError, isError: true))
                }
            }
            .padding(.vertical, RafuMetrics.space1)
            .settingsAnchor(.restart)
        } header: {
            Text("Restart").rafuFormHeader()
        }
        .onSettingsPageShown {
            store.refresh()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            store.refresh()
        }
        .sheet(
            isPresented: Binding(
                get: { pendingResetPermission != nil },
                set: { if !$0 { pendingResetPermission = nil } })
        ) {
            if let permission = pendingResetPermission {
                let copy = PermissionGuidePolicy.resetConfirmation(
                    for: permission, appName: store.appName)
                RafuConfirmPopup(
                    title: copy.title,
                    message: copy.message,
                    actions: [
                        .init(copy.confirmButtonTitle, isDestructive: true) {
                            pendingResetPermission = nil
                            Task { await store.removeOldEntry(for: permission) }
                        }
                    ]
                ) {
                    pendingResetPermission = nil
                }
            }
        }
        .sheet(isPresented: $isRestartConfirmPresented) {
            let copy = PermissionGuidePolicy.restartConfirmation()
            RafuConfirmPopup(
                title: copy.title,
                message: copy.message,
                actions: [
                    .init(copy.confirmButtonTitle, isDestructive: true) {
                        isRestartConfirmPresented = false
                        store.restartApp()
                    }
                ]
            ) {
                isRestartConfirmPresented = false
            }
        }
    }
}

private struct ManagedPermissionRow: View {
    let permission: ManagedPermission
    let store: PermissionGuideStore
    let onOpenGuide: () -> Void
    let onRequestReset: () -> Void

    var body: some View {
        let status = store.status(for: permission)
        let presentation = PermissionGuidePolicy.presentation(for: status)

        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Text(permission.title)
                    .font(.rafu(.body).weight(.medium))
                Spacer(minLength: RafuMetrics.space2)
                PermissionStatusBadge(presentation: presentation)
            }

            Text(permission.purposeText)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space1) {
                Image(systemName: "exclamationmark.shield")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(PermissionGuidePolicy.terminalRiskNotice)
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            if status.isOlderCopy {
                Text(
                    "Select \(store.appName) in the list and click the minus button. Then drag the icon from the guide into the list."
                )
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if permission.requiresRestartAfterGrant {
                Text(PermissionGuidePolicy.screenRecordingRestartNote)
                    .font(.rafu(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: RafuMetrics.space2) {
                Button("Open Guide…", action: onOpenGuide)
                    .accessibilityLabel("Open \(permission.title) guide")

                if !status.isAllowed {
                    Button("Ask macOS") {
                        store.request(permission)
                    }
                    .accessibilityLabel("Ask macOS for \(permission.title) permission")
                }

                Button("Open System Settings") {
                    store.openSystemSettings(for: SystemPermissionAnchor(permission))
                }
                .accessibilityLabel("Open System Settings for \(permission.title)")

                if !status.isAllowed {
                    Button("Remove Old Entry…", action: onRequestReset)
                        .disabled(store.resettingPermission != nil)
                        .accessibilityLabel("Remove old \(permission.title) entry")
                }
            }

            if store.resettingPermission == permission {
                ProgressView("Removing old entry…")
                    .controlSize(.small)
            }

            if let notice = store.notice(for: permission) {
                PermissionInlineNotice(notice: notice)
            }
        }
        .padding(.vertical, RafuMetrics.space1)
    }
}

private struct AutomationPermissionRow: View {
    let store: PermissionGuideStore

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Text("Automation")
                    .font(.rafu(.body).weight(.medium))
                Spacer(minLength: RafuMetrics.space2)
                PermissionStatusBadge(
                    presentation: PermissionGuidePolicy.managedInSystemSettingsPresentation)
            }

            Text(PermissionGuidePolicy.automationDescription)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Open System Settings") {
                store.openSystemSettings(for: .automation)
            }
            .accessibilityLabel("Open System Settings for Automation")
        }
        .padding(.vertical, RafuMetrics.space1)
    }
}

private struct MicrophonePermissionRow: View {
    let store: PermissionGuideStore

    var body: some View {
        let presentation = PermissionGuidePolicy.microphonePresentation(for: store.microphoneAccess)

        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Text("Microphone")
                    .font(.rafu(.body).weight(.medium))
                Spacer(minLength: RafuMetrics.space2)
                PermissionStatusBadge(presentation: presentation)
            }

            Text(PermissionGuidePolicy.microphoneDescription)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: RafuMetrics.space2) {
                if store.microphoneAccess == .notAsked {
                    Button("Ask macOS") {
                        Task { await store.requestMicrophone() }
                    }
                    .accessibilityLabel("Ask macOS for Microphone permission")
                }

                Button("Open System Settings") {
                    store.openSystemSettings(for: .microphone)
                }
                .accessibilityLabel("Open System Settings for Microphone")

                Button("Voice Settings") {
                    SettingsPaneRouter.shared.request(.voice)
                }
                .accessibilityLabel("Open Voice settings")

                Button("Meetings Settings") {
                    SettingsPaneRouter.shared.request(.meetings)
                }
                .accessibilityLabel("Open Meetings settings")
            }
        }
        .padding(.vertical, RafuMetrics.space1)
    }
}

private struct SystemAudioPermissionRow: View {
    let store: PermissionGuideStore

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                Text("System Audio")
                    .font(.rafu(.body).weight(.medium))
                Spacer(minLength: RafuMetrics.space2)
                PermissionStatusBadge(
                    presentation: PermissionGuidePolicy.managedInSystemSettingsPresentation)
            }

            Text(PermissionGuidePolicy.systemAudioDescription)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: RafuMetrics.space2) {
                Button("Open System Settings") {
                    store.openSystemSettings(for: .systemAudio)
                }
                .accessibilityLabel("Open System Settings for System Audio")

                Button("Meetings Settings") {
                    SettingsPaneRouter.shared.request(.meetings)
                }
                .accessibilityLabel("Open Meetings settings")
            }
        }
        .padding(.vertical, RafuMetrics.space1)
    }
}

private struct PermissionInlineNotice: View {
    let notice: PermissionActionNotice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space1) {
            Image(systemName: notice.isError ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(notice.isError ? .orange : .secondary)
                .accessibilityHidden(true)
            Text(notice.message)
                .font(.rafu(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
