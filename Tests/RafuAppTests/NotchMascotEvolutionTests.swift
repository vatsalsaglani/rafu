import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// The gradients of the yarn: their colours, their pictures and their setting.
@Suite("The evolutions of the yarn mascot", .serialized)
@MainActor
struct NotchMascotEvolutionTests {
    private static let evolved = RafuMascotYarnLook.allCases.filter { $0 != .theme }

    private static func bytes(_ color: RafuMascotDye.RGB) -> [Int] {
        (0..<3).map { Int((color[$0] * 255).rounded()) }
    }

    /// The output of `python script/mascot/dye.py`.
    @Test(
        "Each theme has the three colours of the Python copy",
        arguments: [
            (RafuThemeChoice.indigo, [0xE3A857, 0xE18E8E, 0xD59CE6]),
            (.khadi, [0x7A5417, 0xAD3B3B, 0x9563A2]),
            (.moss, [0xC8D96A, 0x64D8C3, 0x82C8FF]),
            (.slate, [0xFFCF7A, 0xFFB3AC, 0xFFBCFF]),
            (.chalk, [0x4338CA, 0xBB2AA0, 0xB4232A]),
            (.dracula, [0xC5A0FA, 0xFF79C6, 0xF39E5C]),
            (.notionLight, [0x016EC9, 0x9262B5, 0xE55252]),
            (.notionDark, [0x59A3D1, 0xA073DE, 0xCF7DA0]),
            (.githubLight, [0x0969DA, 0x8250DF, 0xCF222E]),
            (.githubDark, [0x4493F8, 0xC79BF6, 0xFF7B72]),
        ])
    func stops(_ choice: RafuThemeChoice, _ expected: [Int]) {
        let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
        let stops = RafuMascotDye.stops(
            accent: RafuMascotDye.rgb(theme.palette.accent),
            others: RafuMascotDye.others(of: theme))
        #expect(stops.count == 3)
        for (stop, hex) in zip(stops, expected) {
            let want = [hex >> 16 & 0xFF, hex >> 8 & 0xFF, hex & 0xFF]
            for (got, want) in zip(Self.bytes(stop), want) {
                #expect(abs(got - want) <= 2, "\(theme.name): \(Self.bytes(stop)), not \(want)")
            }
        }
    }

    @Test("A theme with no colours, and one with a grey accent, still have a gradient")
    func poorThemes() {
        for accent in [
            RafuMascotDye.RGB(0.2, 0.5, 0.9), .init(0.5, 0.5, 0.5), .init(0.3, 0.8, 0.4), .zero,
            .one,
        ] {
            let stops = RafuMascotDye.stops(accent: accent, others: [])
            #expect(stops.count == 3 && stops[0] == accent)
            #expect(OKLab(stops[1]).strength > 0.02 && OKLab(stops[2]).strength > 0.02, "\(accent)")
            #expect(Self.bytes(stops[1]) != Self.bytes(stops[2]), "\(accent)")
        }
    }

    @Test("A gradient goes from the accent to the third colour")
    func gradient() {
        let stops: [RafuMascotDye.RGB] = [
            .init(0.89, 0.66, 0.34), .init(0.88, 0.56, 0.56), .init(0.84, 0.61, 0.90),
        ]
        let colors = RafuMascotDye.gradient(stops)
        #expect(colors.count == RafuMascotDye.steps + 1)
        for (place, stop) in [(0, 0), (RafuMascotDye.steps / 2, 1), (RafuMascotDye.steps, 2)] {
            for (got, want) in zip(Self.bytes(colors[place]), Self.bytes(stops[stop])) {
                #expect(abs(got - want) <= 1)
            }
        }
    }

    @Test("The plain yarn has no dye, and each look has a channel of its own")
    func looks() {
        let theme = RafuThemeCatalog.indigo
        #expect(RafuMascotDye(.theme, base: theme.palette.accent, theme: theme) == nil)
        #expect(Set(Self.evolved.compactMap(\.channel)) == [0, 1, 2])
        for look in Self.evolved {
            #expect(RafuMascotDye(look, base: theme.palette.accent, theme: theme) != nil)
        }
    }

