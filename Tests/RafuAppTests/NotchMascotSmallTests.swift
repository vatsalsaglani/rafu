import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// The small ball of yarn: the strip, the board and the pocket pictures.
@Suite("The small yarn mascot, drawn", .serialized)
@MainActor
struct NotchMascotSmallDrawingTests {
    @Test("The small ball has its own picture, and the fine one is as it was")
    func details() async throws {
        let rig = try YarnRig()
        func drawn(_ detail: RafuMascotYarnDetail, _ without: Set<RafuMascotLayer> = [])
            async throws -> YarnPixels
        {
            try await rig.pixels(
                rig.frame(RafuMascotPose(), size: 88, without: without, detail: detail))
        }
        let small = try await drawn(.small)
        let fine = try await drawn(.fine)
        #expect(small.difference(fine) > 200)
        #expect(small.difference(try await drawn(.small, [.ball])) == 0)
        #expect(small.difference(try await drawn(.small, [.ballSmall])) > 200)
        #expect(fine.difference(try await drawn(.fine, [.ballSmall])) == 0)
    }

    @Test("The small ball has mouths of its own, and Up next keeps the fine ones")
    func mouths() async throws {
        let rig = try YarnRig()
        for (mood, fine, small) in [
            (RafuMascotMood.idle, RafuMascotLayer.mouthIdle, RafuMascotLayer.mouthIdleSmall),
            (.working, .mouthWorking, .mouthWorkingSmall),
            (.needsYou, .mouthNeedsYou, .mouthNeedsYouSmall),
        ] {
            for (detail, used, unused) in [
                (RafuMascotYarnDetail.fine, fine, small), (.small, small, fine),
            ] {
                func drawn(_ without: Set<RafuMascotLayer>) async throws -> YarnPixels {
                    try await rig.pixels(
                        rig.frame(
                            RafuMascotPose(), mood, size: 88, without: without, detail: detail))
                }
                let all = try await drawn([])
                #expect(all.difference(try await drawn([used])) > 3, "\(mood) \(detail)")
                #expect(all.difference(try await drawn([unused])) == 0, "\(mood) \(detail)")
            }
        }
        #expect(RafuMascotYarnDetail.small.mouth(for: .replyReady) == .mouthReplyReady)
        #expect(RafuMascotYarnDetail.fine.mouth(for: .replyReady) == .mouthReplyReady)
    }

    @Test("In the strip no part goes more than 1.5 points above the mascot, or beside it")
    func hopFitsTheStrip() async throws {
        let rig = try YarnRig()
        // Ten times the size, to measure a tenth of a point.
        let size: CGFloat = 200
        let room = size * (YarnFrame.room - 1)
        var highest = 0.0
        for (move, mood) in [
            (RafuMascotMove.work, RafuMascotMood.working), (.needsYou, .needsYou),
            (.replyReady, .replyReady), (.idle, .idle),
        ] {
            let seconds = try #require(rig.assets.moves.track(move)).seconds
            for time in stride(from: 0, to: seconds, by: 1.0 / 15) {
                let pose = RafuMascotYarnGeometry.inStrip(rig.assets.moves.pose(move, at: time))
                let drawn = try await rig.pixels(
                    rig.frame(pose, mood, size: size, width: size, detail: .small))
                #expect(drawn.cutSides.isEmpty, "\(move) \(time)")
                let top = try #require(drawn.firstRow)
                highest = max(highest, Double(room) - Double(top))
            }
        }
        // The lowest menu bar is 24 points: 2 points above a mascot of 20.
        #expect(highest / 10 <= 1.5, "\(highest / 10) points")
        // And it still hops.
        #expect(highest / 10 > 0.4, "\(highest / 10) points")
    }

