import AppKit
import Testing

@testable import RafuApp

@Suite("Zoom of a diagram in the side panel", .serialized)
@MainActor
struct ChatDiagramZoomTests {
    private static let source =
        "flowchart LR\n  A[First step] --> B[Second step] --> C[Third step] --> D[Last step]"

    @Test("It opens with everything in view. Keys zoom about the middle, and Command-0 goes back")
    func keys() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let id = try fixture.board.add(title: "Plan", content: .mermaid(source: Self.source))
        let mounted = MountedFramePanel(
            fixture.board, session: fixture.session, item: .card(id), takesMouse: true)
        defer { mounted.close() }
        let state = EnsembleChatViewStates.shared.state(for: fixture.board).frames.state(for: id)
        #expect(await mounted.settle { state.extent != nil && state.visibleSize.width > 0 })
        await mounted.rest()
        let extent = try #require(state.extent)
        let all = state.viewport
        #expect(extent.width * all.scale <= Double(state.visibleSize.width))
        #expect(all == ChatFrameGeometry.fitted(extent, in: state.visibleSize))

        mounted.window.makeFirstResponder(mounted.views(ChatFrameKeys.Host.self).first)
        let middle = state.center
        mounted.press("=", code: 24, .command)
        mounted.press("+", code: 24, [.command, .shift])
        #expect(abs(state.viewport.scale - all.scale * 1.5625) < 0.000_1)
        #expect(abs(state.center.x - middle.x) < 0.5)
        // A new width keeps the zoom that the user chose.
        let near = state.viewport.scale
        state.resized(to: CGSize(width: 700, height: 500))
        #expect(state.viewport.scale == near)
        mounted.press("-", code: 27, .command)
        #expect(state.viewport.scale < near)
        mounted.press("0", code: 29, .command)
        #expect(state.viewport == ChatFrameGeometry.fitted(extent, in: state.visibleSize))
    }

    @Test("Another text of the diagram keeps the zoom, and fits again only when all was in view")
    func newSize() {
        let state = ChatFrameSurfaceState()
        state.resized(to: CGSize(width: 400, height: 400))
        state.show(size: CGSize(width: 1_000, height: 200))
        let all = state.viewport
        state.show(size: CGSize(width: 2_000, height: 200))
        #expect(state.viewport.scale < all.scale)
        state.zoom(by: 3)
        let scale = state.viewport.scale
        state.show(size: CGSize(width: 1_500, height: 200))
        #expect(state.viewport.scale == scale)
    }

    @Test("Only the part in view is drawn again, and it is the same picture as in the full one")
    func part() async throws {
        let size = CGSize(width: 1_000, height: 400)
        let part = ChatDiagramSurface.visiblePart(
            of: size, viewport: CanvasViewport(scale: 2, x: -200, y: 40),
            pane: CGSize(width: 400, height: 300))
        #expect(part == CGRect(x: 100, y: 0, width: 200, height: 130))

        guard case .diagram(let diagram) = MarkdownParser().parseMermaid(Self.source) else {
            Issue.record("Not a diagram")
            return
        }
        let theme = MermaidThemeSpec(theme: RafuThemeCatalog.indigo)
        let full = try await MermaidRenderService.shared.raster(
            for: diagram, theme: theme, scale: 2)
        let region = CGRect(
            x: 20, y: 10, width: (full.pointSize.width / 2).rounded(.down),
            height: (full.pointSize.height / 2).rounded(.down))
        let near = try await MermaidRenderService.shared.raster(
            for: diagram, theme: theme, scale: 2, region: region)
        #expect(near.origin == region.origin && near.pointSize == region.size)
        let cut = try #require(
            full.image.cropping(
                to: CGRect(
                    x: region.minX * 2, y: region.minY * 2, width: region.width * 2,
                    height: region.height * 2)))
        let (first, second) = (
            NSBitmapImageRep(cgImage: near.image), NSBitmapImageRep(cgImage: cut)
        )
        var different = 0
        for x in stride(from: 0, to: first.pixelsWide, by: 3) {
            for y in stride(from: 0, to: first.pixelsHigh, by: 3) {
                let a = first.colorAt(x: x, y: y)?.redComponent ?? 0
                let b = second.colorAt(x: x, y: y)?.redComponent ?? 0
                if abs(a - b) > 0.05 { different += 1 }
            }
        }
        #expect(different == 0)
    }
}
