import Foundation
import Testing

@testable import RafuApp

@Suite("Canvas compact face metrics")
struct CanvasCompactFaceMetricsTests {
    private func close(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) < 0.0001
    }

    @Test("Summary sizes are constant screen points at 40 %")
    func summaryAtFortyPercent() {
        let metrics = CanvasCompactFaceMetrics(face: .summary, scale: 0.4)
        #expect(close(metrics.glyph, 37.5))
        #expect(close(metrics.glyph * 0.4, CanvasCompactFaceMetrics.summaryGlyph))
        #expect(close(metrics.dot, 15))
        #expect(close(metrics.pillFont * 0.4, 11))
        #expect(close(metrics.padding * 0.4, 9))
        #expect(metrics.titleFont == CanvasZoomMetrics.titleFontSize(scale: 0.4))
    }

    @Test("The silhouette glyph is 24 screen points at 20 %")
    func silhouetteAtTwentyPercent() {
        let metrics = CanvasCompactFaceMetrics(face: .silhouette, scale: 0.2)
        #expect(close(metrics.glyph, 120))
        #expect(close(metrics.dot, 30))
    }

    @Test("A silhouette hides its title on a card under 60 screen points wide")
    func silhouetteTitle() {
        #expect(!CanvasCompactFaceMetrics.showsTitle(face: .silhouette, onScreenWidth: 50))
        #expect(CanvasCompactFaceMetrics.showsTitle(face: .silhouette, onScreenWidth: 60))
        #expect(CanvasCompactFaceMetrics.showsTitle(face: .summary, onScreenWidth: 10))
        // A low card would cut its title.
        #expect(
            !CanvasCompactFaceMetrics.showsTitle(
                face: .silhouette, onScreenWidth: 60, onScreenHeight: 43))
    }

    @Test("A broken scale falls back instead of dividing by zero")
    func brokenScale() {
        let metrics = CanvasCompactFaceMetrics(face: .summary, scale: 0)
        #expect(metrics.glyph.isFinite)
        #expect(close(metrics.glyph, CanvasCompactFaceMetrics.summaryGlyph))
    }

    @Test("The silhouette glyph fits inside a small card")
    func fittedGlyph() {
        #expect(CanvasCompactFaceMetrics.fittedGlyph(240, cardWidth: 380, cardHeight: 260) == 156)
        #expect(CanvasCompactFaceMetrics.fittedGlyph(120, cardWidth: 380, cardHeight: 260) == 120)
        #expect(CanvasCompactFaceMetrics.fittedGlyph(120, cardWidth: 0, cardHeight: 0) == 120)
    }

    @Test("The start buttons need a card of 150 by 96 points on the screen")
    func startButtons() {
        #expect(CanvasCompactFaceMetrics.showsStartButtons(.init(width: 150, height: 96)))
        #expect(!CanvasCompactFaceMetrics.showsStartButtons(.init(width: 149, height: 200)))
        #expect(!CanvasCompactFaceMetrics.showsStartButtons(.init(width: 300, height: 95)))
    }

    @Test("Only a wait for the user and a failure have a strong pill on a quiet card")
    func pillFill() {
        #expect(CanvasCompactFaceMetrics.pillFill(.needsYou(.approval), .quiet) == 0.18)
        #expect(CanvasCompactFaceMetrics.pillFill(.failed, .stateEdge) == 0.18)
        #expect(CanvasCompactFaceMetrics.pillFill(.working, .stateEdge) == 0.14)
        #expect(CanvasCompactFaceMetrics.pillFill(.stopped, .quiet) == nil)
    }

    @Test("The line of a zoomed-out card never repeats its title and is never empty")
    func compactLine() {
        func line(_ line: String, _ state: String? = nil, isAgent: Bool = false) -> String {
            CanvasCardPresentation.compactLine(
                line, title: "Plan", kind: "Note", state: state, isAgent: isAgent)
        }
        #expect(line("Plan") == "Note")
        #expect(line("") == "Note")
        #expect(line("1/2 tasks") == "1/2 tasks")
        #expect(line("~/app", "Running") == "Running · ~/app")
        #expect(line("Plan", isAgent: true).isEmpty)
    }

    @Test("The age of the last conversation is one short line")
    func lastActive() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func text(_ seconds: Double) -> String {
            CanvasStoppedAgentText.lastActive(now.addingTimeInterval(-seconds), now: now)
        }
        #expect(text(-5) == "Last active just now")
        #expect(text(12 * 60) == "Last active 12 min ago")
        #expect(text(2 * 3_600 + 5) == "Last active 2 h ago")
        #expect(text(50 * 3_600) == "Last active 2 d ago")
    }
}