    @Test("The yarn, its eyes and its antenna have a contrast of 3 on each board and in the strip")
    func contrast() async throws {
        let rig = try YarnRig()
        for theme in Self.themes {
            let board = try await rig.contrast(theme, board: true)
            #expect(
                board.yarn >= 3 && board.eyes >= 3 && board.antenna >= 3, "\(theme.name) \(board)")
            let strip = try await rig.contrast(theme, detail: .small)
            #expect(
                strip.yarn >= 3 && strip.eyes >= 3 && strip.antenna >= 3, "\(theme.name) \(strip)")
        }
    }

    @Test("Each state of the board has a picture of its own, and asleep has shut eyes")
    func boardStates() async throws {
        let rig = try YarnRig()
        var seen: [YarnPixels] = []
        for mood in [CanvasMascotMood.working, .needsYou, .done, .asleep] {
            let drawn = try await Self.pixels(rig, CanvasMascotFigure(mood: mood))
            #expect(drawn.solid > 300 && drawn.cutSides.isEmpty, "\(mood)")
            for other in seen { #expect(drawn.difference(other) > 30, "\(mood)") }
            seen.append(drawn)
        }
        let nap = RafuMascotYarnFigure.pose(.nap, rig.assets.moves)
        let shut = RafuMascotYarnFigure.pose(.shutEyes, rig.assets.moves)
        for pose in [nap, shut] {
            #expect(
                RafuMascotYarnGeometry.eyesAreClosed(blink: pose[.blink], height: pose[.height]))
        }
        #expect(shut[.height] == 1 && shut[.antennaTilt] == 0)
    }

    @Test("Increase Contrast shows the vector artwork on the board")
    func vector() async throws {
        let rig = try YarnRig()
        let colors = RafuMascotColors(theme: RafuThemeCatalog.indigo)
        for mood in [CanvasMascotMood.working, .needsYou, .done, .asleep] {
            let contrast = try await Self.pixels(
                rig,
                CanvasMascotFigure(mood: mood)
                    .environment(\._colorSchemeContrast, .increased))
            let vector = try await Self.pixels(
                rig,
                RafuMascotArtwork(
                    mood: mood.pose, colors: colors, size: CanvasMascotMetrics.size,
                    outlined: true, blink: mood == .asleep ? 0.001 : 1
                )
                .overlay {
                    if mood == .asleep { CanvasMascotShutEyes(size: CanvasMascotMetrics.size) }
                })
            #expect(contrast.difference(vector) == 0, "\(mood)")
        }
    }

    /// `script/mascot/README.md`: a picture that is not there gives no part of a
    /// ball, so each place shows the vector artwork.
    @Test("A folder with no small ball gives no assets")
    func missingPicture() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-yarn-" + UUID().uuidString)
        try FileManager.default.copyItem(
            at: URL(filePath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/Mascot/3D"), to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(RafuMascotYarnAssets.load(from: folder) != nil)
        try FileManager.default.removeItem(at: folder.appending(path: "ball-small.png"))
        #expect(RafuMascotYarnAssets.load(from: folder) == nil)
    }

    static let themes = RafuThemeChoice.allCases.filter { $0 != .system }
        .map { RafuThemeCatalog.resolved(choice: $0, systemScheme: .dark) }

    private static func pixels(_ rig: YarnRig, _ view: some View) async throws -> YarnPixels {
        YarnPixels(try await rig.picture(view.padding(8).rafuTheme(RafuThemeCatalog.indigo)))
    }
}

