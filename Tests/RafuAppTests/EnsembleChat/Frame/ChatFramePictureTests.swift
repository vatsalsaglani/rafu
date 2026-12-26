import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The frame pane beside the approved mock. It holds the main thread, thus it
/// runs only with `RAFU_FRAME_PICS=<folder>`. The folder has the pictures of
/// the mock, 1440 x 900 pt at scale 2, as `mock/<state>-<theme>.png`
/// (`docs/references/offscreen-view-pictures.md`).
@Suite("Pictures of a frame in the side panel", .serialized)
@MainActor
struct ChatFramePictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_FRAME_PICS"]

    enum Shot: String, CaseIterable {
        case side, full, empty, add, selected, hover

        /// The panel in the picture of the mock.
        var mock: CGRect {
            switch self {
            case .full: CGRect(x: 291, y: 150, width: 1_133, height: 716)
            case .add: CGRect(x: 973, y: 150, width: 451, height: 330)
            default: CGRect(x: 973, y: 150, width: 451, height: 716)
            }
        }
    }

    @Test(
        "Mock at the left, app at the right", .enabled(if: folder != nil),
        arguments: ["indigo", "khadi"], Shot.allCases)
    func picture(_ theme: String, _ shot: Shot) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        let app = try await draw(shot, theme: theme)
        let source = try #require(
            NSImage(contentsOf: folder.appending(path: "mock/\(shot.rawValue)-\(theme).png")))
        source.size = CGSize(width: 1_440, height: 900)
        let size = shot.mock.size
        let isWide = shot == .full
        let gap = 24.0
        let title = 26.0
        let sheet = NSImage(
            size: isWide
                ? CGSize(width: size.width, height: 2 * (size.height + title) + gap)
                : CGSize(width: 2 * size.width + gap, height: size.height + title),
            flipped: true
        ) { bounds in
            NSColor(white: theme == "indigo" ? 0.08 : 0.8, alpha: 1).setFill()
            bounds.fill()
            let second =
                isWide
                ? CGPoint(x: 0, y: size.height + title + gap)
                : CGPoint(x: size.width + gap, y: 0)
            for (text, origin) in [("Mock", CGPoint.zero), ("App", second)] {
                (text as NSString).draw(
                    at: CGPoint(x: origin.x + 8, y: origin.y + 5),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                        .foregroundColor: theme == "indigo" ? NSColor.white : .black,
                    ])
            }
            let crop = CGRect(
                x: shot.mock.minX, y: 900 - shot.mock.maxY, width: size.width, height: size.height)
            source.draw(
                in: CGRect(origin: CGPoint(x: 0, y: title), size: size), from: crop,
                operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            app.draw(
                in: CGRect(
                    x: second.x, y: second.y + title, width: size.width, height: size.height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        let scale = isWide ? 1.0 : 1.5
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(sheet.size.width * scale),
                pixelsHigh: Int(sheet.size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = sheet.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        sheet.draw(in: CGRect(origin: .zero, size: sheet.size))
        NSGraphicsContext.restoreGraphicsState()
        try #require(bitmap.representation(using: .png, properties: [:])).write(
            to: folder.appending(path: "chat-frame-\(shot.rawValue)-\(theme).png"))
    }

    private func draw(_ shot: Shot, theme: String) async throws -> NSImage {
        if shot == .add { return addList(theme) }
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let board = fixture.board
        let frame = try board.addFrameForPanel()
        let state = EnsembleChatViewStates.shared.state(for: board).frames.state(for: frame)
        // The mock puts the keyboard in the name of a new frame.
        state.wantsName = shot == .empty
        var selected: CanvasCardID?
        if shot != .empty {
            try board.edit { $0.cards[0].title = "Orb architecture" }
            selected = try fill(board, frame: frame)
        }
        let mounted = MountedFramePanel(
            board, session: fixture.session, item: .frame(frame), theme: theme,
            size: shot.mock.size, isFullSize: shot == .full)
        defer { mounted.close() }
        #expect(await mounted.settle { state.visibleSize.width > 0 })
        await mounted.rest(20)
        if shot == .selected, let selected {
            state.select([selected])
            mounted.window.makeFirstResponder(mounted.views(ChatFrameKeys.Host.self).first)
        }
        await mounted.rest(20)
        // The pointer of the Mac decides on hover, so the look is drawn over the
        // Pen: the eighth tool of 27 pt, with 2 pt between them.
        if shot == .hover {
            let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
            let surface = mounted.views(ChatFrameKeys.Host.self)[0]
            let place = surface.convert(surface.bounds, to: nil)
            let look = window(
                ChatFrameToolLook(
                    key: CanvasBoardKeyMap.toolKeys[.pen], isHovering: true
                ) { Image(systemName: CanvasWhiteboardToolKind.pen.symbol) },
                size: CGSize(width: 27, height: 26), theme: resolved)
            let picture = image(of: mounted.window)
            picture.lockFocus()
            image(of: look).draw(
                in: CGRect(x: place.minX + 7 * 29, y: place.maxY + 36, width: 27, height: 26))
            picture.unlockFocus()
            return picture
        }
        return image(of: mounted.window)
    }

    /// The sample of the mock: five icons and four links.
    private func fill(_ board: CanvasBoardState, frame: CanvasCardID) throws -> CanvasCardID {
        let origin = try #require(board.cards.first { $0.id == frame }?.rect)
        func icon(_ id: String, _ label: String, _ x: Double, _ y: Double) -> CanvasCard {
            CanvasCard(
                title: label,
                rect: CanvasRect(x: origin.x + x - 16, y: origin.y + y - 8, width: 96, height: 104),
                content: .serviceIcon(CanvasServiceIcon(packID: "common", iconID: id, label: label))
            )
        }
        let cards = [
            icon("desktop-app", "Agent program", 30, 170), icon("api", "Event helper", 180, 170),
            icon("database", "Agent tracking", 330, 170), icon("user", "Status bar orb", 510, 80),
            icon("mobile-app", "Live Activity", 510, 260),
        ]
        let links = [
            (0, 1, "hook event"), (1, 2, "socket"), (2, 3, "state"), (2, 4, "state"),
        ].map { CanvasConnection(from: cards[$0.0].id, to: cards[$0.1].id, label: $0.2) }
        try board.appendToFrame(frame, cards: cards, connections: links)
        return cards[2].id
    }

    /// A popover has its own window, so the list is drawn alone.
    private func addList(_ theme: String) -> NSImage {
        let resolved = RafuThemeCatalog.resolved(identifier: theme, systemScheme: .dark)
        let size = Shot.add.mock.size
        return image(
            of: window(
                ChatPanelAddList(isFull: false, choose: { _ in }, dismiss: {})
                    .background(resolved.palette.elevatedBackground, in: .rect(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(resolved.palette.borderSubtle)
                    }
                    .padding(.top, 40)
                    .frame(width: size.width, height: size.height, alignment: .top),
                size: size, theme: resolved))
    }

    private func window(_ view: some View, size: CGSize, theme: RafuTheme) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.backgroundColor = NSColor(theme.palette.editorBackground)
        window.contentView = NSHostingView(rootView: view.rafuTheme(theme).rafuTypeScope())
        return window
    }

    private func image(of window: NSWindow) -> NSImage {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: size, flipped: false) { bounds in
            window.backgroundColor.setFill()
            bounds.fill()
            return true
        }
        let result = NSImage(size: size)
        result.lockFocus()
        image.draw(in: CGRect(origin: .zero, size: size))
        bitmap.draw(in: CGRect(origin: .zero, size: size))
        result.unlockFocus()
        return result
    }
}
