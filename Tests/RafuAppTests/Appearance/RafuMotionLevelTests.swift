import AppKit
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
            if !source.contains("rafuMotionAllowed") {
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

    @Test("A view and other code get the same answer: Calm and Off move less")
    func reduced() {
        for level in RafuMotionLevel.allCases {
            var environment = EnvironmentValues()
            environment.rafuMotionLevel = level
            let isReduced = level != .full || environment.accessibilityReduceMotion
            #expect(environment.rafuReduceMotion == isReduced)
        }
    }

    @Test("Only the files of other work read Reduce Motion without the option")
    func readers() throws {
        let root = AppearanceSource.root()
        let files = try #require(
            FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        // The level itself, the settings, and two views that take the change
        // with the next edit of their owner.
        let known: Set = [
            "Support/RafuMotionLevel.swift", "Support/RafuMotionGate.swift",
            "Appearance/AppearanceResolver.swift", "Canvas/Views/CanvasCardViews.swift",
            "Views/WorkspaceSidebarView.swift",
        ]
        let reader = try Regex(
            #"\\\.accessibilityReduceMotion\)|accessibilityDisplayShouldReduceMotion"#)
        var found: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let path = String(file.path.dropFirst(root.path.count + 1))
            guard !known.contains(path) else { continue }
            if try String(contentsOf: file, encoding: .utf8).contains(reader) { found.append(path) }
        }
        #expect(
            found.isEmpty,
            """
            Read @Environment(\\.rafuReduceMotion) in a view and RafuMotionLevel.isReduced in \
            other code: Reduce Motion alone does not know Calm and Off. \
            \(found.joined(separator: ", "))
            """)
    }

    @Test("Off stops an animation below the root, also one that reads no level")
    func off() {
        for isOff in [false, true] {
            let log = MotionLog()
            let model = MotionModel()
            let view = NSHostingView(
                rootView: MotionProbe(model: model, log: log).rafuStopsAnimations(isOff))
            view.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
            view.layoutSubtreeIfNeeded()
            log.animated = 0
            withAnimation(.linear) { model.isOn.toggle() }
            view.layoutSubtreeIfNeeded()
            #expect((log.animated == 0) == isOff, "isOff \(isOff)")
        }
    }

    @Test("The sparkle of the effort slider has its still pose at Calm and Off")
    func sparkle() throws {
        func picture(_ level: RafuMotionLevel, gateOpen: Bool = true) throws -> Data {
            let view = NSHostingView(
                rootView: ModelPickerEffortSlider(
                    steps: ["low", "medium", "high"], chosen: "high", unlisted: nil,
                    tint: .orange, isPointerChange: false, preview: { _ in }, choose: { _ in }
                )
                .environment(\.rafuMotionLevel, level)
                .environment(\.rafuMotionAllowed, level.allowsLoop(gateOpen: gateOpen)))
            view.frame = CGRect(x: 0, y: 0, width: 230, height: 70)
            return try Self.picture(view)
        }
        let still = try picture(.off)
        #expect(try picture(.calm) == still)
        #expect(try picture(.full, gateOpen: false) == still)
        // With Reduce Motion on this Mac, Full is Calm.
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        #expect(try picture(.full) != still)
    }

    private static func picture(_ view: NSView) throws -> Data {
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }
}

@MainActor private final class MotionLog { var animated = 0 }

@Observable @MainActor private final class MotionModel { var isOn = false }

private struct MotionProbe: View {
    let model: MotionModel
    let log: MotionLog

    var body: some View {
        Color.red
            .opacity(model.isOn ? 1 : 0.5)
            .transaction(value: model.isOn) { [log] transaction in
                MainActor.assumeIsolated { if transaction.animation != nil { log.animated += 1 } }
            }
            .animation(.spring, value: model.isOn)
    }
}
