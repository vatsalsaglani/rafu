import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// One frame of the yarn mascot, drawn with an explicit pose. No task and no
/// timeline runs in it, so the picture is the same each time.
struct YarnFrame: View {
    let renderer: RafuMascotYarnRenderer
    let width: CGFloat
    /// The height of the drawing in Up next: `RafuMascotYarnView.headroom`
    /// above `size`. A test for cut-off parts needs the same room.
    static let room: CGFloat = 1.45

    var body: some View {
        Canvas { context, canvas in
            renderer.draw(in: &context, canvas: canvas)
        }
        .frame(width: width, height: renderer.size * Self.room)
    }
}

/// `RAFU_YARN_LOOK=<raw value>` draws the picture sheets with that yarn. Without
/// it they have plain yarn.
nonisolated let pictureYarnLook =
    ProcessInfo.processInfo.environment["RAFU_YARN_LOOK"]
    .flatMap(RafuMascotYarnLook.init(rawValue:)) ?? .theme

/// Draws views in a window that never shows (`offscreen-view-pictures.md`).
@MainActor
final class YarnRig {
    /// The width of Up next's empty state in the notch panel (440 - 2 x 16)
    /// and in the menu bar card (380 - 2 x 16).
    static let notchWidth: CGFloat = 408
    static let menuWidth: CGFloat = 348
    static let size: CGFloat = 88

    let assets: RafuMascotYarnAssets
    /// The yarn of `images(_:)`. Set it before the first picture.
    var look = RafuMascotYarnLook.theme
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private let window: NSWindow
    private var paint: [String: [RafuMascotLayer: Image]] = [:]

    init() throws {
        assets = try #require(RafuMascotYarnAssets.shared)
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hosting
    }

    func images(_ theme: RafuTheme) -> [RafuMascotLayer: Image] {
        if let done = paint[theme.name] { return done }
        let colors = RafuMascotColors(theme: theme)
        let done = assets.painted(
            RafuMascotTints(colors, dye: RafuMascotDye(look, base: colors.body, theme: theme)))
        paint[theme.name] = done
        return done
    }

    func frame(
        _ pose: RafuMascotPose, _ mood: RafuMascotMood = .idle,
        theme: RafuTheme = RafuThemeCatalog.indigo, size: CGFloat = size, width: CGFloat? = nil,
        without: Set<RafuMascotLayer> = [], detail: RafuMascotYarnDetail = .fine,
        images: [RafuMascotLayer: Image]? = nil
    ) -> YarnFrame {
        YarnFrame(
            renderer: RafuMascotYarnRenderer(
                pose: pose, mood: mood, layout: assets.layout,
                images: (images ?? self.images(theme)).filter { !without.contains($0.key) },
                size: size, detail: detail),
            width: width ?? size * 1.7)
    }

