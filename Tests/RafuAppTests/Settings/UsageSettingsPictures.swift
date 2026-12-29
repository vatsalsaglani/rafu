import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run, as `SettingsPictures`: the states of the Usage page for
/// the pictures beside the design. Invented accounts and numbers only.
@Suite("Pictures of the Usage page", .serialized)
@MainActor
struct UsageSettingsPictures {
    private static let providers: [UsageProviderID] = [
        .claude, .codex, .antigravity, .openCode, .openCodeGo, .grokBuild,
    ]

    @Test("Draws the Usage page", .enabled(if: SettingsPictures.isOn))
    func usage() async throws {
        _ = SettingsPictures()
        try await draw("usage-default")
        try await draw("usage-hover-mode") {
            $0.preview.hover(.ringMode, value: .choice("remaining"), isInside: true)
        }
        try await draw("usage-hover-mono") {
            $0.preview.hover(.ringColours, value: .choice("monochrome"), isInside: true)
        }
        try await draw("usage-hover-title") {
            $0.preview.hover(.titleBarRings, value: .flag(false), isInside: true)
        }
        try await draw("usage-hover-names") {
            $0.preview.hover(.profileNames, value: .flag(false), isInside: true)
        }
        try await draw("usage-hover-order") {
            $0.preview.hover(
                .notchOrder,
                value: .choice("claude,codex,antigravity,openCodeGo,openCode,grokBuild"),
                isInside: true)
        }
        try await draw("usage-new", height: 1_300, enabled: nil, connected: [])
        try await draw("usage-off", enabled: [], connected: [])
        try await draw(
            "usage-open", height: 3_600, connected: [.claude],
            open: .init(
                more: true,
                providers: [.claude, .codex, .openRouter, .cline, .factoryDroid, .qoder]))
    }

    private func draw(
        _ name: String, height: CGFloat = 1_134, enabled: [UsageProviderID]? = providers,
        connected: [UsageProviderID] = [.claude, .codex], open: UsageSettingsPage.Open = .init(),
        prepare: @MainActor (UsageSettingsFixture) -> Void = { _ in }
    ) async throws {
        for (suffix, width) in [("", CGFloat(900)), ("-narrow", 640)] {
            let fixture = try UsageSettingsFixture(
                enabled: enabled, connected: connected, keys: [.openRouter],
                sessions: [.qoder], connectedProfiles: true, order: Self.providers)
            prepare(fixture)
            await fixture.companion.refreshUsage(force: true)?.value
            let defaults = try #require(UserDefaults(suiteName: fixture.suite))
            let window = SettingsWindowModel(pane: .usage)
            try await SettingsPictures.drawView(name + suffix, width: width, height: height) {
                SettingsWindowFrame(window: window) { _ in fixture.page(open: open) }
                    .navigationTitle("Usage")
                    .defaultAppStorage(defaults)
            }
        }
    }
}
