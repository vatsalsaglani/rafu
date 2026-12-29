import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// Draws the page for the pictures beside the design. It runs only with
/// `RAFU_PREVIEW_PICTURES`, the folder for the pictures. `RAFU_PREVIEW_SHOTS`
/// draws only the states whose name starts with it.
@Suite("Pictures of the Customize page", .serialized)
@MainActor
struct CustomizePictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_PREVIEW_PICTURES"]
    private nonisolated static let only =
        ProcessInfo.processInfo.environment["RAFU_PREVIEW_SHOTS"] ?? ""

    private struct Shot {
        let name: String
        var look = AppearanceLook.rafu
        var row: CustomizeRow?
        var scene: CustomizePreviewScene?
        var zoom: CustomizePreviewZoom?
        var other: [String: String] = [:]
        var system = AppearanceSystemSettings()
        var showsMore = false
        var showsThemeSettings = false
        var isAtEnd = false
        var built = Set(AppearanceOption.allCases)
        var changes: [(AppearanceOption, AppearanceRaw)] = []
        /// How long the ring has run.
        var turns = 25
    }

    private static let shots: [Shot] =
        CustomizePreviewScene.allCases.flatMap { scene in
            CustomizePreviewZoom.allCases.map { zoom in
                Shot(
                    name: "\(scene.rawValue)-\(zoom == .wholeWindow ? "fit" : "one")",
                    scene: scene, zoom: zoom)
            }
        } + [
            Shot(name: "ring-density", row: .option(.density)),
            Shot(name: "ring-code", row: .option(.codeFontSize)),
            Shot(name: "ring-reading", row: .option(.readingTextSize)),
            Shot(name: "ring-sidebar", row: .option(.sidebarStyle)),
            Shot(name: "ring-mark", row: .option(.sidebarMark), showsMore: true),
            Shot(name: "ring-cards", row: .option(.boardCards)),
            Shot(name: "ring-glass", row: .option(.boardUnfocusedTerminals)),
            Shot(name: "ring-fun", look: .playful, row: .option(.funMode)),
            Shot(name: "ring-art", row: .option(.boardEmptyState), showsMore: true),
            Shot(name: "ring-fbar", row: .option(.notesFormatBar), showsMore: true),
            Shot(
                name: "ring-thread", row: .option(.boardEmptyState), showsMore: true,
                changes: [(.boardEmptyState, .text("thread"))]),
            Shot(name: "ring-field", row: .option(.boardMessageField)),
            Shot(name: "ring-mascot", row: .option(.boardMascot)),
            Shot(name: "ring-cover", row: .option(.notesCovers), showsMore: true),
            Shot(
                name: "ring-live", row: .option(.notesLiveMarkdown), showsMore: true,
                changes: [(.notesLiveMarkdown, .flag(true))]),
            Shot(name: "look-quiet", look: .quiet, scene: .ensemble),
            Shot(name: "look-rafu", look: .rafu, scene: .ensemble),
            Shot(name: "look-playful", look: .playful, scene: .ensemble),
            Shot(
                name: "large-text", row: .option(.interfaceTextSize),
                changes: [(.interfaceTextSize, .text("larger"))]),
            Shot(
                name: "frosted", row: .window, other: [WindowSurfacePreference.styleKey: "frosted"]),
            Shot(
                name: "right", row: .sidebarEdge,
                other: [WorkbenchLayoutPreferences.sidebarEdgeKey: "trailing"]),
            Shot(
                name: "macos", scene: .ensemble,
                system: .init(reduceMotion: true, reduceTransparency: true, increaseContrast: true)),
            Shot(
                name: "side-float", row: .option(.sidebarStyle),
                changes: [(.sidebarStyle, .text("float"))]),
            Shot(
                name: "side-grow", row: .option(.sidebarStyle),
                changes: [(.sidebarStyle, .text("grow"))]),
            Shot(
                name: "side-header", row: .option(.sidebarStyle),
                changes: [(.sidebarStyle, .text("header"))]),
            Shot(
                name: "side-dock", row: .option(.sidebarStyle),
                changes: [(.sidebarStyle, .text("dock"))]),
            Shot(
                name: "mark-tint", row: .option(.sidebarMark),
                changes: [(.sidebarMark, .text("tinted"))]),
            Shot(
                name: "agents-rail", row: .option(.sidebarChatAgents),
                changes: [(.sidebarChatAgents, .text("ownRail"))]),
            Shot(
                name: "agents-top", row: .option(.sidebarChatAgents),
                changes: [(.sidebarChatAgents, .text("topRow"))]),
            Shot(
                name: "views-agent", row: .option(.chatReplyViews),
                changes: [(.chatReplyViews, .text("agent"))]),
            Shot(
                name: "views-tint", row: .option(.chatReplyViews),
                changes: [(.chatReplyViews, .text("tint"))]),
            Shot(
                name: "views-card", row: .option(.chatReplyViews),
                changes: [(.chatReplyViews, .text("card"))]),
            Shot(
                name: "views-flat", row: .option(.chatReplyViews),
                changes: [(.chatReplyViews, .text("flat"))]),
            Shot(
                name: "views-off", row: .option(.chatReplyViews),
                changes: [(.chatReplyViews, .text("off"))]),
            Shot(
                name: "cards-quiet", row: .option(.boardCards),
                changes: [(.boardCards, .text("quiet"))]),
            Shot(
                name: "focus-glow", row: .option(.boardFocus),
                changes: [(.boardFocus, .text("glow"))]),
            Shot(
                name: "focus-spot", row: .option(.boardFocus),
                changes: [(.boardFocus, .text("spotlight"))]),
            Shot(
                name: "focus-plain", row: .option(.boardFocus),
                changes: [(.boardFocus, .text("plain"))]),
            Shot(
                name: "glass-flat", row: .option(.boardUnfocusedTerminals),
                changes: [(.boardUnfocusedTerminals, .text("flat"))]),
            Shot(
                name: "glass-bent", row: .option(.boardUnfocusedTerminals),
                changes: [(.boardUnfocusedTerminals, .text("bentScreen"))]),
            Shot(
                name: "glass-frost", row: .option(.boardUnfocusedTerminals),
                changes: [(.boardUnfocusedTerminals, .text("realFrost"))]),
            Shot(
                name: "glass-macos", row: .option(.boardUnfocusedTerminals),
                system: .init(
                    reduceMotion: false, reduceTransparency: true, increaseContrast: false),
                changes: [(.boardUnfocusedTerminals, .text("realFrost"))]),
            Shot(
                name: "pinned", row: .option(.sidebarPinned),
                changes: [(.sidebarPinned, .flag(true))]),
            Shot(
                name: "grow-pinned", row: .option(.sidebarPinned),
                changes: [(.sidebarStyle, .text("grow")), (.sidebarPinned, .flag(true))]),
            Shot(
                name: "built", scene: .editor, showsMore: true, built: AppearanceBuiltOptions.list
            ),
            Shot(
                name: "code-small", row: .option(.codeFontSize),
                changes: [(.codeFontSize, .points(11))]),
            Shot(
                name: "code-large", row: .option(.codeFontSize),
                changes: [(.codeFontSize, .points(20))]),
            Shot(
                name: "term-small", row: .option(.terminalFontSize),
                changes: [(.terminalFontSize, .points(11))]),
            Shot(
                name: "term-large", row: .option(.terminalFontSize),
                changes: [(.terminalFontSize, .points(20))]),
            Shot(
                name: "read-small", row: .option(.readingTextSize),
                changes: [(.readingTextSize, .text("small"))]),
            Shot(
                name: "read-large", row: .option(.readingTextSize),
                changes: [(.readingTextSize, .text("large"))]),
            Shot(
                name: "motion-row-calm", row: .option(.motion), changes: [(.motion, .text("calm"))]),
            Shot(name: "motion-row-off", row: .option(.motion), changes: [(.motion, .text("off"))]),
            Shot(
                name: "note-small", scene: .note, zoom: .actualSize,
                changes: [(.readingTextSize, .text("small"))]),
            Shot(
                name: "note-large", scene: .note, zoom: .actualSize,
                changes: [(.readingTextSize, .text("large"))]),
            Shot(
                name: "effort-slider", row: .option(.effortControl),
                changes: [(.effortControl, .text("slider"))]),
            Shot(
                name: "effort-rail", row: .option(.effortControl),
                changes: [(.effortControl, .text("rail"))]),
            Shot(
                name: "effort-ladder", row: .option(.effortControl),
                changes: [(.effortControl, .text("ladder"))]),
            Shot(
                name: "effort-gear", row: .option(.funMode),
                changes: [(.funMode, .flag(true))]),
            Shot(
                name: "effort-dial", row: .option(.effortFunControl),
                changes: [(.funMode, .flag(true)), (.effortFunControl, .text("dial"))]),
            Shot(
                name: "effort-stitch", row: .option(.effortFunControl),
                changes: [(.funMode, .flag(true)), (.effortFunControl, .text("stitches"))]),
            Shot(name: "more", showsMore: true, isAtEnd: true),
            Shot(name: "some-options", row: .option(.density), built: [.density, .motion]),
            Shot(name: "theme-settings", showsThemeSettings: true),
            Shot(name: "only-theme-settings", built: []),
        ] + sizeShots

    /// The interface text size and the density in each scene.
    private static let sizeShots: [Shot] = CustomizePreviewScene.allCases.flatMap { scene in
        [
            ("large", "large", "compact"), ("larger", "larger", "compact"),
            ("comfortable", "standard", "comfortable"),
            ("larger-comfortable", "larger", "comfortable"),
        ].map { name, size, density in
            Shot(
                name: "size-\(name)-\(scene.rawValue)", scene: scene, zoom: .wholeWindow,
                changes: [(.interfaceTextSize, .text(size)), (.density, .text(density))])
        }
    }

    @Test("Draws each state", .enabled(if: folder != nil, "only with RAFU_PREVIEW_PICTURES"))
    func draw() async throws {
        let folder = URL(filePath: try #require(Self.folder))
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for shot in Self.shots where shot.name.hasPrefix(Self.only) {
                let bitmap = try await Self.draw(shot, theme: theme)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(
                    to: folder.appending(path: "app-\(shot.name)-\(theme.name.lowercased()).png"))
            }
        }
    }

    private static func draw(_ shot: Shot, theme: RafuTheme) async throws -> NSBitmapImageRep {
        let name = TestDefaultsSuite.name("pictures")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.set(theme.name.lowercased(), forKey: "themeChoice")
        for (key, value) in shot.other { defaults.set(value, forKey: key) }
        let first = AppearanceSettings(defaults: defaults, built: shot.built, system: shot.system)
        first.choose(shot.look)
        // In the design the sidebar is closed out of the editor.
        first.set(.sidebarPinned, to: .flag(false))
        for (option, raw) in shot.changes { first.set(option, to: raw) }
        // New settings have nothing to undo, as in the design.
        let settings = AppearanceSettings(
            defaults: defaults, built: shot.built, system: shot.system)
        var state = CustomizePreviewState()
        if let row = shot.row { state.show(row) }
        if let scene = shot.scene { state.pick(scene) }
        if let zoom = shot.zoom { state.zoom = zoom }
        let page = CustomizePage(
            settings: settings, preview: CustomizeLivePreview.self, state: state,
            showsMore: shot.showsMore, showsThemeSettings: shot.showsThemeSettings
        )
        .frame(width: 780, height: 678)
        .rafuTheme(theme)
        .environment(\.colorScheme, theme.colorScheme)
        .environment(\.rafuMotionLevel, settings.effective.motion)
        .environment(\.readsThemeFolder, false)
        .defaultAppStorage(defaults)
        let view = NSHostingView(rootView: page)
        view.frame = CGRect(x: 0, y: 0, width: 780, height: 678)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.contentView = view
        await PreviewRig.settle(view, shot.turns)
        if shot.isAtEnd, let list = scrollView(in: view), let content = list.documentView {
            content.scroll(CGPoint(x: 0, y: content.frame.maxY))
            await PreviewRig.settle(view, 3)
        }
        return try #require(PreviewRig.draw(view))
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let view = view as? NSScrollView { return view }
        return view.subviews.lazy.compactMap(scrollView(in:)).first
    }

    @Test(
        "Draws the camera and the ring on their way",
        .enabled(if: folder != nil, "only with RAFU_PREVIEW_PICTURES"))
    func motion() async throws {
        let folder = URL(filePath: try #require(Self.folder))
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for level in [RafuMotionLevel.full, .calm] {
                for (name, wait) in [("start", 60), ("middle", 170), ("end", 1_200)] {
                    var input = PreviewInput(theme: theme)
                    input.look.values.motion = level
                    let rig = PreviewRig(input)
                    rig.pixels = 2
                    await rig.settle(15)
                    input.target = .option(.codeFontSize)
                    input.zoom = .actualSize
                    input.serial = 1
                    rig.show(input)
                    try await Task.sleep(for: .milliseconds(wait))
                    let bitmap = try #require(rig.draw(rig.preview))
                    try #require(bitmap.representation(using: .png, properties: [:])).write(
                        to: folder.appending(
                            path: "app-motion-\(level)-\(name)-\(theme.name.lowercased()).png"))
                }
            }
        }
    }
}
