import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Invented pictures: small drawings of a window, a chart and a page, as in the
/// prototype of shared files.
@MainActor
enum ChatSharedArt {
    enum Kind { case window, chart, lines, page, strip }
    enum Palette { case dark, blue, light }

    private struct Colours {
        let back, side, bar, soft, accent, card: NSColor

        init(_ palette: Palette) {
            func colour(_ hex: Int) -> NSColor {
                NSColor(
                    srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
                    blue: Double(hex & 255) / 255, alpha: 1)
            }
            let hexes: [Int] =
                switch palette {
                case .dark: [0x12151C, 0x1C2130, 0x5B6787, 0x2C3448, 0xE3A755, 0x1D2230]
                case .blue: [0x0E1828, 0x13233A, 0x3F6596, 0x21405F, 0x5BC8A8, 0x15304D]
                case .light: [0xEFEBE1, 0xFFFFFF, 0xB1A996, 0xDCD5C5, 0x7A5212, 0xFFFFFF]
                }
            back = colour(hexes[0])
            side = colour(hexes[1])
            bar = colour(hexes[2])
            soft = colour(hexes[3])
            accent = colour(hexes[4])
            card = colour(hexes[5])
        }
    }

    static func png(
        _ kind: Kind, _ width: Int, _ height: Int, _ palette: Palette = .dark, variant: Int = 0
    ) -> Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let c = Colours(palette)
        let (w, h) = (Double(width), Double(height))
        // From the top left corner, in parts of 100 of the unit.
        func fill(_ x: Double, _ y: Double, _ fw: Double, _ fh: Double, _ colour: NSColor) {
            colour.setFill()
            let radius = min(fw, fh) * 0.18
            NSBezierPath(
                roundedRect: CGRect(x: x, y: h - y - fh, width: fw, height: fh),
                xRadius: min(radius, 14), yRadius: min(radius, 14)
            ).fill()
        }
        c.back.setFill()
        CGRect(x: 0, y: 0, width: w, height: h).fill()
        let lengths = [0.86, 0.5, 0.62, 0.78, 0.4, 0.7, 0.55, 0.92, 0.46, 0.66]
        switch kind {
        case .window:
            let side = w * (variant == 0 ? 0.2 : 0.27)
            fill(-20, -20, side + 20, h + 40, c.side)
            for row in 0..<9 {
                fill(
                    w * 0.02, h * (0.12 + Double(row) * 0.065), side * (0.5 + lengths[row] * 0.3),
                    h * 0.02, row == 1 + variant * 3 ? c.accent : c.soft)
            }
            fill(side + w * 0.04, h * 0.12, w * 0.2, h * 0.045, c.bar)
            for row in 0..<10 {
                fill(
                    side + w * 0.04, h * (0.23 + Double(row) * 0.06),
                    (w - side) * 0.85 * lengths[(row + variant * 3) % 10], h * 0.02, c.soft)
            }
            if variant == 1 {
                fill(side + w * 0.04, h * 0.58, w * 0.6, h * 0.3, c.card)
                fill(side + w * 0.06, h * 0.62, w * 0.12, h * 0.045, c.accent)
                fill(side + w * 0.06, h * 0.72, w * 0.4, h * 0.02, c.soft)
                fill(side + w * 0.06, h * 0.78, w * 0.28, h * 0.02, c.soft)
            }
        case .chart:
            fill(w * 0.05, h * 0.07, w * 0.32, h * 0.05, c.bar)
            for (index, part) in [0.3, 0.18, 0.55, 0.42, 0.32, 0.2, 0.58, 0.46, 0.34].enumerated() {
                fill(
                    w * (0.08 + Double(index) * 0.095), h * (0.88 - part), w * 0.06, h * part,
                    index == 6 ? c.accent : c.soft)
            }
            fill(w * 0.05, h * 0.89, w * 0.9, max(2, h * 0.005), c.bar)
        case .lines:
            for row in 0..<16 {
                fill(
                    w * 0.05, h * (0.06 + Double(row) * 0.057), w * 0.8 * lengths[row % 10],
                    h * 0.018, [c.soft, c.bar, c.accent, c.soft, c.soft][row % 5])
            }
        case .page:
            var y = w * 0.08
            var row = 0
            while y < h - w * 0.1 {
                if row % 9 == 0 {
                    fill(w * 0.08, y, w * 0.84, w * 0.5, c.card)
                    fill(w * 0.14, y + w * 0.08, w * 0.3, w * 0.07, c.accent)
                    y += w * 0.58
                } else {
                    fill(w * 0.08, y, w * 0.84 * lengths[row % 10], w * 0.03, c.soft)
                    y += w * 0.08
                }
                row += 1
            }
        case .strip:
            for part in 0..<5 {
                let x = w * (0.012 + Double(part) * 0.197)
                fill(x, h * 0.08, w * 0.185, h * 0.84, c.side)
                fill(x + w * 0.012, h * 0.16, w * 0.07, h * 0.06, c.bar)
                for row in 0..<4 {
                    fill(
                        x + w * 0.012, h * (0.32 + Double(row) * 0.09),
                        w * 0.16 * lengths[(row + part * 2 + variant) % 10], h * 0.035, c.soft)
                }
                fill(x + w * 0.012, h * 0.74, w * 0.16, h * 0.12, part == 2 ? c.accent : c.card)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
}

/// Files of an invented call, on the disk of a test.
@MainActor
struct ChatSharedSample {
    let folder: URL

    func path(_ name: String) -> String {
        folder.appending(path: name, directoryHint: .notDirectory).path(percentEncoded: false)
    }

    func picture(
        _ name: String, _ width: Int, _ height: Int, _ kind: ChatSharedArt.Kind = .window,
        _ palette: ChatSharedArt.Palette = .dark, variant: Int = 0
    ) throws -> ChatSharedFile {
        let data = ChatSharedArt.png(kind, width, height, palette, variant: variant)
        try data.write(to: URL(filePath: path(name)))
        return try file(name, width: width, height: height, bytes: data.count)
    }

    func file(
        _ name: String, at path: String? = nil, kind: ChatAttachmentRef.Kind = .image,
        width: Int? = nil, height: Int? = nil, bytes: Int
    ) throws -> ChatSharedFile {
        try #require(
            ChatSharedFile(
                path: path ?? self.path(name), kind: kind, byteCount: Int64(bytes), width: width,
                height: height))
    }
}
