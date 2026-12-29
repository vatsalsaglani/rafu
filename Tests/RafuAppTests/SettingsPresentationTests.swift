import Foundation
import Testing

@testable import RafuApp

@Suite("Settings presentation")
struct SettingsPresentationTests {
    @Test("The eleven pages have a title, a line and a glyph of their own")
    func paneMetadataIsComplete() {
        #expect(SettingsPane.allCases.count == 11)
        #expect(
            SettingsPaneGroup.orderedPanes.map(\.title) == [
                "General", "Appearance", "Notch & Island", "Agents", "Ensemble", "Usage", "Voice",
                "Meetings", "Providers & keys", "Language Servers", "Permissions",
            ])
        #expect(SettingsPane.allCases.allSatisfy { !$0.title.isEmpty && !$0.summary.isEmpty })
        #expect(SettingsPane.allCases.allSatisfy { $0.systemImage != .system("") })
        #expect(Set(SettingsPane.allCases.map(\.systemImage)).count == SettingsPane.allCases.count)
    }

    @Test("Four groups hold each page one time")
    func paneGroups() {
        #expect(SettingsPaneGroup.allCases.map(\.title) == ["Rafu", "Agents", "Voice", "System"])
        #expect(SettingsPaneGroup.orderedPanes.count == SettingsPane.allCases.count)
        #expect(Set(SettingsPaneGroup.orderedPanes) == Set(SettingsPane.allCases))
    }

    @Test("The Settings window is 900 points wide, 640 at least, and icons only below 900")
    func windowMeasure() {
        #expect(SettingsPresentationLayout.windowWidth == 900)
        #expect(SettingsPresentationLayout.minimumWindowWidth == 640)
        #expect(!SettingsPresentationLayout.isNarrow(900))
        #expect(SettingsPresentationLayout.isNarrow(899))
        #expect(SettingsPresentationLayout.sidebarWidth(scale: 1, isNarrow: false) == 174)
        #expect(SettingsPresentationLayout.sidebarWidth(scale: 1, isNarrow: true) == 44)
        #expect(SettingsPresentationLayout.minimumPopupWidth == 140)
        #expect(
            SettingsPresentationLayout.minimumPaneHeight
                <= SettingsPresentationLayout.idealPaneHeight)
        #expect(
            SettingsPresentationLayout.idealPaneHeight
                <= SettingsPresentationLayout.maximumPaneHeight)
    }

    // This is a source policy check. `SettingsWindowTests` checks the set of
    // built pages.
    @Test("Source policy: a visited page stays behind the others, hidden and disabled")
    func pageLifetimeSourcePolicy() throws {
        let frame = try Self.source("Sources/RafuApp/Settings/Frame/SettingsWindowFrame.swift")
        #expect(frame.contains("ForEach(SettingsPane.allCases)"))
        #expect(frame.contains("if window.visitedPanes.contains(candidate)"))
        #expect(frame.contains(".opacity(isShown ? 1 : 0)"))
        #expect(frame.contains(".disabled(!isShown)"))
        #expect(frame.contains(".accessibilityHidden(!isShown)"))
        let view = try Self.source("Sources/RafuApp/Settings/RafuSettingsView.swift")
        #expect(!view.contains("TabView") && !frame.contains("TabView"))
        for pane in SettingsPane.allCases {
            #expect(view.contains("case .\(pane.rawValue):"), Comment(rawValue: pane.rawValue))
        }
    }

    @Test("Settings panes are grouped forms, not the old custom section container")
    func panesUseGroupedFormContent() throws {
        let paths = [
            "Sources/RafuApp/Settings/RafuSettingsView.swift",
            "Sources/RafuApp/Settings/ThemeSettingsSection.swift",
            "Sources/RafuApp/Settings/AIThemeGeneratorSection.swift",
            "Sources/RafuApp/Settings/ConductorSettingsTab.swift",
            "Sources/RafuApp/Settings/EnsembleSettingsTab.swift",
            "Sources/RafuApp/Settings/LanguageServersSettingsSection.swift",
            "Sources/RafuApp/Settings/UsageSettingsTab.swift",
            "Sources/RafuApp/AI/AIProviderSettingsSection.swift",
        ]
        for path in paths {
            let source = try Self.source(path)
            #expect(!source.contains("RafuSettingsSection"), Comment(rawValue: path))
            #expect(!source.contains("RafuSettingsRow"), Comment(rawValue: path))
        }
    }

    @Test("Settings opens only the standard Settings window")
    func settingsOpensOnlyTheSettingsScene() throws {
        let commands = try Self.source("Sources/RafuApp/App/RafuAppCommands.swift")
        #expect(commands.contains("openSettings()"))
        #expect(!commands.contains("showSettings"))
        #expect(!commands.contains("SettingsCommandRouter"))

        let statusBar = try Self.source("Sources/RafuApp/Views/WorkspaceStatusBar.swift")
        #expect(statusBar.contains("openSettings()"))
        #expect(!statusBar.contains("showSettings"))

        let app = try Self.source("Sources/RafuApp/App/RafuApp.swift")
        #expect(app.contains("Settings {"))
        #expect(app.contains("RafuSettingsView()"))

        let canvas = try Self.source("Sources/RafuApp/Settings/SettingsCanvas.swift")
        #expect(!canvas.contains("RafuSettingsView()"))
        #expect(canvas.contains("openSettings()"))
        #expect(canvas.contains("session.closeSettings()"))
    }

    @Test("Settings headers are title case and the old icon-only theme buttons are gone")
    func labelsAreWordsInTitleCase() throws {
        let theme = try Self.source("Sources/RafuApp/Settings/ThemeSettingsSection.swift")
        for label in ["Duplicate…", "Import…", "Reload Themes", "Show Theme Folder"] {
            #expect(theme.contains("Button(\"\(label)\""), Comment(rawValue: label))
        }
        #expect(!theme.contains(".labelStyle(.iconOnly)"))
        #expect(theme.contains("Follow System Appearance"))
        #expect(theme.contains("Light appearance"))
        #expect(theme.contains("Dark appearance"))

        let servers = try Self.source(
            "Sources/RafuApp/Settings/LanguageServersSettingsSection.swift")
        #expect(servers.contains("\"Read the list of servers again\""))
        #expect(servers.contains("header(\"Languages\")"))

        let ensemble = try Self.source("Sources/RafuApp/Settings/EnsembleSettingsTab.swift")
        #expect(!ensemble.contains("Verb version"))
    }

    @Test("The agent default model menu label can shrink in the narrow sidebar")
    func agentModelMenuHasBoundedLabel() throws {
        let source = try Self.source("Sources/RafuApp/Agents/AgentDefaultModelMenu.swift")
        let menu = try #require(
            source.components(separatedBy: "struct AgentDefaultModelMenu: View").last)
        #expect(menu.contains("RafuModelPickerPopover("))
        #expect(menu.contains(".truncationMode(.middle)"))
        #expect(menu.contains(".frame(minWidth: 0)"))
        #expect(menu.contains(#"title: "Refresh List""#))
        #expect(menu.contains(#"title: "Custom…""#))
    }

    private static func source(_ path: String, file: StaticString = #filePath) throws -> String {
        var directory = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while directory.path != "/" {
            if FileManager.default.fileExists(
                atPath: directory.appending(path: "Package.swift").path)
            {
                return try String(contentsOf: directory.appending(path: path), encoding: .utf8)
            }
            directory = directory.deletingLastPathComponent()
        }
        throw SettingsPresentationTestError.repositoryRootNotFound
    }

    private enum SettingsPresentationTestError: Error {
        case repositoryRootNotFound
    }
}
