// Renders the background of the release disk image: Installer/background.png
// (640 x 440) and Installer/background@2x.png (1280 x 880).
//
// The PNGs are committed. Run this script only when the art changes; the
// release workflow does not render them. The output is not bit-exact across
// macOS versions, so no test compares a fresh render with the committed files.
//
// Usage: swift script/render_dmg_background.swift Installer/fonts Installer
//
// Indigo base, two Khadi patches with stitched borders (the app at x = 176,
// Applications at x = 464, the icon positions in script/dmg_settings.py), a
// gold zigzag stitch arrow between them, the "Rafu" title with the Gujarati
// word "રફૂ" beside it (as in the app's empty-workspace wordmark, see
// WorkspaceWelcomeView in Sources/RafuApp/Views/EditorCanvasView.swift), and
// the hint "Drag Rafu to Applications". All content sits in the top 400
// points; the last 40 points are plain background, so a slightly taller
// Finder window shows no gap.
//
// Fonts (all SIL Open Font License 1.1, files in Installer/fonts):
// - Instrument Serif Regular and Italic (OFL.txt).
// - Noto Serif Gujarati, variable, drawn at weight 500 (Medium)
//   (NotoSerifGujarati-OFL.txt). Instrument Serif has no Gujarati glyphs.
//   Source: https://github.com/google/fonts/tree/8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5/ofl/notoserifgujarati
//   (google/fonts commit 8b0a1d0f5983c89bc2b93f1b5fb55f9e252744b5; Git blob
//   of the TTF 2cca12c625224b441046fb88a7a7e7c3826ec43f, of OFL.txt
//   05974208131d96c5b2284a967dfb3f92c9118eb6).

import AppKit
import CoreText

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
  FileHandle.standardError.write(Data("usage: swift render_dmg_background.swift <font dir> <output dir>\n".utf8))
  exit(2)
}
let fontDirectory = URL(fileURLWithPath: arguments[1])
let outputDirectory = URL(fileURLWithPath: arguments[2])
let width: CGFloat = 640
let height: CGFloat = 440

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("\(message)\n".utf8))
  exit(1)
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
    green: CGFloat((hex >> 8) & 0xFF) / 255,
    blue: CGFloat(hex & 0xFF) / 255,
    alpha: alpha
  )
}

/// Loads a font file. `weight` sets the 'wght' axis of a variable font.
func font(_ file: String, _ size: CGFloat, weight: CGFloat? = nil) -> CTFont {
  let url = fontDirectory.appendingPathComponent(file) as CFURL
  guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor],
    var descriptor = descriptors.first
  else {
    fail("cannot load font \(file)")
  }
  if let weight {
    let weightAxis = 0x7767_6874  // 'wght'
    descriptor = CTFontDescriptorCreateCopyWithVariation(
      descriptor, NSNumber(value: weightAxis), weight)
  }
  let loaded = CTFontCreateWithFontDescriptor(descriptor, size, nil)
  if let weight {
    let variation = CTFontCopyVariation(loaded) as? [NSNumber: NSNumber]
    guard variation?[NSNumber(value: 0x7767_6874)]?.doubleValue == Double(weight) else {
      fail("cannot set the weight of \(file) to \(weight)")
    }
  }
  return loaded
}

/// Converts a top-origin y to the context's bottom-origin y.
func flip(_ top: CGFloat) -> CGFloat { height - top }

func line(_ string: String, _ font: CTFont, _ textColor: CGColor) -> CTLine {
  let attributed = NSAttributedString(
    string: string,
    attributes: [.font: font, .foregroundColor: NSColor(cgColor: textColor) ?? .white]
  )
  return CTLineCreateWithAttributedString(attributed)
}

func lineWidth(_ line: CTLine) -> CGFloat {
  CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
}

/// Draws lines side by side on one baseline, with `gap` between them, centred
/// as one group on `centerX`.
func drawLines(
  _ context: CGContext, _ lines: [CTLine], gap: CGFloat, centerX: CGFloat, baselineFromTop: CGFloat
) {
  let total = lines.map(lineWidth).reduce(0, +) + gap * CGFloat(max(lines.count - 1, 0))
  var x = centerX - total / 2
  for item in lines {
    context.textPosition = CGPoint(x: x, y: flip(baselineFromTop))
    CTLineDraw(item, context)
    x += lineWidth(item) + gap
  }
}