    /// The view at its own size, or at `size`. `turns` gives its tasks time.
    func picture(_ view: some View, pixels: Int = 1, turns: Int = 0) async throws
        -> NSBitmapImageRep
    {
        hosting.rootView = AnyView(view.fixedSize())
        hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
        window.setContentSize(hosting.frame.size)
        hosting.layoutSubtreeIfNeeded()
        await PreviewRig.settle(hosting, turns)
        return try autoreleasepool { try #require(PreviewRig.draw(hosting, pixels: pixels)) }
    }

    func pixels(_ frame: YarnFrame) async throws -> YarnPixels {
        YarnPixels(try await picture(frame))
    }

    /// WCAG contrast at rest: the yarn, its darkest twentieth and the antenna
    /// on the black panel, or on a board, and the eyes on the yarn.
    struct Contrast {
        let yarn: Double
        let edge: Double
        let eyes: Double
        let antenna: Double

        var text: String {
            String(
                format: "yarn %.2f edge %.2f\neyes %.2f ant. %.2f", yarn, edge, eyes, antenna)
        }
    }

    /// With `board`, the small ball in the colours that it has there. The edge is
    /// then the lightest twentieth on a light board.
    func contrast(
        _ theme: RafuTheme, board: Bool = false, corrected: Bool = true,
        detail: RafuMascotYarnDetail? = nil, look: RafuMascotYarnLook = .theme
    ) async throws -> Contrast {
        let surface = board && corrected ? RafuMascotSurface.board(theme) : .notch
        let colors = RafuMascotColors(theme: theme)
        let images = assets.painted(
            RafuMascotTints(
                colors, on: surface,
                dye: RafuMascotDye(look, base: colors.body, theme: theme, on: surface)))
        let detail = detail ?? (board ? .small : .fine)
        let behind =
            board
            ? RafuMascotLight.luminance(
                theme.palette.editorBackground.resolve(in: EnvironmentValues())) : 0
        let isLight = behind > 0.4
        func only(_ layers: Set<RafuMascotLayer>) async throws -> [Double] {
            try await pixels(
                frame(
                    RafuMascotPose(), .idle, theme: theme, size: 256,
                    without: Set(RafuMascotLayer.allCases).subtracting(layers), detail: detail,
                    images: images)
            ).luminances
        }
        func ratio(_ a: Double, _ b: Double) -> Double {
            (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        let yarn = try await only([detail.ball, .shade])
        let ink = try await only([.eyeIdle])
        let thread = try await only([.antenna])
        let middle = yarn[yarn.count / 2]
        return Contrast(
            yarn: ratio(middle, behind),
            edge: ratio(yarn[isLight ? yarn.count * 19 / 20 : yarn.count / 20], behind),
            eyes: ratio(middle, ink[ink.count / 2]),
            antenna: ratio(thread[thread.count / 2], behind))
    }
}

/// The bytes of a picture: red, green, blue, alpha, multiplied by alpha.
struct YarnPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]
    private let row: Int

    init(_ bitmap: NSBitmapImageRep) {
        width = bitmap.pixelsWide
        height = bitmap.pixelsHigh
        row = bitmap.bytesPerRow
        bytes =
            bitmap.bitmapData.map {
                Array(UnsafeBufferPointer(start: $0, count: bitmap.bytesPerRow * bitmap.pixelsHigh))
            } ?? []
    }

    func pixel(_ x: Int, _ y: Int) -> ArraySlice<UInt8> {
        let start = y * row + x * 4
        return bytes[start..<(start + 4)]
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[y * row + x * 4 + 3] }

    /// Pixels with no transparency.
    var solid: Int {
        var found = 0
        for y in 0..<height { for x in 0..<width where alpha(x, y) == 255 { found += 1 } }
        return found
    }

    /// The first row that the drawing touches.
    var firstRow: Int? {
        (0..<height).first { y in (0..<width).contains { alpha($0, y) > 40 } }
    }

    /// The last column that the drawing touches.
    var lastColumn: Int? {
        (0..<width).last { x in (0..<height).contains { alpha(x, $0) > 2 } }
    }

    /// Pixels that differ by more than a rounding error.
    func difference(_ other: YarnPixels) -> Int {
        guard width == other.width, height == other.height else { return .max }
        var found = 0
        for y in 0..<height {
            for x in 0..<width {
                let start = y * row + x * 4
                let other = other.bytes[(y * other.row + x * 4)...]
                var changed = false
                for channel in 0..<4 {
                    let gap = Int(bytes[start + channel]) - Int(other[other.startIndex + channel])
                    if abs(gap) > 6 { changed = true }
                }
                if changed { found += 1 }
            }
        }
        return found
    }

    /// The last column where one of the two has something and the other has less.
    func lastChangedColumn(_ other: YarnPixels) -> Int? {
        (0..<width).last { x in
            (0..<height).contains { abs(Int(alpha(x, $0)) - Int(other.alpha(x, $0))) > 6 }
        }
    }

    /// Pixels that show here and not in `other`.
    func pixels(outside other: YarnPixels) -> Int {
        var found = 0
        for y in 0..<height {
            for x in 0..<width where alpha(x, y) > 60 && other.alpha(x, y) < 20 { found += 1 }
        }
        return found
    }

    /// The sides of the picture that the drawing touches.
    var cutSides: Set<String> {
        var sides: Set<String> = []
        for x in 0..<width {
            if alpha(x, 0) > 2 { sides.insert("top") }
            if alpha(x, height - 1) > 2 { sides.insert("bottom") }
        }
        for y in 0..<height {
            if alpha(0, y) > 2 { sides.insert("left") }
            if alpha(width - 1, y) > 2 { sides.insert("right") }
        }
        return sides
    }

    /// The relative luminance (WCAG) of each pixel with no transparency.
    var luminances: [Double] {
        func linear(_ byte: UInt8) -> Double {
            let value = Double(byte) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        var found: [Double] = []
        for y in 0..<height {
            for x in 0..<width where alpha(x, y) == 255 {
                let color = Array(pixel(x, y))
                found.append(
                    0.2126 * linear(color[0]) + 0.7152 * linear(color[1])
                        + 0.0722 * linear(color[2]))
            }
        }
        return found.sorted()
    }
}

extension RafuMascotMove {
    /// The face that the app shows with a move.
    fileprivate var mood: RafuMascotMood {
        switch self {
        case .walk, .work: .working
        case .needsYou: .needsYou
        case .replyReady: .replyReady
        default: .idle
        }
    }

    /// Five moments, in seconds, that show what a move does.
    fileprivate var moments: [Double] {
        switch self {
        case .idle: [0, 1.25, 2.4, 4.4, 8.9]
        case .walk: [0.2, 1.2, 2.2, 4, 6.8]
        case .work: [0, 0.4, 0.8, 2.8, 5]
        case .jump: [0.26, 0.45, 0.65, 0.98, 1.2]
        case .duck: [0.12, 0.5, 0.8, 1.5, 2]
        case .roll: [0.24, 1.1, 1.9, 2.4, 3.6]
        case .shake: [0.1, 0.35, 0.42, 0.65, 1.15]
        case .nap: [0, 1, 2, 3.2, 4.3]
        case .needsYou: [0.1, 0.32, 0.52, 0.95, 1.3]
        case .replyReady: [0.15, 0.43, 0.7, 1, 2.6]
        }
    }
}

@Suite("The yarn mascot, drawn", .serialized)
@MainActor
struct NotchMascotYarnDrawingTests {
    @Test("Each move changes the picture from one moment to the next")
    func movesChangePixels() async throws {
        let rig = try YarnRig()
        for move in RafuMascotMove.allCases {
            var last: YarnPixels?
            for time in move.moments {
                let now = try await rig.pixels(
                    rig.frame(
                        rig.assets.moves.pose(move, at: time), move.mood, width: YarnRig.notchWidth)
                )
                #expect(now.solid > 1500, "\(move) \(time)")
                if let last { #expect(now.difference(last) > 40, "\(move) \(time)") }
                last = now
            }
        }
    }

    /// The sides that a move touches, at three widths. It walks through the
    /// move and not only its extremes: a squashed ball is wider than one that
    /// stands still.
    private func cuts(_ rig: YarnRig, _ move: RafuMascotMove, _ times: StrideTo<Double>)
        async throws -> [String]
    {
        var found: [String] = []
        for width in [240, YarnRig.menuWidth, YarnRig.notchWidth] {
            for time in times {
                let drawn = try await rig.pixels(
                    rig.frame(rig.assets.moves.pose(move, at: time), move.mood, width: width))
                if !drawn.cutSides.isEmpty {
                    found.append(
                        String(format: "%.1f s at %.0f pt: ", time, width)
                            + drawn.cutSides.sorted().joined(separator: " "))
                }
            }
        }
        return found
    }

    @Test("No part is cut off, at the widths of the notch panel, the menu bar card and less")
    func nothingIsCutOff() async throws {
        let rig = try YarnRig()
        #expect(try await cuts(rig, .jump, stride(from: 0.3, to: 1.4, by: 0.1)) == [])
        #expect(try await cuts(rig, .replyReady, stride(from: 0.2, to: 1.2, by: 0.1)) == [])
        #expect(try await cuts(rig, .needsYou, stride(from: 0.2, to: 1.4, by: 0.1)) == [])
        #expect(try await cuts(rig, .walk, stride(from: 1.7, to: 5.9, by: 0.35)) == [])
    }

    @Test("The roll is not cut off at the side of the panel")
    func rollIsNotCutOff() async throws {
        let rig = try YarnRig()
        #expect(try await cuts(rig, .roll, stride(from: 1.5, to: 3.1, by: 0.1)) == [])
    }

    @Test("The loose yarn ends below the near foot, or below the ball while it rolls")
    func looseYarnEnd() async throws {
        let rig = try YarnRig()
        let size: CGFloat = 176
        let scale = size / RafuMascotGeometry.designSize
        let width: CGFloat = 860
        for time in stride(from: 0.6, to: 4.15, by: 1.0 / 15) {
            let pose = rig.assets.moves.pose(.roll, at: time)
            func drawn(_ without: Set<RafuMascotLayer>) async throws -> YarnPixels {
                try await rig.pixels(rig.frame(pose, size: size, width: width, without: without))
            }
            let all = try await drawn([])
            let ball = Double(width / 2) + pose[.x] * scale
            // The middle of the near foot, or of the ball.
            let foot = try #require(rig.assets.layout.box(.foot))
            let body = pose[.feet] < 0.5 ? 0 : foot.center.x * scale
            // A short piece is all below the ball.
            guard pose[.tail] > 0.2 else { continue }
            let last = try #require(all.lastChangedColumn(try await drawn([.tail])), "\(time)")
            #expect(Double(last) <= ball + body, "\(time): \(last), ball \(ball)")
            // And it goes as far as the part that hides its end.
            let near = ball - 90 * scale
            #expect(Double(last) >= near, "\(time): \(last), ball \(ball)")
        }
    }

    @Test("A cheek and an eye stay on the ball when the body turns")
    func faceStaysOnTheBall() async throws {
        let rig = try YarnRig()
        for (move, times) in [
            (RafuMascotMove.walk, stride(from: 0, to: 8.4, by: 0.1)),
            (.shake, stride(from: 0, to: 1.7, by: 1.0 / 30)),
        ] {
            for time in times {
                let pose = rig.assets.moves.pose(move, at: time)
                let all = try await rig.pixels(rig.frame(pose, move.mood, size: 256))
                let bare = try await rig.pixels(
                    rig.frame(
                        pose, move.mood, size: 256,
                        without: [.blushLeft, .blushRight, .eyeWorking, .eyeIdle, .eyesAsleep]))
                #expect(all.pixels(outside: bare) == 0, "\(move) \(time)")
            }
        }
        // At rest both cheeks show in full.
        for x in [-103.0, 103] {
            let place = try #require(
                RafuMascotYarnGeometry.place(x: x, y: 67, radius: 160, turn: 0))
            #expect(RafuMascotYarnGeometry.cheekOpacity(facing: place.facing) == 1)
        }
    }

    @Test("The eyes and the shaded side have a contrast of 3 or more in each theme")
    func contrastInEachTheme() async throws {
        let rig = try YarnRig()
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let contrast = try await rig.contrast(theme)
            #expect(contrast.eyes >= 3.05 && contrast.edge >= 3.02, "\(theme.name) \(contrast)")
        }
    }

    @Test("Each layer of Resources/Mascot/3D shows in a picture")
    func everyLayerShows() async throws {
        let rig = try YarnRig()
        var asleep = RafuMascotPose()
        asleep[.blink] = 0
        var rolled = RafuMascotPose()
        rolled[.x] = 900
        rolled[.tail] = 1
        var unseen = Set(RafuMascotLayer.allCases)
        for (pose, mood, detail) in RafuMascotMood.allCases.map({
            (RafuMascotPose(), $0, RafuMascotYarnDetail.fine)
        })
            + [
                (asleep, .idle, .fine), (rolled, .idle, .fine), (asleep, .idle, .small),
                (RafuMascotPose(), .working, .small), (RafuMascotPose(), .needsYou, .small),
            ]
        {
            let all = try await rig.pixels(
                rig.frame(pose, mood, width: YarnRig.notchWidth, detail: detail))
            for layer in unseen {
                let less = try await rig.pixels(
                    rig.frame(
                        pose, mood, width: YarnRig.notchWidth, without: [layer], detail: detail))
                if all.difference(less) > 3 { unseen.remove(layer) }
            }
        }
        #expect(unseen.isEmpty)
    }
}

/// Off in a normal run. `RAFU_YARN_PICS=<folder>` writes the labelled sheets
/// of `docs/plans/look-and-feel/comparisons/yarn-mascot-*.png` and prints the
/// measurements. The panel is black in each theme, and so are the sheets.
@Suite("Pictures of the yarn mascot", .serialized)
@MainActor
struct NotchMascotYarnPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_YARN_PICS"]

