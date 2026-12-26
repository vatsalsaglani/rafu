import AppKit
import SwiftUI
import Testing

@testable import RafuApp

@MainActor
private final class PreviewLog {
    static let shared = PreviewLog()
    var changes: [CustomizePreviewChange?] = []
}

private struct PreviewProbe: CustomizePreview {
    let values: AppearanceValues
    let change: CustomizePreviewChange?

    var body: some View {
        let _ = PreviewLog.shared.changes.append(change)
        Color.clear
    }
}

@Suite("Customize page", .serialized)
@MainActor
struct CustomizePageTests {
    @Test("With no built option there are no looks, no rows and no preview")
    func nothingBuilt() {
        let content = CustomizeContent(built: AppearanceBuiltOptions.list)
        #expect(content.groups.isEmpty && !content.showsLooks && !content.hasOptions)
    }

    @Test("A row shows only when its option is built")
    func rows() {
        let one = CustomizeContent(built: [.density])
        #expect(one.groups.map(\.options) == [[.density]])
        #expect(one.hasOptions && !one.showsLooks, "a look does not set the density")

        let two = CustomizeContent(built: [.boardMascot, .sidebarStyle, .boardCards])
        #expect(two.showsLooks)
        #expect(two.groups.map(\.group) == [.sidebar, .ensemble])
        #expect(two.groups.map(\.options) == [[.sidebarStyle], [.boardCards, .boardMascot]])
    }

    @Test("Each option has one row, with its own name")
    func everyOptionHasARow() {
        let all = CustomizeGroup.allCases.flatMap(\.options)
        #expect(all.count == AppearanceOption.allCases.count)
        #expect(Set(all) == Set(AppearanceOption.allCases))
        #expect(Set(all.map(\.title)).count == all.count)
        let words =
            all.map(\.title) + CustomizeGroup.allCases.map(\.title)
            + CustomizePreviewPart.allCases.map(\.title)
            + AppearanceLook.allCases.flatMap { [$0.title, $0.summary] }
        #expect(!words.contains { $0.contains("Canvas") || $0.contains("Conductor") })
    }

    @Test("The preview goes to the part of the changed option")
    func previewParts() {
        #expect(CustomizePreviewChange(option: .boardFocus, serial: 1).part == .board)
        #expect(CustomizePreviewChange(option: .notesCovers, serial: 1).part == .note)
        #expect(CustomizePreviewChange(option: nil, serial: 1).part == .window)
    }

    @Test("The preview is beside the options, and below them in a narrow window")
    func arrangement() {
        #expect(
            CustomizeArrangement(width: SettingsPresentationLayout.windowWidth) == .sideBySide)
        #expect(CustomizeArrangement(width: 500) == .stacked)
    }

    @Test("The status names the look and counts its changes")
    func status() {
        #expect(CustomizeLooksRow.statusText(look: .custom, changes: 0) == "Custom")
        #expect(CustomizeLooksRow.statusText(look: .rafu, changes: 0) == "Rafu, no changes")
        #expect(CustomizeLooksRow.statusText(look: .rafu, changes: 1) == "Rafu, 1 change")
        #expect(CustomizeLooksRow.statusText(look: .quiet, changes: 3) == "Quiet, 3 changes")
    }

    @Test("The icon button puts the shortcut in its tooltip and has a 24 pt hit area")
    func iconButton() {
        #expect(RafuIconButton.tooltipText("Undo", shortcut: "⌘Z") == "Undo (⌘Z)")
        #expect(RafuIconButton.tooltipText("Undo", shortcut: nil) == "Undo")
        for (size, expected) in [(18.0, 24.0), (26, 26)] {
            let button = RafuIconButton("Undo", icon: "plus", tooltip: "Undo", size: size) {}
            let fitted = NSHostingController(rootView: button)
                .sizeThatFits(in: CGSize(width: 200, height: 200))
            #expect(fitted == CGSize(width: expected, height: expected))
        }
    }

    /// Draws the page in a window that never shows, and gives the names that
    /// VoiceOver reads.
    private func draw(built: Set<AppearanceOption>, width: CGFloat) throws -> NSHostingView<
        some View
    > {
        let name = TestDefaultsSuite.name("customize")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(
            defaults: try #require(UserDefaults(suiteName: name)), built: built, system: .init())
        settings.choose(.rafu)
        let view = NSHostingView(
            rootView: CustomizePage(settings: settings, preview: PreviewProbe.self)
                .frame(width: width, height: 560))
        view.frame = CGRect(x: 0, y: 0, width: width, height: 560)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return view
    }

    @Test("The page draws a preview only when an option is built, also in a narrow window")
    func drawsPreview() throws {
        PreviewLog.shared.changes = []
        _ = try draw(built: AppearanceBuiltOptions.list, width: 780)
        #expect(PreviewLog.shared.changes.isEmpty)
        for width in [780.0, 480] {
            PreviewLog.shared.changes = []
            let view = try draw(built: Set(AppearanceOption.allCases), width: width)
            #expect(!PreviewLog.shared.changes.isEmpty)
            #expect(view.fittingSize.width <= width)
        }
    }

    @Test("Settings shows the page in Appearance, with the theme and window sections once")
    func settingsPane() throws {
        let settings = try AppearanceSource.read("Settings/RafuSettingsView.swift")
        #expect(settings.contains("CustomizePage(settings: .shared"))
        #expect(!settings.contains("ThemeSettingsSection()"))
        let page = try AppearanceSource.read("Settings/Customize/CustomizePage.swift")
        #expect(page.components(separatedBy: "ThemeSettingsSection()").count == 2)
        #expect(page.components(separatedBy: "AIThemeGeneratorSection()").count == 2)
    }
}
