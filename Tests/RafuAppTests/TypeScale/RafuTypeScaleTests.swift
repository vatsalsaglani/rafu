import AppKit
import SwiftUI
import Testing

@testable import RafuApp

@MainActor
private final class ScaleLog {
    private(set) var values: [String: CGFloat] = [:]

    func add(_ name: String, _ scale: CGFloat) { values[name] = scale }
}

private struct Probe: View {
    @Environment(\.rafuTypeScale) private var scale
    let name: String
    let log: ScaleLog

    var body: some View {
        let _ = log.add(name, scale)
        Text(name)
    }
}

@Suite("Interface type scale")
@MainActor
struct RafuTypeScaleTests {
    private func height(_ view: some View) -> CGFloat {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
            .height
    }

    @Test("Standard gives exactly the system font")
    func standard() {
        #expect(RafuInterfaceTextSize.allCases.map(\.scale) == [1, 1.15, 1.31])
        #expect(RafuInterfaceScale.textSize == .standard)
        #expect(RafuInterfaceScale.density == .compact)
        #expect(
            RafuFont.rafu(11, weight: .medium).resolved(scale: 1)
                == .system(size: 11, weight: .medium))
        #expect(
            RafuFont.rafu(10).monospacedDigit().resolved(scale: 1)
                == Font.system(size: 10).monospacedDigit())
        #expect(
            RafuFont.rafu(.caption).weight(.semibold).resolved(scale: 1)
                == Font.system(.caption).weight(.semibold))
        #expect(
            RafuFont.rafu(20).resolved(scale: 1.15) == .system(size: 23.0))
    }

    @Test("The text style table is the one of AppKit")
    func styles() {
        let pairs: [(Font.TextStyle, NSFont.TextStyle)] = [
            (.largeTitle, .largeTitle), (.title, .title1), (.title2, .title2), (.title3, .title3),
            (.headline, .headline), (.body, .body), (.callout, .callout),
            (.subheadline, .subheadline), (.footnote, .footnote), (.caption, .caption1),
            (.caption2, .caption2),
        ]
        for (style, native) in pairs {
            let size = NSFont.preferredFont(forTextStyle: native).pointSize
            #expect(RafuFont.nativeStyle(style).size == size, "\(style)")
        }
    }

    @Test("Text grows with the scope, also with no font of its own")
    func growth() {
        let text = Text("gyp").font(.rafu(13))
        #expect(height(text.rafuTypeScope(1)) == height(Text("gyp").font(.system(size: 13))))
        #expect(height(text.rafuTypeScope(1.31)) > height(text))
        #expect(height(Text("gyp").rafuTypeScope(1.31)) > height(Text("gyp")))
        // The board: its own scale is 1 in a larger window.
        #expect(height(text.rafuTypeScope(1).rafuTypeScope(1.31)) == height(text))
        #expect(height(Text("gyp").rafuTypeScope(1).rafuTypeScope(1.31)) == height(Text("gyp")))
        // An equal scale keeps the font of the parent.
        let large = Font.system(size: 30)
        #expect(
            height(Text("gyp").rafuTypeScope(1).font(large)) == height(Text("gyp").font(large)))
    }

    @Test("The scale reaches the panes of a terminal split")
    func terminalSplit() {
        let log = ScaleLog()
        let view = NSHostingView(
            rootView: TerminalGroupSplitView(
                id: TerminalGroupSplitID(), axis: .columns, fraction: 0.5,
                onUserDividerChange: { _, _ in }
            ) {
                Probe(name: "first", log: log)
            } second: {
                Probe(name: "second", log: log)
            }.rafuTypeScope(1.31))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 200)
        view.layoutSubtreeIfNeeded()
        #expect(log.values == ["first": 1.31, "second": 1.31])
    }

    @Test("Compact is the spacing of today, and Comfortable is not lower")
    func density() {
        let today: [RafuDensity.Row: CGFloat] = [
            .fileTree: 26, .sourceControl: 24, .history: 22, .terminalPane: 22, .twoLine: 40,
            .commandPalette: 38, .panelHeader: 24, .tab: 28, .settings: 36,
        ]
        let comfortable: [RafuDensity.Row: CGFloat] = [
            .fileTree: 30, .sourceControl: 28, .history: 26, .terminalPane: 26, .twoLine: 46,
            .commandPalette: 44, .panelHeader: 28, .tab: 32, .settings: 42,
        ]
        for row in RafuDensity.Row.allCases {
            #expect(RafuDensity.compact.height(row, scale: 1) == today[row], "\(row)")
            #expect(RafuDensity.comfortable.height(row, scale: 1) == comfortable[row], "\(row)")
        }
    }

    @Test("A row is never lower than its scaled text plus 4 pt")
    func rowFloor() {
        // 13 pt at Larger is 17.03 pt: a 21 pt line at the most.
        let line = RafuFont.lineHeight(13, scale: 1.31)
        #expect(line >= height(Text("gyp").font(.rafu(13)).rafuTypeScope(1.31)))
        for (density, scale) in [
            (RafuDensity.compact, 1.0), (.compact, 1.31), (.comfortable, 1.31),
        ] {
            for row in RafuDensity.Row.allCases {
                #expect(density.height(row, scale: scale) >= density.height(row))
            }
            #expect(
                density.height(.sourceControl, scale: scale)
                    >= RafuFont.lineHeight(13, scale: scale) + 4)
        }
        // The row grows with its text, as in the prototype.
        #expect(RafuDensity.compact.height(.sourceControl, scale: 1.31) == max(31, line + 4))
        for size in [8.0, 10, 11, 12, 12.5, 13] {
            let drawn = height(Text("gyp").font(.system(size: size)))
            #expect(RafuFont.lineHeight(size, scale: 1) >= drawn, "\(size)")
        }
    }
}
