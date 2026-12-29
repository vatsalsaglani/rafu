import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// The guide has the title row of the Settings window, not the grey title bar.
@Suite("The window of the permission guide")
@MainActor
struct PermissionGuideWindowTests {
    @Test("No grey title bar, and the title row moves the window", .timeLimit(.minutes(1)))
    func chrome() async throws {
        let suite = TestDefaultsSuite.name("permission-guide-window")
        defer { TestDefaultsSuite.remove(suite) }
        let store = PermissionGuideStore(
            systemStatus: FakeSystemPermissionStatus(), actions: FakePermissionSystemActions(),
            defaults: try #require(UserDefaults(suiteName: suite)),
            versionChange: .unchanged(current: "0.1.31-beta"),
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning",
            bundleURL: URL(filePath: "/Applications/Rafu Lightning.app"), appName: "Rafu Lightning")
        let size = PermissionGuidePanelGeometry.size
        let panel = PermissionGuidePanel(
            contentRect: NSRect(origin: .zero, size: size), permission: .accessibility)
        // The content draws in the zone of the title bar, thus the window has
        // the size that places it beside System Settings.
        #expect(panel.frame.size == size)
        let host = NSHostingView(
            rootView: PermissionGuidePanelView(
                permission: .accessibility, store: store, onClose: {}
            )
            .rafuTheme(RafuThemeCatalog.indigo))
        host.sizingOptions = []
        panel.contentView = host
        await PreviewRig.settle(host, 10)

        #expect(panel.titleVisibility == .hidden && panel.titlebarAppearsTransparent)
        #expect(panel.styleMask.contains([.fullSizeContentView, .closable, .nonactivatingPanel]))
        #expect(!panel.styleMask.contains(.utilityWindow))
        #expect(host.safeAreaInsets.top == 0)
        // `SettingsTitleRow` moves it. A drag of the Rafu icon does not.
        #expect(!panel.isMovable && !panel.isMovableByWindowBackground)
        #expect(panel.level == .floating && !panel.hidesOnDeactivate)
        // VoiceOver and the Window menu read the title of the window.
        #expect(panel.title == "Accessibility Guide")
    }

    @Test("Escape closes the guide")
    func escape() throws {
        let source = try String(
            contentsOf: SettingsSourceRoot.url.appending(
                path: "Permissions/PermissionGuidePanel.swift"), encoding: .utf8)
        #expect(source.contains(".onExitCommand(perform: onClose)"))
    }
}
