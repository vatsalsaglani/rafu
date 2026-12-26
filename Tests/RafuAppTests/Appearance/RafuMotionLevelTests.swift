import Foundation
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Motion level")
@MainActor
struct RafuMotionLevelTests {
    @Test("An animation runs once at Full, as a fade at Calm, and not at Off")
    func once() {
        let move = RafuMotion.nodeCreate
        #expect(RafuMotionLevel.full.once(move) == move)
        #expect(RafuMotionLevel.calm.once(move) == RafuMotion.reducedFade)
        #expect(RafuMotionLevel.calm.once(move, reduced: nil) == nil)
        #expect(RafuMotionLevel.off.once(move) == nil)
    }

    @Test("A loop runs only at Full while a person can see the window")
    func loops() {
        #expect(RafuMotionLevel.full.allowsLoop(gateOpen: true))
        #expect(!RafuMotionLevel.full.allowsLoop(gateOpen: false))
        for level in [RafuMotionLevel.calm, .off] {
            #expect(!level.allowsLoop(gateOpen: true))
        }
        #expect(!RafuMotionLevel.full.limited(reduceMotion: true).allowsLoop(gateOpen: true))
    }

    /// Two older views have no gate: the dot of one message has an end, and
    /// the sparkle of the model picker lives as long as its popover.
    private static let withoutGate: Set = [
        "Canvas/Views/CanvasEdgeLayer.swift", "Support/RafuModelPickerPopover.swift",
    ]

    @Test("Each loop in the source reads the motion gate")
    func sourcePolicy() throws {
        let root = AppearanceSource.root()
        let files = try #require(
            FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let loop = try Regex(#"\.repeatForever\(|TimelineView\(\s*\.animation"#)
        var loops = 0
        var found: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains(loop) else { continue }
            loops += 1
            let path = String(file.path.dropFirst(root.path.count + 1))
            if !Self.withoutGate.contains(path), !source.contains("rafuMotionAllowed") {
                found.append(path)
            }
        }
        #expect(loops >= 6, "the scan finds the loops")
        #expect(
            found.isEmpty,
            """
            A loop must stop when nobody sees it and when the motion option is not Full. Read \
            @Environment(\\.rafuMotionAllowed) and show the still pose on false: \
            \(found.joined(separator: ", "))
            """)
    }
}
