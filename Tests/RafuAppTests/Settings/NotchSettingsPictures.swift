import AppKit
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. Draws Settings ▸ Notch & Island with the same rules
/// and the same environment variables as `SettingsPictures`.
@Suite("Pictures of Notch & Island", .serialized)
@MainActor
struct NotchSettingsPictures {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private nonisolated static let folder = environment["RAFU_SETTINGS_PICTURES"]
    private nonisolated static let isOn =
        folder != nil && environment["CFFIXED_USER_HOME"]?.isEmpty == false
    private nonisolated static let only = environment["RAFU_SETTINGS_SHOTS"] ?? ""
    private static let size = environment["RAFU_SETTINGS_SIZE"] ?? "standard"

    private struct Shot {
        var name: String
        var mac = NotchCompanionSurface.island
        var example = NotchSettingsPage.Example()
        var width = SettingsPresentationLayout.windowWidth
        var height: CGFloat = 678
        var defaults: [String: Any] = [:]
        var isSupported = true
        var hover: (SettingsRowID, SettingsPreviewValue)?
        var showsAdvanced = false
    }

    init() {
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        domain[AppearanceOption.interfaceTextSize.key] = Self.size
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    @Test("Draws the page", .enabled(if: isOn, "only with RAFU_SETTINGS_PICTURES"))
    func pages() async throws {
        // As the app does on macOS 26 and later.
        MeetingsCompanionGate.shared.setRecorderRegistered(true)
        defer { MeetingsCompanionGate.shared.setRecorderRegistered(false) }
        let island = [LiveActivitySettingsKeys.enabled: true]
        var shots = [
            Shot(name: "notch"),
            Shot(name: "notch-page", height: 1_270),
            Shot(name: "notch-full", height: 1_420, defaults: island, showsAdvanced: true),
            Shot(name: "notch-full-off", height: 1_420, defaults: ["notchCompanionEnabled": false]),
            Shot(name: "notch-full-old", height: 1_420, isSupported: false),
            Shot(name: "notch-narrow", width: 640),
            Shot(name: "notch-narrow-full", width: 640, height: 1_900, defaults: island),
            Shot(
                name: "notch-preview",
                hover: (.companionPosition, .choice(UsageGlancePosition.menuBar.rawValue))),
        ]
        for (kind, mac) in [
            ("notch", NotchCompanionSurface.notch), ("island", .island), ("plain", .pill),
        ] {
            for moment in MacTopEdge.Moment.allCases {
                shots.append(
                    Shot(
                        name: "state-\(kind)-\(moment.rawValue)", mac: mac,
                        example: .init(moment: moment), height: 330,
                        defaults: ["notchPillOnPlainDisplays": true].merging(island) { $1 }))
                shots.append(
                    Shot(
                        name: "state-\(kind)-bar-\(moment.rawValue)", mac: mac,
                        example: .init(moment: moment), height: 330,
                        defaults: [
                            "notchUsageGlancePosition": UsageGlancePosition.menuBar.rawValue,
                            "terminalAttentionSurface": "notification",
                            LiveActivitySettingsKeys.enabled: true,
                            LiveActivitySettingsKeys.showsRequestText: false,
                        ]))
            }
        }
        for moment in MacTopEdge.Moment.allCases {
            shots.append(
                Shot(
                    name: "narrow-\(moment.rawValue)", example: .init(moment: moment), width: 640,
                    height: 420, defaults: island))
        }
        for look in RafuMascotYarnLook.allCases {
            let stored = [RafuMascotYarnLook.key: look.rawValue]
            shots.append(Shot(name: "yarn-\(look.rawValue)", defaults: stored))
            shots.append(Shot(name: "yarn-narrow-\(look.rawValue)", width: 640, defaults: stored))
        }
        shots.append(
            Shot(
                name: "yarn-pointer",
                hover: (.mascotYarn, .choice(RafuMascotYarnLook.spaceDyed.rawValue))))
        for shot in shots where shot.name.hasPrefix(Self.only) { try await draw(shot) }
    }

    private func draw(_ shot: Shot) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        _ = NSApplication.shared
        let old = NotchCompanionModel.shared.surface
        NotchCompanionModel.shared.setSurfaceForTesting(shot.mac)
        defer { NotchCompanionModel.shared.setSurfaceForTesting(old) }
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let suite = TestDefaultsSuite.name("notch-settings-pictures")
            defer { TestDefaultsSuite.remove(suite) }
            let defaults = try #require(UserDefaults(suiteName: suite))
            defaults.set(theme.name.lowercased(), forKey: "themeChoice")
            for (key, value) in shot.defaults { defaults.set(value, forKey: key) }
            let model = SettingsWindowModel(pane: .notch)
            if shot.showsAdvanced {
                for row in [SettingsRowID.floatingPill, .nowPlayingAnyApp, .liveActivityStatus] {
                    model.toggleAdvanced(row.info.sectionID)
                }
            }
            let preview = SettingsPreviewModel()
            if let hover = shot.hover { preview.hover(hover.0, value: hover.1, isInside: true) }
            let page = NotchSettingsPage(
                example: shot.example, preview: preview,
                liveActivity: LiveActivitySettingsModel(
                    defaults: defaults, isSupported: shot.isSupported))
            let size = CGSize(width: shot.width, height: shot.height)
            let host = NSHostingController(
                rootView: SettingsWindowFrame(window: model) { _ in page }
                    .navigationTitle(SettingsPane.notch.title)
                    .frame(width: size.width, height: size.height)
                    .rafuTheme(theme)
                    .environment(\.colorScheme, theme.colorScheme)
                    .rafuTypeScope()
                    .defaultAppStorage(defaults))
            host.sceneBridgingOptions = [.title]
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            window.contentViewController = host
            window.setContentSize(size)
            await PreviewRig.settle(host.view, 40)
            let frame = try #require(host.view.superview)
            let bitmap = try #require(PreviewRig.draw(frame))
            try #require(bitmap.representation(using: .png, properties: [:])).write(
                to: folder.appending(path: "\(shot.name)-\(theme.name.lowercased()).png"))
        }
    }
}
