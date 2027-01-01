import AppKit
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

/// `Resources/Mascot/Stills`: the ball of yarn for the Live Activity. The widget
/// extension has no renderer, so the app's renderer draws the files here:
///
///     RAFU_YARN_STILLS="$PWD/Resources/Mascot/Stills" \
///       ./script/test.sh --filter LiveActivityYarnStillTests
///
/// A normal run writes nothing and compares the files with the renderer.
@Suite("Live Activity: the pictures of the yarn mascot", .serialized)
@MainActor
struct LiveActivityYarnStillTests {
    private nonisolated static let output = ProcessInfo.processInfo.environment["RAFU_YARN_STILLS"]
    private nonisolated static let pictures = ProcessInfo.processInfo.environment["RAFU_YARN_PICS"]

    private static let faces: [(mood: RafuMascotMood, file: String)] = [
        (.idle, RafuActivityArt.mascotIdle), (.working, RafuActivityArt.mascotWorking),
        (.needsYou, RafuActivityArt.mascotNeedsYou),
        (.replyReady, RafuActivityArt.mascotReplyReady),
    ]

    private static let mascot = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Resources/Mascot")

    private static func url(_ file: String, in folder: URL) throws -> URL {
        folder.appending(path: try #require(RafuActivityArt.yarnFile(forMascot: file)) + ".png")
    }

    private func still(_ mood: RafuMascotMood) async throws -> NSBitmapImageRep {
        // Indigo is a dark theme, so these are the colours of the notch.
        let bitmap = try await YarnRig().picture(
            RafuMascotYarnFigure(mood: mood, size: CGFloat(RafuActivityArt.pixelSize) / 2)
                .rafuTheme(RafuThemeCatalog.indigo)
                // The Live Activity has plain yarn, whatever the setting is.
                .environment(\.rafuMascotYarnLook, .theme), pixels: 2)
        // One pixel is one point in the file, as in the pictures from the SVG art.
        bitmap.size = NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        return bitmap
    }

    @Test("Write the files", .enabled(if: output != nil))
    func write() async throws {
        let folder = URL(filePath: try #require(Self.output))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for face in Self.faces {
            let bitmap = try await still(face.mood)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: Self.url(face.file, in: folder))
        }
    }

    @Test("Each file has the size of the art and is what the renderer draws")
    func matchesTheRenderer() async throws {
        for face in Self.faces {
            let url = try Self.url(face.file, in: Self.mascot.appending(path: "Stills"))
            let file = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
            #expect(file.pixelsWide == RafuActivityArt.pixelSize)
            #expect(file.pixelsHigh == RafuActivityArt.pixelSize)
            let drawn = try await still(face.mood)
            // The mean distance of a channel. Two macOS versions can scale a
            // picture a little differently, so there is some room; the nearest
            // other face is at 5.
            #expect(try Self.distance(file, drawn) < 2.5, "\(face.mood)")
        }
        let other = try await Self.distance(still(.idle), still(.needsYou))
        #expect(other > 4, "another face has \(other)")
    }

    /// Both drawn into the same kind of bitmap; from 0 to 255.
    private static func distance(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) throws -> Double {
        func bytes(_ image: NSBitmapImageRep) throws -> [UInt8] {
            let side = RafuActivityArt.pixelSize
            var data = [UInt8](repeating: 0, count: side * side * 4)
            let picture = try #require(image.cgImage)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            try data.withUnsafeMutableBytes { buffer in
                let context = try #require(
                    CGContext(
                        data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                        bytesPerRow: side * 4,
                        space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            return data
        }
        let (left, right) = (try bytes(a), try bytes(b))
        // Only where one of the two has something.
        var sum = 0
        var count = 0
        for pixel in stride(from: 0, to: left.count, by: 4)
        where left[pixel + 3] > 0 || right[pixel + 3] > 0 {
            for channel in pixel..<(pixel + 4) {
                sum += abs(Int(left[channel]) - Int(right[channel]))
            }
            count += 4
        }
        return count == 0 ? 0 : Double(sum) / Double(count)
    }

    /// The file as the extension draws it: `RafuArtImage`.
    private struct Face: View {
        let image: CGImage
        let size: CGFloat
        var body: some View {
            Image(decorative: image, scale: 2).resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit).frame(width: size, height: size)
        }
    }

    @Test("The sheet: before and after", .enabled(if: pictures != nil))
    func sheet() async throws {
        let rig = try YarnRig()
        func image(_ url: URL) throws -> CGImage {
            try #require(NSBitmapImageRep(data: Data(contentsOf: url))?.cgImage)
        }
        var rows: [(name: String, cells: [NSImage])] = []
        for isYarn in [false, true] {
            for size in [CGFloat(18), 20, 28] {
                var cells: [NSImage] = []
                for face in Self.faces {
                    // The vector file is made in the build, from this art.
                    let view =
                        isYarn
                        ? AnyView(
                            Face(
                                image: try image(
                                    Self.url(face.file, in: Self.mascot.appending(path: "Stills"))),
                                size: size))
                        : AnyView(
                            RafuMascotArtwork(
                                mood: face.mood,
                                colors: RafuMascotColors(theme: RafuThemeCatalog.indigo), size: size
                            ))
                    let bitmap = try await rig.picture(view, pixels: 2)
                    let picture = NSImage(size: bitmap.size)
                    picture.addRepresentation(bitmap)
                    cells.append(picture)
                }
                rows.append(("\(isYarn ? "Now: yarn" : "Before: 2D")\n\(Int(size)) pt", cells))
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 12) {
            Text("Live Activity · idle, working, needs you, reply ready · 6 times, and real size")
                .font(.system(size: 13, weight: .semibold))
            HStack(alignment: .top, spacing: 40) {
                ForEach([0, 3], id: \.self) { start in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows[start..<(start + 3)], id: \.name) { row in
                            HStack(spacing: 10) {
                                Text(row.name).font(.system(size: 10, design: .monospaced))
                                    .frame(width: 70, alignment: .leading)
                                ForEach(row.cells.indices, id: \.self) { index in
                                    let cell = row.cells[index]
                                    VStack(spacing: 4) {
                                        Image(nsImage: cell).interpolation(.none).resizable()
                                            .frame(
                                                width: cell.size.width * 6,
                                                height: cell.size.height * 6)
                                        Image(nsImage: cell)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white).padding(16).background(Color.black)
        let folder = URL(filePath: try #require(Self.pictures))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try #require(
            try await rig.picture(sheet, pixels: 2).representation(using: .png, properties: [:]))
        #expect(data.count < 1_500_000)
        try data.write(to: folder.appending(path: "yarn-live-activity.png"))
    }
}
