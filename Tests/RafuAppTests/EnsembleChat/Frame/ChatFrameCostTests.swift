import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The cost of the drawing surface with a full board. It holds the main thread
/// and puts an almost clear window on the screen for some seconds, thus it runs
/// only with `RAFU_FRAME_COST=1`.
@Suite(
    "Cost of the frame surface", .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RAFU_FRAME_COST"] != nil))
@MainActor
struct ChatFrameCostTests {
    private func megabytes() -> Double {
        Double(ProcessMemorySampler.footprint() ?? 0) / 1_048_576
    }

    private func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private func show(_ window: NSWindow) {
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.setFrameOrigin(CGPoint(x: 60, y: 60))
        window.orderBack(nil)
    }

    /// From the change to the end of the commit to Core Animation.
    private func milliseconds(_ window: NSWindow, _ change: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        change()
        window.contentView?.layoutSubtreeIfNeeded()
        CATransaction.flush()
        return (CACurrentMediaTime() - start) * 1_000
    }

    private func p95(_ values: [Double]) -> Double {
        values.sorted()[min(values.count - 1, values.count * 95 / 100)]
    }

    private func wave(_ index: Int, in area: CanvasRect) -> [(Double, Double)] {
        (0..<24).map { step in
            (
                area.x + 40 + Double(index % 9) * 30 + Double(step) * 12,
                area.y + 60 + Double(index % 10) * 26 + 24 * sin(Double(step + index) / 3)
            )
        }
    }

    @Test("Draw 90 strokes, scroll, zoom, rest and close", arguments: [420.0, 1_100.0])
    func panel(_ width: Double) async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let frame = try fixture.board.addFrameForPanel()
        let mounted = MountedFramePanel(
            fixture.board, session: fixture.session, item: .frame(frame),
            size: CGSize(width: width, height: 716), isFullSize: width > 1_000, takesMouse: true)
        show(mounted.window)
        #expect(await mounted.settle { mounted.state.visibleSize.width > 0 })
        let area = try #require(mounted.state.extent)
        mounted.state.tool.kind = .pen
        await mounted.rest(40)
        let start = megabytes()
        var previews: [Double] = []
        var commits: [Double] = []
        for index in 0..<90 {
            let points = wave(index, in: area)
            mounted.mouse(.leftMouseDown, mounted.point(points[0].0, points[0].1))
            for (x, y) in points.dropFirst() {
                previews.append(
                    milliseconds(mounted.window) {
                        mounted.mouse(.leftMouseDragged, mounted.point(x, y))
                    })
                try await Task.sleep(for: .milliseconds(4))
            }
            commits.append(
                milliseconds(mounted.window) {
                    mounted.mouse(
                        .leftMouseUp, mounted.point(points[23].0, points[23].1))
                })
            try await Task.sleep(for: .milliseconds(8))
        }
        #expect(mounted.board.cards.count == 91)
        let drawn = megabytes()
        var pans: [Double] = []
        for step in 0..<120 {
            pans.append(
                milliseconds(mounted.window) {
                    mounted.state.pan(dx: step < 60 ? 3 : -3, dy: step < 60 ? 2 : -2)
                })
            try await Task.sleep(for: .milliseconds(8))
        }
        let panned = megabytes()
        var zooms: [Double] = []
        for step in 0..<120 {
            zooms.append(
                milliseconds(mounted.window) {
                    mounted.state.zoom(
                        toScale: mounted.state.viewport.scale * (step < 60 ? 1.015 : 1 / 1.015),
                        from: mounted.state.viewport, anchor: CGPoint(x: 200, y: 250))
                })
            try await Task.sleep(for: .milliseconds(8))
        }
        let zoomed = megabytes()
        try await Task.sleep(for: .seconds(4))
        let rested = megabytes()
        let cpu = cpuSeconds()
        try await Task.sleep(for: .seconds(3))
        let idle = (cpuSeconds() - cpu) / 3 * 100
        mounted.close()
        try await Task.sleep(for: .seconds(2))
        print(
            "MEASURE panel \(Int(width)) pt:",
            String(
                format:
                    "start %.0f, 90 strokes %.0f, scroll %.0f, zoom %.0f, 4 s rest %.0f, closed %.0f MB;"
                    + " p95 preview %.1f, commit %.1f, scroll %.1f, zoom %.1f ms; idle CPU %.1f %%",
                start, drawn, panned, zoomed, rested, megabytes(), p95(previews), p95(commits),
                p95(pans), p95(zooms), idle))
    }

    /// What the prototype did: a full card shell of the board for each stroke.
    @Test("The board view with 90 strokes, for comparison")
    func board() async throws {
        let mounted = MountedFieldBoard(.init(), [], size: CGSize(width: 420, height: 580))
        show(mounted.window)
        #expect(await mounted.settle { mounted.board.visibleSize.width > 0 })
        try await Task.sleep(for: .seconds(4))
        let start = megabytes()
        let area = CanvasRect(x: 0, y: 0, width: 640, height: 400)
        var commits: [Double] = []
        for index in 0..<90 {
            let made = try #require(
                CanvasWhiteboardGeometry.strokeCard(
                    kind: .freehand,
                    samples: wave(index, in: area).map { CGPoint(x: $0.0, y: $0.1) },
                    style: CanvasStroke(kind: .freehand, points: [])))
            commits.append(
                milliseconds(mounted.window) {
                    CanvasWhiteboardEdit.place(
                        CanvasCard(
                            title: "Pen", rect: made.rect, content: .stroke(made.stroke)),
                        on: mounted.board)
                })
            try await Task.sleep(for: .milliseconds(60))
        }
        let drawn = megabytes()
        try await Task.sleep(for: .seconds(4))
        let rested = megabytes()
        var panned = 0.0
        for step in 0..<120 {
            var next = mounted.board.viewport
            next.x += step < 60 ? 3 : -3
            _ = milliseconds(mounted.window) { mounted.board.setViewport(next) }
            try await Task.sleep(for: .milliseconds(8))
            panned = max(panned, megabytes())
        }
        try await Task.sleep(for: .seconds(4))
        let still = megabytes()
        mounted.close()
        print(
            "MEASURE board:",
            String(
                format:
                    "start %.0f, 90 strokes %.0f, 4 s rest %.0f, scroll %.0f, 4 s rest %.0f MB;"
                    + " p95 commit %.1f ms",
                start, drawn, rested, panned, still, p95(commits)))
    }
}
