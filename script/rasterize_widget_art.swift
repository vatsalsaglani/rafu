// Draws SVG files as square PNG files for the Live Activity in the widget
// extension. WidgetKit shows an SVG drawn through NSImage as a grey
// placeholder, so the extension loads these PNG files as a CGImage
// (`RafuActivityArt` in Sources/RafuWidgetShared/LiveActivity/).
//
// usage: xcrun swift script/rasterize_widget_art.swift <pixel-size> \
//          <color|template> <source.svg> <output.png> [<mode> <source> <output> ...]
//
// color     keeps the colours of the SVG (mascot stills, app icon seam).
// template  paints every drawn pixel white and keeps its alpha (agent marks;
//           the view tints them).
//
// script/build_and_run.sh runs it once for all files. It exits with 1 and a
// message when a source cannot be read or an output cannot be written.
import AppKit

enum ArtMode: String {
    case color
    case template
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("rasterize_widget_art: \(message)\n".utf8))
    exit(1)
}

func rasterize(source: URL, output: URL, mode: ArtMode, pixels: Int) {
    guard let image = NSImage(contentsOf: source) else {
        fail("cannot read \(source.path)")
    }
    guard
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: rep)
    else {
        fail("cannot make a \(pixels) x \(pixels) bitmap")
    }
    let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    image.draw(in: rect)
    if mode == .template {
        NSColor.white.set()
        rect.fill(using: .sourceIn)
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fail("cannot encode \(output.path)")
    }
    do {
        try png.write(to: output, options: .atomic)
    } catch {
        fail("cannot write \(output.path): \(error.localizedDescription)")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 4, (arguments.count - 1) % 3 == 0,
    let pixels = Int(arguments[0]), pixels > 0, pixels <= 1024
else {
    fail("usage: rasterize_widget_art.swift <pixel-size> <color|template> <source.svg> <output.png> ...")
}
for start in stride(from: 1, to: arguments.count, by: 3) {
    guard let mode = ArtMode(rawValue: arguments[start]) else {
        fail("unknown mode '\(arguments[start])' (use color or template)")
    }
    rasterize(
        source: URL(fileURLWithPath: arguments[start + 1]),
        output: URL(fileURLWithPath: arguments[start + 2]),
        mode: mode, pixels: pixels)
}