    private struct Labelled<Content: View>: View {
        let text: String
        var outlined = false
        @ViewBuilder let content: Content

        var body: some View {
            VStack(spacing: 4) {
                content.border(Color.white.opacity(outlined ? 0.35 : 0.1), width: 0.5)
                Text(text).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private struct Sheet<Content: View>: View {
        let title: String
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                content
            }
            .padding(18)
            .background(Color.black)
        }
    }

    private func save(_ rig: YarnRig, _ name: String, _ view: some View, turns: Int = 0)
        async throws
    {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try await rig.picture(
            view.environment(\.colorScheme, .dark), pixels: 2, turns: turns)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(data.count < 1_500_000, "\(name)")
        try data.write(to: folder.appending(path: "yarn-mascot-\(name).png"))
    }

    private static func seconds(_ time: Double) -> String { String(format: "%.2f s", time) }

    @Test("Each move at five moments", .enabled(if: folder != nil))
    func moves() async throws {
        let rig = try YarnRig()
        let names = RafuMascotMove.allCases.filter { $0 != .walk && $0 != .roll }
        try await save(
            rig, "moves",
            Sheet(title: "Yarn mascot: moves at five moments · Indigo · 88 pt, as in Up next") {
                Grid(horizontalSpacing: 10, verticalSpacing: 12) {
                    ForEach(names, id: \.self) { move in
                        GridRow {
                            Text(move.rawValue).font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white).frame(width: 80, alignment: .leading)
                            ForEach(move.moments, id: \.self) { time in
                                Labelled(text: Self.seconds(time)) {
                                    rig.frame(rig.assets.moves.pose(move, at: time), move.mood)
                                }
                            }
                        }
                    }
                }
            })
    }

