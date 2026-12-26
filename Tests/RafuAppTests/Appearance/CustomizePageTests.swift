import AppKit
import SwiftUI
import Testing

@testable import RafuApp

@MainActor
private final class PreviewLog {
    static let shared = PreviewLog()
    var states: [CustomizePreviewState] = []
}

private struct PreviewProbe: CustomizePreview {
    let look: CustomizePreviewLook
    @Binding var state: CustomizePreviewState

    init(look: CustomizePreviewLook, state: Binding<CustomizePreviewState>) {
        self.look = look
        _state = state
    }

    var body: some View {
        let _ = PreviewLog.shared.states.append(state)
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

    @Test("An option shows only when it is built, next to the older settings")
    func rows() {
        let one = CustomizeContent(built: [.density])
        #expect(one.groups.map(\.group) == [.theme, .text, .sidebar])
        #expect(
            one.groups.map(\.rows) == [
                [.theme, .window], [.option(.density)], [.sidebarEdge],
            ])
        #expect(one.more == [.frost, .fileIcons])
        #expect(one.hasOptions && !one.showsLooks, "a look does not set the density")

        let two = CustomizeContent(built: [.boardMascot, .boardCards, .notesCovers])
        #expect(two.showsLooks)
        #expect(
            two.groups.last?.rows == [.option(.boardCards), .option(.boardMascot)])
        #expect(two.more == [.option(.notesCovers), .frost, .fileIcons])
    }

    @Test("Each option has one row, with its own name and text")
    func everyOptionHasARow() {
        let all = CustomizeGroup.allCases.flatMap(\.rows) + CustomizeRow.more
        #expect(Set(all).count == all.count)
        #expect(Set(all).isSuperset(of: AppearanceOption.allCases.map(CustomizeRow.option)))
        #expect(all.count == AppearanceOption.allCases.count + 5)
        #expect(Set(all.map(\.title)).count == all.count)
        #expect(Set(all.map(\.explanation.text)).count == all.count)
        let words =
            all.flatMap { [$0.title, $0.explanation.text] }
            + CustomizeGroup.allCases.map(\.title)
            + CustomizePreviewScene.allCases.map(\.title)
            + AppearanceLook.allCases.flatMap { [$0.title, $0.summary] }
        #expect(!words.contains { $0.contains("Canvas") || $0.contains("Conductor") })
    }

    @Test("The preview goes to the changed row, with the scene, the zoom and the text")
    func previewState() {
        var state = CustomizePreviewState()
        #expect(state.scene == .editor && state.zoom == .wholeWindow && state.target == nil)
        state.show(.option(.boardCards))
        #expect(state.scene == .ensemble && state.zoom == .actualSize)
        #expect(state.target == .option(.boardCards) && state.explanation.title == "Cards.")
        let serial = state.serial
        state.show(.option(.boardCards))
        #expect(state.serial > serial, "the same row is marked again")
        state.show(.theme)
        #expect(state.scene == .ensemble && state.zoom == .wholeWindow, "the scene stays")
        state.pick(.note)
        #expect(state.scene == .note && state.target == nil && state.explanation == .start)
        state.showWhole(.chosen(.quiet))
        #expect(state.scene == .ensemble && state.explanation.title == "Quiet")
        state.undo()
        #expect(state.explanation == .undone)
    }

    @Test("The preview is beside the options, and below them in a narrow window")
    func arrangement() {
        let window = SettingsPresentationLayout.windowWidth
        for size in RafuInterfaceTextSize.allCases {
            #expect(CustomizeArrangement(width: window - 24, scale: size.scale) == .sideBySide)
        }
        #expect(CustomizeArrangement(width: 500, scale: 1) == .stacked)
    }

    @Test("The status names the look and counts its changes")
    func status() {
        func text(_ look: AppearanceLook, _ changes: Int) -> String {
            let text = CustomizeLooksRow.statusText(look: look, changes: changes)
            return text.look + text.count
        }
        #expect(text(.custom, 0) == "Custom")
        #expect(text(.rafu, 0) == "Rafu, no changes")
        #expect(text(.rafu, 1) == "Rafu, 1 change")
        #expect(text(.quiet, 3) == "Quiet, 3 changes")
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
                .frame(width: width, height: 560)
                .environment(\.readsThemeFolder, false))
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
        PreviewLog.shared.states = []
        _ = try draw(built: AppearanceBuiltOptions.list, width: 780)
        #expect(PreviewLog.shared.states.isEmpty)
        for width in [780.0, 480] {
            PreviewLog.shared.states = []
            let view = try draw(built: Set(AppearanceOption.allCases), width: width)
            #expect(!PreviewLog.shared.states.isEmpty)
            #expect(view.fittingSize.width <= width)
            #expect(view.fittingSize.height <= 560, "the page never grows past its window")
        }
    }

    @Test("Edit > Undo tells the page, one time")
    func undoTellsThePage() throws {
        let name = TestDefaultsSuite.name("customize-undo")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(
            defaults: try #require(UserDefaults(suiteName: name)), built: [.motion], system: .init()
        )
        let manager = UndoManager()
        var state = CustomizePreviewState()
        #expect(settings.set(.motion, to: .text("off")))
        state.show(.option(.motion))
        settings.registerUndo(in: manager) { state.undo() }
        manager.undo()
        #expect(state.explanation == .undone && state.target == nil)
        let serial = state.serial
        manager.undo()
        #expect(state.serial == serial)
    }

    @Test("Settings shows the page in Appearance, with the theme and window sections once")
    func settingsPane() throws {
        let settings = try AppearanceSource.read("Settings/RafuSettingsView.swift")
        #expect(settings.contains("preview: CustomizeLivePreview.self"))
        #expect(!settings.contains("ThemeSettingsSection()"))
        let page = try AppearanceSource.read("Settings/Customize/CustomizePage.swift")
        #expect(page.components(separatedBy: "ThemeSettingsSection()").count == 2)
        #expect(page.components(separatedBy: "AIThemeGeneratorSection()").count == 2)
    }
}
