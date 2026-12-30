import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Makes the pictures of the What's New window. Each test holds the main thread,
/// so it runs only with its variable:
/// - `RAFU_WHATS_NEW_STILLS=<Resources/WhatsNew/version>` writes the stills that
///   the window shows, from the app's own views with sample data. The name of
///   the folder says which stills.
/// - `RAFU_WHATS_NEW_TOUR=<folder>` writes the new pages, and the tour over more
///   than one version in the smallest window and with the largest text.
/// - `RAFU_WHATS_NEW_PICS=<folder>` puts each page at the right of the picture of
///   the prototype in `<folder>/mock/<name>-<theme>.png` (880 x 620 pt).
@Suite("Pictures of the What's New window", .serialized)
@MainActor
struct WhatsNewPictures {
    private nonisolated static let environment = ProcessInfo.processInfo.environment
    private nonisolated static let stills = environment["RAFU_WHATS_NEW_STILLS"]
    private nonisolated static let tourFolder = environment["RAFU_WHATS_NEW_TOUR"]
    private nonisolated static let folder = environment["RAFU_WHATS_NEW_PICS"]
    private static let themes = [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi]

    // MARK: The stills

    @Test("Writes the stills", .enabled(if: stills != nil))
    func writeStills() async throws {
        let root = URL(filePath: try #require(Self.stills))
        for theme in Self.themes {
            func save(_ name: String, _ image: NSBitmapImageRep, quality: Double = 0.62) throws {
                let data = try #require(
                    Self.shrunk(image).representation(
                        using: .jpeg, properties: [.compressionFactor: quality]))
                try data.write(
                    to: root.appending(path: "\(theme.name.lowercased())/\(name).jpg"))
            }
            if root.lastPathComponent == "0.1.41-beta" {
                for name in WhatsNewChatStills.names {
                    // All pictures of a version have one limit for their bytes.
                    try save(
                        name, await WhatsNewChatStills.draw(name, theme),
                        quality: name.hasPrefix("shared-") ? 0.45 : 0.62)
                }
                continue
            }
            try save("chat", await Self.chat(theme))
            try save("frame", await Self.frame(theme))
            for look in AppearanceLook.picks {
                try save("look-\(look.rawValue)", await Self.appearancePage(look, theme))
            }
        }
    }