func render(scale: CGFloat, name: String) {
  guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
    let context = CGContext(
      data: nil, width: Int(width * scale), height: Int(height * scale),
      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  else {
    fail("cannot create the bitmap context")
  }
  context.scaleBy(x: scale, y: scale)

  // Indigo base.
  context.setFillColor(color(0x10141C))
  context.fill(CGRect(x: 0, y: 0, width: width, height: height))

  // Dot weave.
  context.setFillColor(color(0x333D52, 0.22))
  var dotY: CGFloat = 3
  while dotY < height {
    var dotX: CGFloat = 3
    while dotX < width {
      context.fillEllipse(in: CGRect(x: dotX, y: dotY, width: 1.2, height: 1.2))
      dotX += 8
    }
    dotY += 8
  }

  // Soft gold glow behind the patches.
  guard
    let glow = CGGradient(
      colorsSpace: nil, colors: [color(0xE3A857, 0.10), color(0xE3A857, 0)] as CFArray,
      locations: [0, 1])
  else {
    fail("cannot create the glow gradient")
  }
  let glowCenter = CGPoint(x: 320, y: flip(200))
  context.drawRadialGradient(
    glow, startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: 300,
    options: [])

  // Two Khadi patches with a dashed stitch border.
  for centerX in [CGFloat(176), 464] {
    let patch = CGRect(x: centerX - 88, y: flip(300), width: 176, height: 196)
    context.setShadow(offset: CGSize(width: 0, height: -3), blur: 12, color: color(0x000000, 0.45))
    context.addPath(CGPath(roundedRect: patch, cornerWidth: 22, cornerHeight: 22, transform: nil))
    context.setFillColor(color(0x82745A))
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(
      CGPath(roundedRect: patch.insetBy(dx: 9, dy: 9), cornerWidth: 14, cornerHeight: 14, transform: nil))
    context.setStrokeColor(color(0xF3D9A6, 0.85))
    context.setLineWidth(1.6)
    context.setLineCap(.round)
    context.setLineDash(phase: 0, lengths: [7, 6])
    context.strokePath()
    context.setLineDash(phase: 0, lengths: [])
  }

  // Gold zigzag stitch from patch to patch: six teeth, back to the centre
  // line, a straight shaft, and a chevron.
  let thread = CGMutablePath()
  thread.move(to: CGPoint(x: 266, y: flip(202)))
  var threadX: CGFloat = 266
  var up = true
  for _ in 0..<6 {
    threadX += 11
    thread.addLine(to: CGPoint(x: threadX, y: flip(up ? 192 : 212)))
    up.toggle()
  }
  thread.addLine(to: CGPoint(x: threadX + 6, y: flip(202)))
  thread.addLine(to: CGPoint(x: 366, y: flip(202)))
  context.addPath(thread)
  context.setStrokeColor(color(0xE3A857))
  context.setLineWidth(4)
  context.setLineCap(.round)
  context.setLineJoin(.round)
  context.strokePath()
  let chevron = CGMutablePath()
  chevron.move(to: CGPoint(x: 355, y: flip(191)))
  chevron.addLine(to: CGPoint(x: 366, y: flip(202)))
  chevron.addLine(to: CGPoint(x: 355, y: flip(213)))
  context.addPath(chevron)
  context.strokePath()

  // Title: "Rafu" and "રફૂ" on one baseline, centred as a pair. The sizes
  // keep the app wordmark's ratio (40 and 27): 44 and about 30.
  drawLines(
    context,
    [
      line("Rafu", font("InstrumentSerif-Regular.ttf", 44), color(0xE7EAF2)),
      line("રફૂ", font("NotoSerifGujarati[wght].ttf", 30, weight: 500), color(0x9AA3B8)),
    ],
    gap: 12, centerX: 320, baselineFromTop: 66)
  // Hint.
  drawLines(
    context,
    [line("Drag Rafu to Applications", font("InstrumentSerif-Italic.ttf", 19), color(0x9AA3B8))],
    gap: 0, centerX: 320, baselineFromTop: 352)

  // Bottom running stitch.
  let stitch = CGMutablePath()
  var stitchX: CGFloat = 24
  var high = false
  stitch.move(to: CGPoint(x: stitchX, y: flip(380)))
  while stitchX < 616 {
    stitchX += 8
    stitch.addLine(to: CGPoint(x: stitchX, y: flip(high ? 380 : 375)))
    high.toggle()
  }
  context.addPath(stitch)
  context.setStrokeColor(color(0xE3A857, 0.5))
  context.setLineWidth(1.4)
  context.strokePath()

  guard let image = context.makeImage() else {
    fail("cannot make the image")
  }
  let representation = NSBitmapImageRep(cgImage: image)
  representation.size = NSSize(width: width, height: height)
  guard let png = representation.representation(using: .png, properties: [:]) else {
    fail("cannot encode \(name)")
  }
  do {
    try png.write(to: outputDirectory.appendingPathComponent(name))
  } catch {
    fail("cannot write \(name): \(error)")
  }
}

render(scale: 1, name: "background.png")
render(scale: 2, name: "background@2x.png")
