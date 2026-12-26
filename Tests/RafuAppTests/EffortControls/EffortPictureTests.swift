import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_EFFORT_PICS=<folder>` draws the model picker for
/// the side-by-side pictures. No window is on a screen.
@Suite("Pictures of the effort controls", .serialized)
@MainActor
struct EffortPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_EFFORT_PICS"]

    /// The same names on two branches, to compare the files byte for byte.
    @Test("The picker with no stored option", .enabled(if: folder != nil))
    func today() throws {
        let folder = URL(filePath: try #require(Self.folder)).appending(path: "today")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let contents: [(String, ModelPickerValues)] = [
            ("codex", EffortFixtures.codex()),
            ("codex-ultra", EffortFixtures.codex(effort: "ultra", speed: .fast)),
            ("codex-ultrafast", EffortFixtures.codex(hasUltrafast: true)),
            ("codex-one", EffortFixtures.codex(levels: 1)),
            ("claude", EffortFixtures.claude()),
            ("claude-auto", EffortFixtures.claude(effort: "auto")),
            ("claude-none", EffortFixtures.claude(effort: nil)),
            ("agy", EffortFixtures.antigravity()),
            ("agy-fixed", EffortFixtures.antigravity(model: "orch-neon")),
        ]
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            for (name, values) in contents {
                let view = RafuModelPickerPopover(
                    content: .init(
                        headline: "Restarts and keeps the conversation", tint: theme.palette.info,
                        values: values), takesFocus: false
                ) { _ in }
                try Self.write(
                    view, theme: theme, to: folder.appending(path: "\(choice.rawValue)-\(name).png")
                )
            }
        }
    }

    private static let styles: [(String, EffortControlStyle)] = [
        ("slider", .slider), ("rail", .rail), ("ladder", .ladder), ("gearbox", .gearLever),
        ("dial", .dial), ("stitch", .stitches),
    ]

    @Test("Each control, and each state of the prototype", .enabled(if: folder != nil))
    func controls() throws {
        let folder = URL(filePath: try #require(Self.folder)).appending(path: "app")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let info = theme.palette.info
            var contents: [(String, ModelPickerValues, Color, String)] = []
            let restarts = "Restarts and keeps the conversation"
            for effort in ["low", "high", "ultra"] {
                contents.append(
                    ("codex-\(effort)", EffortFixtures.codex(effort: effort), info, restarts))
            }
            for levels in 1...5 {
                contents.append(
                    (
                        "levels-\(levels)", EffortFixtures.codex(effort: "high", levels: levels),
                        info, restarts
                    ))
            }
            contents.append(
                ("fast", EffortFixtures.codex(speed: .fast), info, restarts))
            contents.append(
                ("ultrafast", EffortFixtures.codex(hasUltrafast: true), info, restarts))
            let orange = Color(red: 0.851, green: 0.467, blue: 0.341)
            for effort in ["medium", "auto"] {
                contents.append(
                    (
                        "claude-\(effort)", EffortFixtures.claude(effort: effort), orange,
                        "Applies now"
                    )
                )
            }
            for (name, model) in [("agy", "neon-high"), ("agy-fixed", "orch-neon")] {
                contents.append(
                    (
                        name, EffortFixtures.antigravity(model: model),
                        theme.palette.remoteIndicator, restarts
                    ))
            }
            for (styleName, style) in Self.styles {
                for (name, values, tint, headline) in contents {
                    let view = RafuModelPickerPopover(
                        content: .init(headline: headline, tint: tint, values: values),
                        takesFocus: false
                    ) { _ in }
                    try Self.write(
                        view.environment(\.effortControlStyle, style), theme: theme,
                        to: folder.appending(
                            path: "\(theme.isDark ? "indigo" : "khadi")-\(styleName)-\(name).png"))
                }
            }
        }
    }

    @Test("Each control in each theme", .enabled(if: folder != nil))
    func themes() throws {
        let folder = URL(filePath: try #require(Self.folder)).appending(path: "themes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            for (name, style) in Self.styles {
                let view = RafuModelPickerPopover(
                    content: .init(
                        headline: "Applies now", tint: theme.palette.info,
                        values: EffortFixtures.claude(effort: "high")), takesFocus: false
                ) { _ in }
                try Self.write(
                    view.environment(\.effortControlStyle, style), theme: theme,
                    to: folder.appending(path: "\(choice.rawValue)-\(name).png"))
            }
        }
    }

    /// The moving states: the start, the middle and the end of one drag.
    @Test("Each control in a drag, and the guard", .enabled(if: folder != nil))
    func drags() throws {
        let folder = URL(filePath: try #require(Self.folder)).appending(path: "drag")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let box = EffortGearbox(count: 6)
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            let name = theme.isDark ? "indigo" : "khadi"
            func run(
                _ style: EffortControlStyle, _ title: String,
                _ path: (EffortMount) -> [CGPoint]
            ) throws {
                let mounted = EffortMount(
                    EffortFixtures.codex(hasFast: false), style, theme: theme, motion: .full)
                defer { mounted.close() }
                for (step, point) in path(mounted).enumerated() {
                    if step == 0 { mounted.press(point) } else { mounted.drag(point) }
                    // A picture shows the end of a short animation.
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
                    try mounted.picture().write(
                        to: folder.appending(path: "\(name)-\(title)-\(step).png"))
                }
            }
            try run(.gearLever, "gearbox") { mounted in
                [
                    mounted.plate(box.gates[2]), mounted.plate(CGPoint(x: 130, y: 32)),
                    mounted.plate(CGPoint(x: 164, y: 32)), mounted.plate(box.gates[5]),
                ]
            }
            try run(.dial, "dial") { [$0.dial(16, 16), $0.dial(40, 9), $0.dial(58, 45)] }
            try run(.stitches, "stitch") { [$0.stitch(84), $0.stitch(120), $0.stitch(190)] }
            try run(.rail, "rail") { [$0.rail(98), $0.rail(70), $0.rail(6)] }
            try run(.ladder, "ladder") { [$0.ladder(66), $0.ladder(48), $0.ladder(6)] }
            for (title, isUltrafast) in [("switch", false), ("segments", true)] {
                let mounted = EffortMount(
                    EffortFixtures.codex(hasUltrafast: isUltrafast), .gearLever, theme: theme)
                defer { mounted.close() }
                for step in 0..<3 {
                    try mounted.picture().write(
                        to: folder.appending(path: "\(name)-guard-\(title)-\(step).png"))
                    mounted.speed(.fast)
                }
            }
        }
    }

    static func write(_ view: some View, theme: RafuTheme, to url: URL) throws {
        let host = NSHostingView(
            rootView: AnyView(
                view.environment(\.rafuMotionAllowed, false).rafuTheme(theme)
                    .environment(\.colorScheme, theme.isDark ? .dark : .light)))
        host.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(
            contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for _ in 0..<4 {
            RunLoop.main.run(until: Date())
            host.layoutSubtreeIfNeeded()
        }
        let size = host.bounds.size
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
