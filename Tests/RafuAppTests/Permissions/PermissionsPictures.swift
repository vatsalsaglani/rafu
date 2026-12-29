import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run, as `SettingsPictures`: the states of the Permissions
/// page and of the guide. The states are invented: nothing here asks macOS or
/// reads a real permission.
@Suite("Pictures of the Permissions page", .serialized)
@MainActor
struct PermissionsPictures {
    private func makeStore(
        _ suite: String, _ status: FakeSystemPermissionStatus, hasOlderEntry: Bool = false
    ) throws -> PermissionGuideStore {
        let defaults = try #require(UserDefaults(suiteName: suite))
        if hasOlderEntry {
            for permission in [ManagedPermission.accessibility, .screenRecording] {
                defaults.set("0.1.30-beta", forKey: permission.allowedInVersionDefaultsKey)
            }
        }
        return PermissionGuideStore(
            systemStatus: status, actions: FakePermissionSystemActions(), defaults: defaults,
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(filePath: "/Applications/Rafu Lightning.app"), appName: "Rafu Lightning")
    }

    @Test("Draws the Permissions page", .enabled(if: SettingsPictures.isOn))
    func page() async throws {
        _ = SettingsPictures()
        try await draw("permissions-default") { _, _ in }
        try await draw("permissions-restart", showsAdvanced: true) { status, store in
            status.set(accessibility: true, screenRecording: true, microphone: .allowed)
            store.refresh()
        }
        try await draw("permissions-older", hasOlderEntry: true) { status, _ in
            status.set(accessibility: false, screenRecording: false, microphone: .denied)
        }
    }

    private func draw(
        _ name: String, hasOlderEntry: Bool = false, showsAdvanced: Bool = false,
        prepare: (FakeSystemPermissionStatus, PermissionGuideStore) -> Void
    ) async throws {
        for (suffix, width) in [("", CGFloat(900)), ("-narrow", 640)] {
            let suite = TestDefaultsSuite.name("permissions-picture")
            defer { TestDefaultsSuite.remove(suite) }
            let status = FakeSystemPermissionStatus()
            let store = try makeStore(suite, status, hasOlderEntry: hasOlderEntry)
            prepare(status, store)
            store.refresh()
            let window = SettingsWindowModel(pane: .permissions)
            if showsAdvanced { window.toggleAdvanced(SettingsRowID.restart.info.sectionID) }
            try await SettingsPictures.drawView(name + suffix, width: width, height: 820) {
                SettingsWindowFrame(window: window) { _ in PermissionsSettingsPage(store: store) }
                    .navigationTitle("Permissions")
            }
        }
    }

    @Test("Draws the cards with the next step open", .enabled(if: SettingsPictures.isOn))
    func nextSteps() async throws {
        _ = SettingsPictures()
        let older = PermissionPageState(
            accessibility: .allowedForOlderCopy(previousVersion: "0.1.30-beta"),
            screenRecording: .notAllowed, notifications: .denied)
        let rows: [SettingsRowID] = [
            .accessibility, .screenRecording, .automation, .microphonePermission,
            .systemAudioPermission, .notificationsPermission,
        ]
        try await SettingsPictures.drawView("permissions-next", width: 640, height: 900) {
            PermissionCardGroup(title: "Next steps") {
                ForEach(rows, id: \.self) { row in
                    if let content = PermissionCardContent.content(row, state: older) {
                        PermissionCard(
                            row: row, content: content, showsNext: true, perform: { _ in },
                            openSystemSettings: {})
                    }
                }
            }
            .padding(14)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(RafuThemeCatalog.indigo.palette.appBackground)
        }
    }

    @Test("Draws the guide", .enabled(if: SettingsPictures.isOn))
    func guide() async throws {
        _ = SettingsPictures()
        let suite = TestDefaultsSuite.name("permissions-guide-picture")
        defer { TestDefaultsSuite.remove(suite) }
        let status = FakeSystemPermissionStatus()
        let store = try makeStore(suite, status)
        try await drawGuide("guide-1", .screenRecording, store)
        try await drawGuide("guide-2", .screenRecording, store, hasOpenedList: true)
        status.set(accessibility: true, screenRecording: true, microphone: .notAsked)
        store.refresh()
        try await drawGuide("guide-3", .screenRecording, store, hasOpenedList: true)
        try await drawGuide("guide-done", .accessibility, store, hasOpenedList: true)

        let olderSuite = TestDefaultsSuite.name("permissions-guide-older-picture")
        defer { TestDefaultsSuite.remove(olderSuite) }
        let older = try makeStore(olderSuite, .init(), hasOlderEntry: true)
        try await drawGuide("guide-older", .accessibility, older)
    }

    private func drawGuide(
        _ name: String, _ permission: ManagedPermission, _ store: PermissionGuideStore,
        hasOpenedList: Bool = false
    ) async throws {
        let size = PermissionGuidePanelGeometry.size
        try await SettingsPictures.drawView(name, width: size.width, height: size.height) {
            PermissionGuidePanelView(
                permission: permission, store: store, hasOpenedList: hasOpenedList, onClose: {}
            )
            .navigationTitle("\(permission.title) Guide")
        }
    }
}