    /// The pixels of the stage on a 2x display, so the files stay small.
    private static func shrunk(_ image: NSBitmapImageRep) -> NSBitmapImageRep {
        let size = CGSize(width: image.size.width * 380 / image.size.height, height: 380)
        let result = bitmap(size, scale: 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = NSGraphicsContext(bitmapImageRep: result)
        context?.imageInterpolation = .high
        NSGraphicsContext.current = context
        image.draw(in: CGRect(origin: .zero, size: size))
        return result
    }

    /// The sample window of the Appearance page, larger, so nothing is cut.
    private static func chat(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        var input = PreviewInput(theme: theme)
        input.scene = .chat
        input.look.values = AppearanceLook.rafu.values
        input.look.values.sidebarPinned = false
        let sample = PreviewSample()
        sample.show(.chat, values: input.look.values)
        return try await draw(
            PreviewWindow(input: input, sample: sample),
            size: CGSize(width: 1_080, height: 540), theme: theme)
    }

    private static func appearancePage(
        _ look: AppearanceLook, _ theme: RafuTheme
    ) async throws -> NSBitmapImageRep {
        let name = TestDefaultsSuite.name("whats-new-look")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.set(theme.name.lowercased(), forKey: "themeChoice")
        AppearanceSettings(defaults: defaults, system: .init()).choose(look)
        // New settings have nothing to undo.
        let settings = AppearanceSettings(defaults: defaults, system: .init())
        var state = CustomizePreviewState()
        state.show(.option(.sidebarStyle))
        return try await draw(
            CustomizePage(
                settings: settings, preview: CustomizeLivePreview.self, state: state
            )
            .environment(\.rafuMotionLevel, .full)
            .environment(\.readsThemeFolder, false)
            .defaultAppStorage(defaults),
            size: CGSize(width: 1_000, height: 560), theme: theme, turns: 60)
    }

    /// Five icons and four links, in the side panel at its full size.
    private static func frame(_ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let board = fixture.board
        let frame = try board.addFrameForPanel()
        let origin = try #require(board.cards.first { $0.id == frame }?.rect)
        try board.edit { $0.cards[0].title = "Orb architecture" }
        let cards = [
            ("desktop-app", "Agent program", 30.0, 170.0), ("api", "Event helper", 225, 170),
            ("database", "Agent tracking", 420, 170), ("user", "Status bar orb", 620, 80),
            ("mobile-app", "Live Activity", 620, 260),
        ].map { id, label, x, y in
            CanvasCard(
                title: label,
                rect: CanvasRect(x: origin.x + x - 16, y: origin.y + y - 8, width: 96, height: 104),
                content: .serviceIcon(CanvasServiceIcon(packID: "common", iconID: id, label: label))
            )
        }
        let links = [
            (0, 1, "hook event"), (1, 2, "socket"), (2, 3, "state"), (2, 4, "state"),
        ].map { CanvasConnection(from: cards[$0.0].id, to: cards[$0.1].id, label: $0.2) }
        try board.appendToFrame(frame, cards: cards, connections: links)
        let state = EnsembleChatViewStates.shared.state(for: board).frames.state(for: frame)
        let mounted = MountedFramePanel(
            board, session: fixture.session, item: .frame(frame), theme: theme.name.lowercased(),
            size: CGSize(width: 1_080, height: 540), isFullSize: true)
        defer { mounted.close() }
        #expect(await mounted.settle { state.visibleSize.width > 0 })
        await mounted.rest(40)
        return try picture(
            of: try #require(mounted.window.contentView), over: theme.palette.editorBackground)
    }

    // MARK: The pages beside the prototype

    enum Shot: String, CaseIterable {
        case chat, look, field, note, glass, effort, mascot, themes
        case frame = "chat-frame"
        case needsYou = "mascot-needs-you"
        case replyReady = "mascot-reply-ready"
        case lookOn = "look-on-undo"
        case reduced = "reduce-motion"
        case larger = "largest-text"
        case fromHelp = "from-help"

        var page: Int {
            switch self {
            case .look, .lookOn, .reduced: 1
            case .field: 2
            case .note: 3
            case .glass: 4
            case .effort: 5
            case .mascot, .needsYou, .replyReady: 6
            case .themes: 7
            case .chat, .frame, .larger, .fromHelp: 0
            }
        }

        var step: Int {
            switch self {
            case .frame, .needsYou: 1
            case .replyReady: 2
            default: 0
            }
        }
    }

    @Test(
        "Prototype at the left, app at the right", .enabled(if: folder != nil),
        arguments: Shot.allCases)
    func compare(_ shot: Shot) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        for theme in Self.themes {
            let grade = theme.name.lowercased()
            let app = try await Self.page(shot, theme)
            let mock = try #require(
                NSImage(contentsOf: folder.appending(path: "mock/\(shot.rawValue)-\(grade).png")))
            let sheet = Self.sheet(mock: mock, app: app, isDark: theme.isDark)
            try #require(sheet.representation(using: .png, properties: [:])).write(
                to: folder.appending(path: "whats-new-\(shot.rawValue)-\(grade).png"))
        }
    }

    private static func page(_ shot: Shot, _ theme: RafuTheme) async throws -> NSBitmapImageRep {
        let name = TestDefaultsSuite.name("whats-new-page")
        defer { TestDefaultsSuite.remove(name) }
        let settings = AppearanceSettings(
            defaults: try #require(UserDefaults(suiteName: name)), system: .init())
        var view = WhatsNewView(
            tour: try tour(of: ["0.1.39-beta"]), isAfterUpdate: shot != .fromHelp, assets: .bundled,
            settings: settings, index: shot.page, playback: WhatsNewPlayback(step: shot.step))
        if shot == .lookOn {
            settings.choose(.rafu)
            view = WhatsNewView(
                tour: try tour(of: ["0.1.39-beta"]), isAfterUpdate: true, assets: .bundled,
                settings: settings,
                index: shot.page, lookSerial: settings.changeSerial)
        }
        return try await draw(
            view
                // Else the task of the page starts at the first step.
                .environment(\.rafuMotionAllowed, false)
                .environment(\.rafuMotionLevel, shot == .reduced ? .calm : .full)
                .rafuTypeScope(shot == .larger ? RafuInterfaceTextSize.larger.scale : 1)
                .overlay(alignment: .topLeading) { Lights() },
            size: WhatsNewWindow.size, theme: theme, turns: 60)
    }

    static func tour(of versions: [String]) throws -> WhatsNewTour {
        try #require(WhatsNewTour(releases: contents(of: versions)))
    }

    private static func contents(of versions: [String]) throws
        -> [(version: String, content: WhatsNewContent)]
    {
        try versions.map { version in
            let content = WhatsNewAssets.bundled.content(of: version)
            return (version, try #require(content))
        }
    }

    // MARK: The pages of a version, and a tour over more than one

    @Test("The new pages, and the combined tour", .enabled(if: tourFolder != nil))
    func tours() async throws {
        let folder = URL(filePath: try #require(Self.tourFolder))
        let both = try Self.tour(of: ["0.1.39-beta", "0.1.41-beta"])
        let most = try Self.longest()
        #expect(most.pages.count == WhatsNewTour.maximumPages)
        let first = both.pages.firstIndex(where: \.startsVersion) ?? 0
        let small = WhatsNewWindow.minimumSize
        for theme in Self.themes {
            func save(
                _ name: String, _ tour: WhatsNewTour, _ index: Int, step: Int = 0,
                size: CGSize = WhatsNewWindow.size, isLarger: Bool = false
            ) async throws {
                let suite = TestDefaultsSuite.name("whats-new-tour")
                defer { TestDefaultsSuite.remove(suite) }
                let image = try await Self.draw(
                    WhatsNewView(
                        tour: tour, isAfterUpdate: true, assets: .bundled,
                        settings: AppearanceSettings(
                            defaults: try #require(UserDefaults(suiteName: suite)),
                            system: .init()),
                        index: index, playback: WhatsNewPlayback(step: step)
                    )
                    .environment(\.rafuMotionAllowed, false)
                    .environment(\.rafuMotionLevel, .full)
                    .rafuTypeScope(isLarger ? RafuInterfaceTextSize.larger.scale : 1)
                    .overlay(alignment: .topLeading) { Lights() },
                    size: size, theme: theme, turns: 60)
                try #require(image.representation(using: .png, properties: [:])).write(
                    to: folder.appending(
                        path: "whats-new-0141-\(name)-\(theme.name.lowercased()).png"))
            }
            for (index, page) in both.pages.prefix(first).enumerated() {
                try await save(page.id, both, index)
                if case .stills(let names) = page.feature.media {
                    for step in names.indices.dropFirst() {
                        try await save("\(page.id)-\(step + 1)", both, index, step: step)
                    }
                }
            }
            try await save("tour-older-version", both, first)
            try await save("tour-720", both, 0, size: small)
            try await save("tour-720-older-version", both, first, size: small)
            try await save("tour-720-larger", both, 1, size: small, isLarger: true)
            try await save(
                "tour-720-larger-older-version", both, first, size: small, isLarger: true)
            try await save("limit-12-pages-720-larger", most, 3, size: small, isLarger: true)
        }
    }

    /// Twelve pages of three versions: the most that a tour can have, with two
    /// lines between the icons. The third version is the first one with other ids.
    private static func longest() throws -> WhatsNewTour {
        let assets = WhatsNewAssets.bundled
        let versions = ["0.1.41-beta", "0.1.39-beta"]
        let file = assets.folder.appending(path: "\(versions[1])/\(WhatsNewContent.fileName)")
        let text = try String(contentsOf: file, encoding: .utf8)
            .replacing("\"id\": \"", with: "\"id\": \"old-")
        var releases = try contents(of: versions)
        releases.append(("0.1.38-beta", try WhatsNewContent.decode(Data(text.utf8))))
        return try #require(WhatsNewTour(releases: releases))
    }

    /// The system buttons, which a hidden window does not draw.
    private struct Lights: View {
        var body: some View {
            HStack(spacing: 8) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { hex in
                    Circle().fill(Color(rafuHex: String(format: "#%06X", hex)))
                        .frame(width: 12, height: 12)
                }
            }
            .padding(.leading, 9)
            .frame(height: WindowTitlebarRow.height)
        }
    }

    private static func sheet(
        mock: NSImage, app: NSBitmapImageRep, isDark: Bool
    ) -> NSBitmapImageRep {
        let page = WhatsNewWindow.size
        let title = 26.0
        let gap = 20.0
        let scale = 1.25
        let size = CGSize(width: 2 * page.width + gap, height: page.height + title)
        let sheet = bitmap(size, scale: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let context = NSGraphicsContext(bitmapImageRep: sheet)
        context?.imageInterpolation = .high
        NSGraphicsContext.current = context
        NSColor(white: isDark ? 0.22 : 0.72, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        for (text, x) in [("Prototype", 0.0), ("App", page.width + gap)] {
            (text as NSString).draw(
                at: CGPoint(x: x + 8, y: page.height + 5),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: isDark ? NSColor.white : .black,
                ])
        }
        mock.draw(in: CGRect(origin: .zero, size: page))
        app.draw(in: CGRect(origin: CGPoint(x: page.width + gap, y: 0), size: page))
        return sheet
    }

    // MARK: Drawing

    /// Draws a view in a window that never shows (`offscreen-view-pictures.md`).
    private static func draw(
        _ view: some View, size: CGSize, theme: RafuTheme, turns: Int = 40
    ) async throws -> NSBitmapImageRep {
        let hosting = NSHostingView(
            rootView: view.frame(width: size.width, height: size.height)
                .rafuTheme(theme)
                .environment(\.colorScheme, theme.colorScheme))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.contentView = hosting
        defer { window.close() }
        await PreviewRig.settle(hosting, turns)
        return try picture(of: hosting, over: theme.palette.appBackground)
    }

    static func picture(of view: NSView, over color: Color) throws -> NSBitmapImageRep {
        let layer = bitmap(view.bounds.size, scale: 2)
        view.cacheDisplay(in: view.bounds, to: layer)
        let result = bitmap(view.bounds.size, scale: 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: result)
        NSColor(color).setFill()
        view.bounds.fill()
        layer.draw(in: view.bounds)
        return result
    }

    private static func bitmap(_ size: CGSize, scale: Double) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)!
        bitmap.size = size
        return bitmap
    }
}