    @Test("The walk and the roll at eight moments", .enabled(if: folder != nil))
    func travel() async throws {
        let rig = try YarnRig()
        for (move, times) in [
            (RafuMascotMove.walk, [0.2, 1.0, 1.95, 2.2, 3.2, 4.8, 5.6, 7]),
            (.roll, [0.24, 0.8, 1.1, 1.4, 1.95, 2.4, 3.4, 4.45]),
        ] {
            try await save(
                rig, move.rawValue,
                Sheet(
                    title:
                        "Yarn mascot: \(move.rawValue) · Indigo · 88 pt in the notch panel (408 pt)"
                ) {
                    LazyVGrid(
                        columns: [
                            GridItem(.fixed(YarnRig.notchWidth)),
                            GridItem(.fixed(YarnRig.notchWidth)),
                        ], spacing: 12
                    ) {
                        ForEach(times, id: \.self) { time in
                            Labelled(text: Self.seconds(time)) {
                                rig.frame(
                                    rig.assets.moves.pose(move, at: time), move.mood,
                                    width: YarnRig.notchWidth)
                            }
                        }
                    }
                    .frame(width: YarnRig.notchWidth * 2 + 8)
                })
        }
    }

    @Test("The four moods at rest", .enabled(if: folder != nil))
    func moods() async throws {
        let rig = try YarnRig()
        try await save(
            rig, "moods",
            Sheet(title: "Yarn mascot: the moods at rest · Indigo") {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(RafuMascotMood.allCases, id: \.self) { mood in
                        VStack(spacing: 10) {
                            Labelled(text: "\(mood) · 256 pt, to look closely") {
                                rig.frame(RafuMascotPose(), mood, size: 256, width: 300)
                            }
                            Labelled(text: "88 pt") { rig.frame(RafuMascotPose(), mood) }
                        }
                    }
                }
            })
    }

    @Test("The pose at rest for Reduce Motion", .enabled(if: folder != nil))
    func reduceMotion() async throws {
        let rig = try YarnRig()
        try await save(
            rig, "reduce-motion",
            Sheet(title: "Yarn mascot: Reduce Motion, Calm and Off show the pose at rest") {
                Grid(horizontalSpacing: 10, verticalSpacing: 12) {
                    ForEach([RafuThemeCatalog.indigo, RafuThemeCatalog.khadi], id: \.name) {
                        theme in
                        GridRow {
                            ForEach(RafuMascotMood.allCases, id: \.self) { mood in
                                Labelled(text: "\(theme.name) · \(mood)") {
                                    rig.frame(RafuMascotPose(), mood, theme: theme)
                                }
                            }
                        }
                    }
                }
            })
    }

    @Test("All ten themes, with the contrast of each", .enabled(if: folder != nil))
    func themes() async throws {
        let rig = try YarnRig()
        var rows: [(theme: RafuTheme, text: String)] = []
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let text = try await rig.contrast(theme).text
            print("YARN contrast \(theme.name): \(text.replacing("\n", with: ", "))")
            rows.append((theme, text))
        }
        try await save(
            rig, "themes",
            Sheet(
                title:
                    "Yarn mascot: ten themes, needs you, at rest. Contrast (WCAG): yarn, its dark edge and the antenna on black; eyes on the yarn"
            ) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(170)), count: 5), spacing: 14) {
                    ForEach(rows, id: \.theme.name) { row in
                        Labelled(text: row.theme.name + "\n" + row.text) {
                            rig.frame(RafuMascotPose(), .needsYou, theme: row.theme)
                        }
                        .multilineTextAlignment(.center)
                    }
                }
                .frame(width: 900)
            })
    }

    @Test("The end of the roll and of the walk in narrow panels", .enabled(if: folder != nil))
    func widths() async throws {
        let rig = try YarnRig()
        try await save(
            rig, "widths",
            Sheet(title: "Yarn mascot: the furthest point of the roll and the walk, in panels") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach([CGFloat(240), 320, 400], id: \.self) { width in
                        HStack(spacing: 16) {
                            ForEach([(RafuMascotMove.roll, 2.4), (.walk, 1.95)], id: \.0) {
                                move, time in
                                Labelled(
                                    text:
                                        "\(move.rawValue) \(Self.seconds(time)) · \(Int(width)) pt",
                                    outlined: true
                                ) {
                                    rig.frame(
                                        rig.assets.moves.pose(move, at: time), move.mood,
                                        width: width)
                                }
                            }
                        }
                    }
                }
            })
    }

    @Test("Beside the 2D mascot", .enabled(if: folder != nil))
    func besideTheVectorArtwork() async throws {
        let rig = try YarnRig()
        try await save(
            rig, "beside-2d",
            Sheet(title: "Left: yarn · Right: 2D mascot") {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach([RafuThemeCatalog.indigo, RafuThemeCatalog.khadi], id: \.name) {
                        theme in
                        ForEach([CGFloat(88), 44, 22], id: \.self) { size in
                            HStack(alignment: .bottom, spacing: 8) {
                                Text("\(theme.name)\n\(Int(size)) pt")
                                    .font(.system(size: 11)).foregroundStyle(.white)
                                    .frame(width: 60, alignment: .leading)
                                ForEach(RafuMascotMood.allCases, id: \.self) { mood in
                                    Labelled(text: "\(mood)") {
                                        HStack(alignment: .bottom, spacing: 0) {
                                            rig.frame(
                                                RafuMascotPose(), mood, theme: theme, size: size,
                                                width: size * 1.1)
                                            RafuMascotArtwork(
                                                mood: mood, colors: RafuMascotColors(theme: theme),
                                                size: size)
                                        }
                                        .frame(width: 200)
                                    }
                                }
                            }
                        }
                    }
                }
            })
    }

    @Test("The real Up next view", .enabled(if: folder != nil))
    func upNext() async throws {
        let rig = try YarnRig()
        let suite = TestDefaultsSuite.name("dev.rafu.tests.yarn-pictures")
        defer { TestDefaultsSuite.remove(suite) }
        let model = NotchCompanionModel()
        model.displayPreferences = NotchDisplayPreferenceStore(suiteName: suite)
        model.select(.upNext, host: .menuBar)
        try await save(
            rig, "up-next",
            HStack(spacing: 16) {
                ForEach([RafuThemeCatalog.indigo, RafuThemeCatalog.khadi], id: \.name) { theme in
                    CompanionSectionHost(model: model, host: .menuBar)
                        .frame(width: 380, height: 460)
                        .border(Color.white.opacity(0.2), width: 0.5)
                        .environment(\.rafuMotionAllowed, false)
                        .environment(\.rafuMascotYarnLook, pictureYarnLook)
                        .rafuTheme(theme)
                }
            }
            .padding(12).background(Color.black), turns: 20)
    }

    // MARK: Measurements. No assertion: a loaded machine is not a defect.

    @Test("Measure the drawing, the tint and the writes", .enabled(if: folder != nil))
    func measure() async throws {
        let clock = ContinuousClock()
        func milliseconds(_ work: () async throws -> Void) async rethrows -> Double {
            let start = clock.now
            try await work()
            return (clock.now - start) / .milliseconds(1)
        }
        func text(_ value: Double) -> String { String(format: "%.3f", value) }

        let folder = URL(filePath: FileManager.default.currentDirectoryPath)
            .appending(path: "Resources/Mascot/3D")
        let read = try await milliseconds {
            _ = try JSONDecoder().decode(
                RafuMascotLayout.self,
                from: Data(contentsOf: folder.appending(path: "layers.json")))
            _ = try JSONDecoder().decode(
                RafuMascotMoveTable.self,
                from: Data(contentsOf: folder.appending(path: "moves.json")))
            for layer in RafuMascotLayer.allCases {
                let data = try Data(contentsOf: folder.appending(path: layer.rawValue + ".png"))
                _ = try #require(NSBitmapImageRep(data: data)?.cgImage)
            }
        }
        print("YARN read and decode, one time: \(text(read)) ms")

        let rig = try YarnRig()
        let colors = RafuMascotColors(theme: RafuThemeCatalog.indigo)
        for run in 1...3 {
            let tint = await milliseconds { _ = rig.assets.painted(RafuMascotTints(colors)) }
            print("YARN tint of all layers, run \(run): \(text(tint)) ms")
        }

        // 300 poses of the idle routine and the walk, at 2 pixels a point.
        let acts =
            RafuMascotRoutine.idle.map { ($0, RafuMascotMood.idle) }
            + [(RafuMascotRoutine.act(0, mood: .working), .working)]
        let total = acts.reduce(0) { $0 + $1.0.seconds }
        let poses = (0..<300).map { index -> (RafuMascotPose, RafuMascotMood) in
            var time = total * Double(index) / 300
            for (act, mood) in acts {
                if time < act.seconds { return (rig.assets.moves.pose(act.move, at: time), mood) }
                time -= act.seconds
            }
            return (RafuMascotPose(), .idle)
        }
        _ = try await rig.picture(rig.frame(poses[0].0, width: YarnRig.notchWidth), pixels: 2)
        var times: [Double] = []
        for (pose, mood) in poses {
            times.append(
                try await milliseconds {
                    _ = try await rig.picture(
                        rig.frame(pose, mood, width: YarnRig.notchWidth), pixels: 2)
                })
        }
        var empty: [Double] = []
        for _ in poses {
            empty.append(
                try await milliseconds {
                    _ = try await rig.picture(
                        rig.frame(
                            RafuMascotPose(), width: YarnRig.notchWidth,
                            without: Set(RafuMascotLayer.allCases)), pixels: 2)
                })
        }
        times.sort()
        empty.sort()
        print(
            "YARN one frame, processor drawing, 300 poses: "
                + "median \(text(times[150])) ms, p95 \(text(times[285])) ms, "
                + "worst \(text(times[299])) ms; "
                + "an empty canvas in the same rig: median \(text(empty[150])) ms")

        // The room that the roll needs beside its centre, in design points
        // (`RafuMascotYarnGeometry.edgeInset`), on a panel that is wide enough.
        var room = 0.0
        for time in stride(from: 1.5, to: 3.1, by: 1.0 / 30) {
            let pose = rig.assets.moves.pose(.roll, at: time)
            let drawn = try await rig.pixels(rig.frame(pose, width: 520))
            let right = Double((drawn.lastColumn ?? 0) + 1 - drawn.width / 2)
            room = max(room, right * RafuMascotGeometry.designSize / YarnRig.size - pose[.x])
        }
        print("YARN room beside the centre in a roll: \(text(room)) design points")

        // Parts of the face that stand out of the ball when the body turns.
        for time in [1.0, 3.2] {
            let pose = rig.assets.moves.pose(.walk, at: time)
            let all = try await rig.pixels(rig.frame(pose, .working, size: 256))
            let bare = try await rig.pixels(
                rig.frame(
                    pose, .working, size: 256, without: [.blushLeft, .blushRight, .eyeWorking]))
            let out = all.pixels(outside: bare)
            print("YARN face outside the ball, walk \(time) s at 256 pt: \(out) pixels")
        }
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            func hex(_ color: Color.Resolved) -> String {
                [color.red, color.green, color.blue]
                    .map { String(format: "%02X", Int((min($0, 1) * 255).rounded())) }.joined()
            }
            let colors = RafuMascotColors(theme: theme)
            let list = [colors.body, colors.thread, colors.rim, colors.blush]
                .map { hex($0.resolve(in: EnvironmentValues())) }.joined(separator: " ")
            print("YARN colours \(theme.name), body thread rim blush: \(list)")
        }

        // The writes: the table's limit, and what a sleep of the view's kind gives.
        var real: [Double: Double] = [:]
        for rate in Set(RafuMascotMove.allCases.map(\.framesPerSecond)).sorted() {
            let steps = Int(rate) * 2
            let spent = try await milliseconds {
                for _ in 0..<steps {
                    try await Task.sleep(for: .seconds(1 / rate), tolerance: .milliseconds(8))
                }
            }
            real[rate] = Double(steps) / spent * 1000
        }
        for move in RafuMascotMove.allCases {
            let rate = move.framesPerSecond
            print(
                "YARN writes a second, \(move.rawValue): \(rate), measured \(text(real[rate] ?? 0))"
            )
        }
        let writes = RafuMascotRoutine.idle.reduce(0) { $0 + $1.seconds * $1.move.framesPerSecond }
        let length = RafuMascotRoutine.idle.reduce(0) { $0 + $1.seconds }
        print("YARN idle routine: \(Int(writes)) writes in \(text(length)) s")
    }
}