    @Test("In a light theme the gradient begins with the yarn colour, lighter than the accent")
    func lightTheme() throws {
        let theme = RafuThemeCatalog.khadi
        let body = RafuMascotColors(theme: theme).body
        let dye = try #require(RafuMascotDye(.dipDyed, base: body, theme: theme))
        #expect(Self.bytes(dye.stops[0]) == Self.bytes(RafuMascotDye.rgb(body)))
        let accent = RafuMascotDye.rgb(theme.palette.accent)
        #expect(OKLab(dye.stops[0]).lightness > OKLab(accent).lightness + 0.03)
    }

    @Test("Each look has a picture of its own, and keeps the outline of the ball")
    func pictures() async throws {
        let rig = try YarnRig()
        let theme = RafuThemeCatalog.indigo
        for detail in [RafuMascotYarnDetail.fine, .small] {
            var seen: [YarnPixels] = []
            for look in RafuMascotYarnLook.allCases {
                let images = RafuMascotYarnPaint().images(rig.assets, theme, look: look)
                #expect(images.count == RafuMascotLayer.allCases.count)
                let drawn = try await rig.pixels(
                    rig.frame(RafuMascotPose(), size: 88, detail: detail, images: images))
                for other in seen {
                    #expect(drawn.difference(other) > 200, "\(look) \(detail)")
                    #expect(drawn.solid == other.solid, "\(look) \(detail)")
                }
                seen.append(drawn)
            }
            // The plain yarn is as it was.
            let plain = try await rig.pixels(
                rig.frame(RafuMascotPose(), size: 88, detail: detail))
            #expect(seen[0].difference(plain) == 0)
        }
    }

    @Test("The yarn, its eyes and its antenna keep a contrast of 3 with each look")
    func contrast() async throws {
        let rig = try YarnRig()
        for theme in NotchMascotSmallDrawingTests.themes {
            for look in Self.evolved {
                let board = try await rig.contrast(theme, board: true, look: look)
                #expect(
                    board.yarn >= 3 && board.eyes >= 3 && board.antenna >= 3,
                    "\(theme.name) \(look) \(board)")
                let strip = try await rig.contrast(theme, detail: .small, look: look)
                #expect(
                    strip.yarn >= 3 && strip.eyes >= 3 && strip.antenna >= 3,
                    "\(theme.name) \(look) \(strip)")
            }
        }
    }

    @Test("With no dye map the yarn has the colour of the theme")
    func missingMap() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-dye-" + UUID().uuidString)
        try FileManager.default.copyItem(
            at: URL(filePath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/Mascot/3D"), to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.removeItem(at: folder.appending(path: "dye-small.png"))
        let assets = try #require(RafuMascotYarnAssets.load(from: folder))
        let rig = try YarnRig()
        for detail in [RafuMascotYarnDetail.fine, .small] {
            func drawn(_ look: RafuMascotYarnLook) async throws -> YarnPixels {
                let images = RafuMascotYarnPaint().images(
                    assets, RafuThemeCatalog.indigo, look: look)
                #expect(images.count == RafuMascotLayer.allCases.count)
                return try await rig.pixels(
                    rig.frame(RafuMascotPose(), size: 88, detail: detail, images: images))
            }
            let plain = try await drawn(.theme)
            #expect(plain.solid > 1500)
            for look in Self.evolved {
                #expect(try await drawn(look).difference(plain) == 0, "\(look) \(detail)")
            }
        }
    }

    @Test("The stored words stay")
    func stored() {
        #expect(
            RafuMascotYarnLook.allCases.map(\.rawValue) == [
                "theme", "dipDyed", "spaceDyed", "threeYarns",
            ])
    }
}
