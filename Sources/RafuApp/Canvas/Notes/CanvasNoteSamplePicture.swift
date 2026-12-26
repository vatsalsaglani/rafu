import AppKit

/// Two linked cards on a board, drawn in code. The live preview on the
/// Customize page shows it for each picture, because the preview reads no file.
enum CanvasNoteSamplePicture {
    static let image = NSImage(size: NSSize(width: 640, height: 250), flipped: true) { area in
        NSGradient(starting: color(0x141A28), ending: color(0x232B40))?.draw(in: area, angle: 45)
        color(0x33405C, 0.5).setFill()
        for y in [62.0, 125, 188] { NSRect(x: 0, y: y - 0.5, width: 640, height: 1).fill() }
        for x in [160.0, 320, 480] { NSRect(x: x - 0.5, y: 0, width: 1, height: 250).fill() }
        let amber = color(0xE3A857)
        let violet = color(0x9D8CE8)
        for (x, line, widths) in [(60.0, amber, [90.0, 150, 120]), (380, violet, [70, 140, 100])] {
            let card = NSBezierPath(
                roundedRect: NSRect(x: x, y: 62, width: 200, height: 126), xRadius: 14, yRadius: 14)
            color(0x1E2536).setFill()
            card.fill()
            line.setStroke()
            card.lineWidth = 2
            card.stroke()
            for (index, width) in widths.enumerated() {
                color(0x8A93A8, index == 0 ? 1 : 0.6).setFill()
                let height = index == 0 ? 8.0 : 6
                NSBezierPath(
                    roundedRect: NSRect(
                        x: x + 20, y: [86.0, 106, 122][index], width: width, height: height),
                    xRadius: height / 2, yRadius: height / 2
                ).fill()
            }
            line.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: x + 20, y: 150, width: 60, height: 18), xRadius: 9,
                yRadius: 9
            ).fill()
        }
        let link = NSBezierPath()
        link.move(to: NSPoint(x: 260, y: 125))
        link.line(to: NSPoint(x: 380, y: 125))
        link.lineWidth = 3
        link.setLineDash([9, 7], count: 2, phase: 0)
        amber.setStroke()
        link.stroke()
        amber.setFill()
        NSBezierPath(ovalIn: NSRect(x: 311, y: 116, width: 18, height: 18)).fill()
        return true
    }

    nonisolated private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
}