/// Off in a normal run. `RAFU_YARN_PICS=<folder>` writes the sheets of
/// `docs/plans/look-and-feel/comparisons/yarn-*.png` for the small ball, and
/// prints the contrast. `RAFU_YARN_CANDIDATES=<folder>` has one copy of
/// `Resources/Mascot/3D` for each strand distance, with the distance as its name.
@Suite("Pictures of the small yarn mascot", .serialized)
@MainActor
struct NotchMascotSmallPictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_YARN_PICS"]
    private nonisolated static let candidates = ProcessInfo.processInfo
        .environment["RAFU_YARN_CANDIDATES"]
    private nonisolated static let names = ["indigo", "khadi"]

    private static func theme(_ name: String) -> RafuTheme {
        name == "khadi" ? RafuThemeCatalog.khadi : RafuThemeCatalog.indigo
    }

    /// A view at its real size, and enlarged with no smoothing.
    private struct Cell: View {
        let real: NSImage
        let times: CGFloat
        var text = ""

        var body: some View {
            VStack(spacing: 4) {
                Image(nsImage: real).interpolation(.none).resizable()
                    .frame(width: real.size.width * times, height: real.size.height * times)
                Image(nsImage: real)
                if !text.isEmpty { Label(text: text) }
            }
        }
    }

    private struct Label: View {
        let text: String
        var body: some View {
            Text(text).font(.system(size: 10, design: .monospaced)).fixedSize()
        }
    }

    private struct Sheet<Content: View>: View {
        let title: String
        var paper = Color.black
        var ink = Color.white
        @ViewBuilder let content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize()
                content
            }
            .foregroundStyle(ink)
            .padding(16)
            .background(paper)
        }
    }

    /// Two pixels for each point, as on the screens of a Mac.
    private func cell(
        _ rig: YarnRig, _ view: some View, theme: RafuTheme, times: CGFloat = 6, text: String = ""
    ) async throws -> Cell {
        let bitmap = try await rig.picture(
            view.environment(\.rafuMotionAllowed, false)
                .environment(\.rafuMascotYarnLook, pictureYarnLook)
                .rafuTheme(theme),
            pixels: 2)
        let image = NSImage(size: bitmap.size)
        image.addRepresentation(bitmap)
        return Cell(real: image, times: times, text: text)
    }

    private func save(_ rig: YarnRig, _ name: String, _ view: some View) async throws {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bitmap = try await rig.picture(view, pixels: 2)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(data.count < 1_500_000, "\(name)")
        try data.write(to: folder.appending(path: "yarn-\(name).png"))
    }

    @Test("Strand distances", .enabled(if: folder != nil && candidates != nil))
    func strands() async throws {
        let rig = try YarnRig()
        let theme = RafuThemeCatalog.indigo
        let tints = RafuMascotTints(RafuMascotColors(theme: theme))
        var rows: [(name: String, cells: [Cell])] = []
        func row(_ name: String, _ images: [RafuMascotLayer: Image], _ detail: RafuMascotYarnDetail)
            async throws
        {
            var cells: [Cell] = []
            for size in [CGFloat(18), 20, 28, 44] {
                for mood in [RafuMascotMood.idle, .needsYou] {
                    let frame = RafuMascotYarnRenderer(
                        pose: RafuMascotPose(), mood: mood, layout: rig.assets.layout,
                        images: images, size: size, detail: detail)
                    cells.append(
                        try await cell(
                            rig,
                            Canvas { context, canvas in frame.draw(in: &context, canvas: canvas) }
                                .frame(width: size, height: size), theme: theme,
                            times: size == 44 ? 4 : 6, text: "\(Int(size)) pt"))
                }
            }
            rows.append((name, cells))
        }
        try await row("9.4\nas in Up next", rig.images(theme), .fine)
        let folder = URL(filePath: try #require(Self.candidates))
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        where Double(name) != nil {
            let assets = try #require(RafuMascotYarnAssets.load(from: folder.appending(path: name)))
            try await row(name, assets.painted(tints), .small)
        }
        try await save(
            rig, "small-candidates",
            Sheet(
                title:
                    "Distance between two strands, in design points · Indigo · each size enlarged (6 times; 44 pt: 4 times) and real"
            ) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(rows, id: \.name) { row in
                        HStack(alignment: .bottom, spacing: 10) {
                            Label(text: row.name).frame(width: 90, alignment: .leading)
                            ForEach(row.cells.indices, id: \.self) { row.cells[$0] }
                        }
                    }
                }
            })
    }

    @Test("The strip: before and after", .enabled(if: folder != nil), arguments: names)
    func strip(_ name: String) async throws {
        let rig = try YarnRig()
        rig.look = pictureYarnLook
        let theme = Self.theme(name)
        let moods: [(String, RafuMascotState)] = RafuMascotMood.allCases.map {
            ("\($0)", RafuMascotState(mood: $0, label: "", replyID: nil))
        }
        var before: [Cell] = []
        var after: [Cell] = []
        for (text, state) in moods {
            before.append(
                try await cell(
                    rig,
                    RafuMascotArtwork(
                        mood: state.mood, colors: RafuMascotColors(theme: theme), size: 20),
                    theme: theme, text: text))
            after.append(
                try await cell(
                    rig,
                    RafuMascotYarnView(
                        state: state, size: 20,
                        strip: RafuMascotStrip(engaged: false, claimBounce: { _ in false })),
                    theme: theme, text: text))
        }
        // The lowest strip is 24 points. The white line is the edge of the screen.
        var moves: [(name: String, cells: [Cell])] = []
        for (move, mood, times) in [
            (RafuMascotMove.work, RafuMascotMood.working, [0, 0.35, 0.7, 1.05, 2.8]),
            (.needsYou, .needsYou, [0, 0.1, 0.32, 0.52, 0.95]),
            (.replyReady, .replyReady, [0, 0.15, 0.43, 0.7, 2.6]),
            (.idle, .idle, [0, 1.25, 2.4, 4.4, 8.9]),
        ] {
            var cells: [Cell] = []
            for time in times {
                let pose = RafuMascotYarnGeometry.inStrip(rig.assets.moves.pose(move, at: time))
                cells.append(
                    try await cell(
                        rig,
                        rig.frame(pose, mood, theme: theme, size: 20, width: 20, detail: .small)
                            .frame(width: 24, height: 24, alignment: .bottom).offset(y: -2)
                            .clipped()
                            .overlay(alignment: .top) { Color.white.frame(height: 0.5) },
                        theme: theme, times: 5, text: "\(time) s"))
            }
            moves.append((move.rawValue, cells))
        }
        try await save(
            rig, "strip-\(name)",
            Sheet(
                title: "Notch strip and Dynamic Island capsule · \(theme.name) · 20 pt, and 6 times"
            ) {
                HStack(alignment: .top, spacing: 40) {
                    ForEach([("Before: 2D", before), ("Now: yarn", after)], id: \.0) {
                        title, cells in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(text: title)
                            HStack(spacing: 12) { ForEach(cells.indices, id: \.self) { cells[$0] } }
                        }
                    }
                }
                Label(text: "The moves in a strip of 24 pt. White line: the edge of the screen")
                ForEach(moves, id: \.name) { move in
                    HStack(spacing: 12) {
                        Label(text: move.name).frame(width: 90, alignment: .leading)
                        ForEach(move.cells.indices, id: \.self) { move.cells[$0] }
                    }
                }
            })
    }

    @Test(
        "The board: before, thick strands and thin strands", .enabled(if: folder != nil),
        arguments: names)
    func board(_ name: String) async throws {
        let rig = try YarnRig()
        let theme = Self.theme(name)
        let paper = theme.palette.editorBackground
        let states = [CanvasMascotMood.working, .needsYou, .done, .asleep]
        var rows: [(name: String, cells: [Cell])] = []
        for zoom in [0.5, 1, 2] {
            let size = CanvasMascotMetrics.size * CanvasMascotMetrics.scale(zoom: zoom) * zoom
            for (text, kind) in [("before: 2D", 0), ("thick strands", 1), ("thin strands", 2)] {
                var cells: [Cell] = []
                for state in states {
                    let figure = Group {
                        if kind == 0 {
                            RafuMascotArtwork(
                                mood: state.pose, colors: RafuMascotColors(theme: theme),
                                size: size, blink: state == .asleep ? 0.001 : 1
                            )
                            .overlay {
                                if state == .asleep { CanvasMascotShutEyes(size: size) }
                            }
                        } else {
                            CanvasMascotFigure(
                                mood: state, size: size, detail: kind == 1 ? .small : .fine)
                        }
                    }
                    cells.append(
                        try await cell(
                            rig, figure.padding(2).background(paper), theme: theme,
                            times: zoom == 0.5 ? 4 : zoom == 1 ? 3 : 1.5, text: state.word))
                }
                rows.append(("zoom \(zoom)\n\(text)", cells))
            }
        }
        try await save(
            rig, "board-states-\(name)",
            Sheet(
                title:
                    "Mascot of the board · \(theme.name) · enlarged with no smoothing, and real size",
                paper: paper, ink: theme.palette.textPrimary
            ) {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                    ForEach([0, 3, 6], id: \.self) { start in
                        GridRow {
                            ForEach(rows[start..<(start + 3)], id: \.name) { row in
                                HStack(spacing: 8) {
                                    Label(text: row.name).frame(width: 100, alignment: .leading)
                                    ForEach(row.cells.indices, id: \.self) { row.cells[$0] }
                                }
                            }
                        }
                    }
                }
            })
    }

    @Test("The pocket: before and after", .enabled(if: folder != nil), arguments: names)
    func pocket(_ name: String) async throws {
        let rig = try YarnRig()
        let theme = Self.theme(name)
        let paper = theme.palette.editorBackground
        var cells: [Cell] = []
        for papers in [CanvasPocketArt.Papers.terminal, .board] {
            for contrast in [ColorSchemeContrast.increased, .standard] {
                let size =
                    papers == .terminal
                    ? CGSize(width: 118, height: 88) : .init(width: 240, height: 180)
                cells.append(
                    try await cell(
                        rig,
                        CanvasPocketArt(theme: theme, papers: papers)
                            .frame(width: size.width, height: size.height).background(paper)
                            .environment(\._colorSchemeContrast, contrast), theme: theme,
                        times: papers == .terminal ? 3 : 1.5,
                        text: (papers == .terminal ? "stopped card" : "empty Ensemble")
                            + (contrast == .increased ? ", 2D (Increase Contrast)" : ", now")))
            }
        }
        try await save(
            rig, "pocket-\(name)",
            Sheet(
                title: "Pocket pictures · \(theme.name) · enlarged, and real size", paper: paper,
                ink: theme.palette.textPrimary
            ) {
                HStack(spacing: 16) { ForEach(cells.indices, id: \.self) { cells[$0] } }
            })
    }

    @Test("The contrast on each board, for the reports", .enabled(if: folder != nil))
    func contrast() async throws {
        let rig = try YarnRig()
        for theme in NotchMascotSmallDrawingTests.themes {
            for (name, value) in [
                (
                    "board, notch colours",
                    try await rig.contrast(theme, board: true, corrected: false)
                ),
                ("board", try await rig.contrast(theme, board: true)),
                ("strip", try await rig.contrast(theme, detail: .small)),
            ] {
                print("YARN \(theme.name), \(name): \(value.text.replacing("\n", with: " "))")
            }
        }
    }
}
