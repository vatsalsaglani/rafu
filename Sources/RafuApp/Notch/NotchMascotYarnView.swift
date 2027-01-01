import AppKit
import SwiftUI

/// One still picture of a part of the 3D model, in
/// `Resources/Mascot/3D/<rawValue>.png`. `script/mascot/render_layers.py`
/// renders them from the front.
nonisolated enum RafuMascotLayer: String, CaseIterable, Sendable {
    /// The strands. The light on them is even, so the ball can roll.
    case ball
    /// The same ball with few, thick strands (`RafuMascotYarnDetail.small`).
    case ballSmall = "ball-small"
    /// The light and shade of the room on the ball. It does not roll.
    case shade
    case foot, antenna, bead, trail, tail
    case blushLeft = "blush-left"
    case blushRight = "blush-right"
    case sparkleBig = "sparkle-big"
    case sparkleSmall = "sparkle-small"
    /// The left eye. The right one is the same picture.
    case eyeIdle = "eye-idle"
    case eyeWorking = "eye-working"
    case eyeNeedsYou = "eye-needs-you"
    case eyesReplyReady = "eyes-reply-ready"
    /// Both eyes, closed. For a blink, a shake and a nap.
    case eyesAsleep = "eyes-asleep"
    case mouthIdle = "mouth-idle"
    case mouthWorking = "mouth-working"
    case mouthNeedsYou = "mouth-needs-you"
    case mouthReplyReady = "mouth-reply-ready"
    /// Wider and thicker mouths (`RafuMascotYarnDetail.small`).
    case mouthIdleSmall = "mouth-idle-small"
    case mouthWorkingSmall = "mouth-working-small"
    case mouthNeedsYouSmall = "mouth-needs-you-small"

    /// Pixels for each point of the 512-point design space. The layers stay
    /// sharp up to 128 points on a 2x display.
    static let pixelsPerDesignPoint: Double = 0.5

    /// A colour of `RafuMascotColors`.
    nonisolated enum Tint: Sendable { case body, thread, rim, blush }

    /// The theme colour that this layer takes. `nil`: it has its own colours.
    var tint: Tint? {
        switch self {
        case .ball, .ballSmall, .foot, .tail: .body
        case .antenna, .bead, .trail: .thread
        case .sparkleBig, .sparkleSmall: .rim
        case .blushLeft, .blushRight: .blush
        default: nil
        }
    }
}

/// How the ball is drawn. A strand of the fine ball is less than a pixel wide at
/// 20 points, so the small one has strands of about three times the width and a
/// larger face with stronger mouths. All the other layers are the same.
nonisolated enum RafuMascotYarnDetail: Sendable {
    /// Up next, at 88 points.
    case fine
    /// The strip, the board and the Live Activity.
    case small

    /// The layer with the strands.
    var ball: RafuMascotLayer { self == .fine ? .ball : .ballSmall }

    /// The size of the eyes and the mouth.
    var faceScale: Double { self == .fine ? 1 : 1.2 }

    /// The open smile of a reply reads at each size, so it has one picture.
    func mouth(for mood: RafuMascotMood) -> RafuMascotLayer {
        switch mood {
        case .idle: self == .fine ? .mouthIdle : .mouthIdleSmall
        case .working: self == .fine ? .mouthWorking : .mouthWorkingSmall
        case .needsYou: self == .fine ? .mouthNeedsYou : .mouthNeedsYouSmall
        case .replyReady: .mouthReplyReady
        }
    }
}

/// What is behind the yarn. The colours are made for the black notch.
nonisolated enum RafuMascotSurface: Hashable, Sendable {
    case notch
    /// A light surface with this relative luminance.
    case paper(Double)

    /// The board of a theme. A dark one is near enough to black.
    static func board(_ theme: RafuTheme) -> RafuMascotSurface {
        guard !theme.isDark else { return .notch }
        return .paper(
            RafuMascotLight.luminance(
                theme.palette.editorBackground.resolve(in: EnvironmentValues())))
    }
}

/// `layers.json`: where each layer is, in design points from the centre of
/// the ball, y down.
nonisolated struct RafuMascotLayout: Decodable, Sendable {
    nonisolated struct Box: Decodable, Equatable, Sendable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double

        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
        var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }
    }

    /// The point that a part turns or grows around, as `[x, y]`.
    private let anchors: [String: [Double]]
    private let layers: [String: Box]
    let radius: Double
    /// Height of the centre of the ball above the ground.
    let hub: Double
    /// Width and height of the settled ball, times a round one.
    private let rest: [Double]

    nonisolated enum Anchor: String, CaseIterable, Sendable {
        case antenna, loop, foot, sparkleBig, sparkleSmall
        case eyeIdle, eyeWorking, eyeNeedsYou
        case eyeRightIdle, eyeRightWorking, eyeRightNeedsYou
    }

    func box(_ layer: RafuMascotLayer) -> Box? { layers[layer.rawValue] }

    func point(_ anchor: Anchor) -> CGPoint {
        guard let pair = anchors[anchor.rawValue], pair.count == 2 else { return .zero }
        return CGPoint(x: pair[0], y: pair[1])
    }

    var settled: (width: Double, height: Double) {
        rest.count == 2 ? (rest[0], rest[1]) : (1, 1)
    }

    /// `true` when no layer and no anchor is missing.
    var isComplete: Bool {
        rest.count == 2 && RafuMascotLayer.allCases.allSatisfy { layers[$0.rawValue] != nil }
            && Anchor.allCases.allSatisfy { anchors[$0.rawValue]?.count == 2 }
    }
}

/// The light on the layers. White in a tinted layer is `lift` times the theme
/// colour, so a lit part can be brighter than the colour itself.
nonisolated enum RafuMascotLight {
    /// Keep in step with `LIFT` in `script/mascot/render_layers.py`.
    static let lift: Double = 1.35

    /// The gain for a colour whose largest linear component is `peak`. It
    /// stops where that component reaches 1, so a light colour keeps its hue.
    static func gain(peak: Double) -> Double {
        peak > 0 ? min(lift, 1 / peak) : 1
    }

    /// A theme colour in the brightest light of the render.
    static func lit(_ color: Color) -> Color.Resolved {
        lit(color.resolve(in: EnvironmentValues()))
    }

    static func lit(_ plain: Color.Resolved) -> Color.Resolved {
        let peak = max(plain.linearRed, plain.linearGreen, plain.linearBlue)
        let boost = Float(gain(peak: Double(peak)))
        return Color.Resolved(
            colorSpace: .sRGBLinear, red: plain.linearRed * boost,
            green: plain.linearGreen * boost, blue: plain.linearBlue * boost)
    }

    /// The least relative luminance (WCAG) of lit yarn. The panel is black and
    /// the eyes are almost black, so darker yarn hides the eyes on it, and its
    /// own shaded side. This gives both a contrast of a little more than 3.
    static let leastYarnLuminance: Double = 0.325

    /// Lit yarn that is not too dark. A colour that is bright enough stays as it
    /// is. A darker one gets more light, which keeps its hue and saturation;
    /// when a component is at its limit, white goes in for the rest.
    static func readable(_ lit: Color.Resolved) -> Color.Resolved {
        let now = luminance(lit)
        guard now > 0, now < leastYarnLuminance else { return lit }
        let peak = max(lit.linearRed, lit.linearGreen, lit.linearBlue)
        let light = min(Float(leastYarnLuminance / now), 1 / peak)
        let bright = Color.Resolved(
            colorSpace: .sRGBLinear, red: lit.linearRed * light, green: lit.linearGreen * light,
            blue: lit.linearBlue * light)
        // A rounding error is not a reason to mix.
        guard luminance(bright) < leastYarnLuminance - 0.001 else { return bright }
        // The mix is not linear, so look for the least amount of white.
        var low = 0.0
        var high = 1.0
        var result = bright
        for _ in 0..<10 {
            let amount = (low + high) / 2
            let mixed = Color(bright).mix(with: .white, by: amount)
                .resolve(in: EnvironmentValues())
            if luminance(mixed) < leastYarnLuminance {
                low = amount
            } else {
                high = amount
                result = mixed
            }
        }
        return result
    }

    /// A part that shows on a light surface: a colour that is too light gets less
    /// light, which keeps its hue. `contrast` (WCAG) is that of its brightest
    /// light.
    static func onPaper(
        _ lit: Color.Resolved, luminance paper: Double, contrast: Double
    ) -> Color.Resolved {
        let most = (paper + 0.05) / contrast - 0.05
        let now = luminance(lit)
        guard now > most, now > 0 else { return lit }
        let part = Float(max(most, 0) / now)
        return Color.Resolved(
            colorSpace: .sRGBLinear, red: lit.linearRed * part, green: lit.linearGreen * part,
            blue: lit.linearBlue * part)
    }

    /// The antenna and what is on it are thin and have almost no shade.
    static let leastThreadContrast: Double = 3.05
    /// The ball has grooves and a shaded side. Its middle tone has 1.7 times the
    /// contrast of its brightest light, so this gives it 3.
    static let leastBallContrast: Double = 1.8

    static func luminance(_ color: Color.Resolved) -> Double {
        0.2126 * Double(color.linearRed) + 0.7152 * Double(color.linearGreen)
            + 0.0722 * Double(color.linearBlue)
    }

    /// A grey layer in a colour. The result keeps the transparency.
    static func tinted(_ image: CGImage, _ color: Color.Resolved) -> CGImage? {
        let factor = SIMD3(color.red, color.green, color.blue)
            .clamped(lowerBound: .zero, upperBound: .one)
        return recolored(image) { _, _ in factor }
    }

    /// A grey layer with a colour for each pixel, 0 to 1 in sRGB. The first row is
    /// the top one. The result keeps the transparency.
    static func recolored(
        _ image: CGImage, _ color: (_ column: Int, _ row: Int) -> SIMD3<Float>
    ) -> CGImage? {
        guard let context = bitmap(image), let data = context.data else { return nil }
        let width = image.width
        let count = width * image.height * 4
        let bytes = data.bindMemory(to: UInt8.self, capacity: count)
        for row in 0..<image.height {
            for column in 0..<width {
                let pixel = (row * width + column) * 4
                let factors = color(column, row)
                for channel in 0..<3 {
                    let value = Float(bytes[pixel + channel]) * factors[channel]
                    bytes[pixel + channel] = UInt8(value.rounded())
                }
            }
        }
        return context.makeImage()
    }

    /// One channel (0 to 2) of an opaque picture that holds numbers.
    static func channel(_ index: Int, of image: CGImage) -> [UInt8]? {
        guard let context = bitmap(image), let data = context.data else { return nil }
        let count = image.width * image.height
        let bytes = data.bindMemory(to: UInt8.self, capacity: count * 4)
        return (0..<count).map { bytes[$0 * 4 + index] }
    }

    /// The pixels of a picture: sRGB, premultiplied, 4 bytes each.
    private static func bitmap(_ image: CGImage) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }
}

/// The pictures, the layout and the moves, read once on first use. `nil` when
/// one is missing, so the mascot falls back to the vector artwork as a whole
/// and never shows a part of a sprite.
struct RafuMascotYarnAssets {
    let layout: RafuMascotLayout
    let moves: RafuMascotMoveTable
    private let pictures: [RafuMascotLayer: CGImage]
    /// Where each strand of a ball is on the gradient of an evolution, pixel for
    /// pixel (`dye_maps` in `script/mascot/render_layers.py`). Empty when one is
    /// missing or has another size: the yarn then has the colour of the theme.
    private let dyes: [RafuMascotLayer: CGImage]

    static let shared: RafuMascotYarnAssets? = load()

    /// Reads the files again. Only `shared` and the picture tests use it; they
    /// give a `folder` to compare another ball.
    static func load(from folder: URL? = nil) -> RafuMascotYarnAssets? {
        let decoder = JSONDecoder()
        func data(_ name: String, _ type: String) -> Data? {
            guard let folder else { return Self.data(name, type) }
            return try? Data(contentsOf: folder.appending(path: "\(name).\(type)"))
        }
        guard let layoutData = data("layers", "json"), let movesData = data("moves", "json"),
            let layout = try? decoder.decode(RafuMascotLayout.self, from: layoutData),
            let moves = try? decoder.decode(RafuMascotMoveTable.self, from: movesData),
            layout.isComplete, RafuMascotMove.allCases.allSatisfy({ moves.track($0) != nil })
        else { return nil }
        var pictures: [RafuMascotLayer: CGImage] = [:]
        for layer in RafuMascotLayer.allCases {
            guard let png = data(layer.rawValue, "png"),
                let picture = NSBitmapImageRep(data: png)?.cgImage
            else { return nil }
            pictures[layer] = picture
        }
        var dyes: [RafuMascotLayer: CGImage] = [:]
        for (layer, name) in [(RafuMascotLayer.ball, "dye"), (.ballSmall, "dye-small")] {
            guard let ball = pictures[layer], let png = data(name, "png"),
                let map = NSBitmapImageRep(data: png)?.cgImage,
                map.width == ball.width, map.height == ball.height
            else {
                dyes = [:]
                break
            }
            dyes[layer] = map
        }
        return RafuMascotYarnAssets(layout: layout, moves: moves, pictures: pictures, dyes: dyes)
    }

    /// The bundled file, or the checkout's file when the app does not run from
    /// a bundle (see `OnboardingAssetCatalog`).
    private static func data(_ name: String, _ type: String) -> Data? {
        let bundled = Bundle.main.url(
            forResource: name, withExtension: type, subdirectory: "Mascot/3D")
        let checkout = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appending(path: "Resources/Mascot/3D/\(name).\(type)")
        return try? Data(contentsOf: bundled ?? checkout)
    }

    /// Every layer in the colours of a theme.
    func painted(_ tints: RafuMascotTints) -> [RafuMascotLayer: Image] {
        var painted: [RafuMascotLayer: Image] = [:]
        let dye = dyes.isEmpty ? nil : tints.dye.map { (yarn: $0, ramps: $0.ramps()) }
        for (layer, picture) in pictures {
            var result = picture
            if let dye,
                let dyed = dye.yarn.painted(layer, picture, map: dyes[layer], ramps: dye.ramps)
            {
                result = dyed
            } else if let tint = layer.tint {
                let color =
                    switch tint {
                    case .body: tints.body
                    case .thread: tints.thread
                    case .rim: tints.rim
                    case .blush: tints.blush
                    }
                result = RafuMascotLight.tinted(picture, color) ?? picture
            }
            painted[layer] = Image(decorative: result, scale: 1).interpolation(.high)
        }
        return painted
    }
}

/// The four colours that white in a layer becomes: a theme colour in the light of
/// the render, made readable on what is behind it. Two themes with one
/// accent can differ here: a light theme lifts the accent, and the blush has
/// the error colour in it.
struct RafuMascotTints: Hashable {
    let body: Color.Resolved
    let thread: Color.Resolved
    let rim: Color.Resolved
    let blush: Color.Resolved
    /// The gradient of an evolution. It takes the place of the other colours, but
    /// not of the blush.
    let dye: RafuMascotDye?

    init(
        _ colors: RafuMascotColors, on surface: RafuMascotSurface = .notch,
        dye: RafuMascotDye? = nil
    ) {
        self.dye = dye
        let lit = (
            body: RafuMascotLight.lit(colors.body), thread: RafuMascotLight.lit(colors.thread),
            rim: RafuMascotLight.lit(colors.rim)
        )
        blush = RafuMascotLight.lit(colors.blush)
        switch surface {
        case .notch:
            body = RafuMascotLight.readable(lit.body)
            thread = lit.thread
            rim = lit.rim
        case .paper(let paper):
            body = RafuMascotLight.onPaper(
                RafuMascotLight.readable(lit.body), luminance: paper,
                contrast: RafuMascotLight.leastBallContrast)
            thread = RafuMascotLight.onPaper(
                lit.thread, luminance: paper, contrast: RafuMascotLight.leastThreadContrast)
            rim = RafuMascotLight.onPaper(
                lit.rim, luminance: paper, contrast: RafuMascotLight.leastThreadContrast)
        }
    }
}

/// The painted layers of the last themes in use, so that the first frame of an
/// opened panel has its pictures and a new theme is painted once. At most about
/// 0.4 MB for each entry.
@MainActor
final class RafuMascotYarnPaint {
    static let shared = RafuMascotYarnPaint()

    /// The dark and the light theme of a Mac that changes with the day. A light
    /// theme has two entries, the notch and the board, and with a gradient it has
    /// more: the plain yarn of the Live Activity picture in Settings and the look
    /// that the pointer is on there. At most about 2.4 MB.
    static let capacity = 6

    /// The newest is last.
    private(set) var entries: [(tints: RafuMascotTints, images: [RafuMascotLayer: Image])] = []

    /// A dye reads the code colours of a theme, which takes about 0.1 ms, and a
    /// view asks for it each time that its body runs. A theme of the user can
    /// change and keep its name, so the key has its colours.
    private struct DyeKey: Hashable {
        let theme: String
        /// The yarn colour of the theme: the accent, a little lighter in a light one.
        let accent: Color
        let code: [String: String]
        let look: RafuMascotYarnLook
        let surface: RafuMascotSurface
    }

    static let dyeCapacity = 12
    private var dyes: [DyeKey: RafuMascotDye] = [:]
    var dyeCount: Int { dyes.count }

    /// `nil` for the plain yarn.
    func dye(
        _ look: RafuMascotYarnLook, base: Color, theme: RafuTheme,
        on surface: RafuMascotSurface = .notch
    ) -> RafuMascotDye? {
        guard look != .theme else { return nil }
        let key = DyeKey(
            theme: theme.name, accent: base, code: theme.syntax.compactMapValues(\.color),
            look: look, surface: surface)
        if let dye = dyes[key] { return dye }
        let dye = RafuMascotDye(look, base: base, theme: theme, on: surface)
        if dyes.count >= Self.dyeCapacity { dyes.removeAll() }
        dyes[key] = dye
        return dye
    }

    func images(
        _ assets: RafuMascotYarnAssets, _ colors: RafuMascotColors,
        on surface: RafuMascotSurface = .notch, dye: RafuMascotDye? = nil
    ) -> [RafuMascotLayer: Image] {
        let tints = RafuMascotTints(colors, on: surface, dye: dye)
        if let index = entries.firstIndex(where: { $0.tints == tints }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.images
        }
        let images = assets.painted(tints)
        entries.append((tints, images))
        if entries.count > Self.capacity { entries.removeFirst() }
        return images
    }

    /// The layers for a theme, with its yarn dyed as the user chose.
    func images(
        _ assets: RafuMascotYarnAssets, _ theme: RafuTheme, look: RafuMascotYarnLook,
        on surface: RafuMascotSurface = .notch
    ) -> [RafuMascotLayer: Image] {
        let colors = RafuMascotColors(theme: theme)
        return images(
            assets, colors, on: surface,
            dye: dye(look, base: colors.body, theme: theme, on: surface))
    }
}

/// The geometry of the drawing, without any drawing. Pure, so it is testable.
nonisolated enum RafuMascotYarnGeometry {
    /// Room that the ball needs beside its centre, in design points. It needs
    /// 210.5 in the squash before it rolls home; the rest is one point of the
    /// panel at 88 points.
    static let edgeInset: Double = 217

    /// A pose for the strip, which has 2 points above the mascot on the lowest
    /// menu bar: a low hop with little stretch, so the screen edge does not cut
    /// the antenna.
    static func inStrip(_ pose: RafuMascotPose) -> RafuMascotPose {
        var low = pose
        low[.lift] = pose[.lift] * 0.2
        if pose[.height] > 1 {
            low[.height] = 1 + (pose[.height] - 1) * 0.3
            low[.width] = 1 + (pose[.width] - 1) * 0.3
        }
        return low
    }

    /// How far the walk goes to each side. `WALK` in `script/mascot/moves.py`.
    static let walkTravel: Double = 150

    /// Eyes that are open less than this show the closed eyes. A flat, open eye
    /// has a lid across its shine and looks angry. The duck, the flattest pose
    /// with open eyes, has 0.62.
    static let closedEye: Double = 0.6

    /// `blink` is the lid, `height` the squash of the ball: both make the eye
    /// flat.
    static func eyesAreClosed(blink: Double, height: Double) -> Bool {
        blink * height < closedEye
    }

    /// How much of a move's `travel` fits in half of the drawing's width. A
    /// narrow panel makes the walk and the roll shorter.
    static func reach(halfWidth: Double, travel: Double) -> Double {
        travel > 0 ? min(max((halfWidth - edgeInset) / travel, 0), 1) : 0
    }

    /// The travel of a pose in a drawing of this width.
    nonisolated struct Travel: Equatable, Sendable {
        /// The place of the ball.
        let x: Double
        /// The length of the loose yarn, as a part of its picture.
        let tail: Double
        /// The size of the steps. The feet do not slip, because the walk
        /// becomes shorter by the same amount.
        let step: Double
    }

    /// Makes the roll and the walk shorter, each only as far as it needs. The
    /// loose yarn tells how far the ball rolled; the rest of `x` is walked. A
    /// blend from one to the other has both parts, so the ball does not jump.
    static func travel(_ pose: RafuMascotPose, halfWidth: Double, radius: Double) -> Travel {
        let turn = 2 * .pi * radius
        let roll = reach(halfWidth: halfWidth, travel: turn)
        let walk = reach(halfWidth: halfWidth, travel: walkTravel)
        let rolled = pose[.tail] * turn
        return Travel(
            x: rolled * roll + (pose[.x] - rolled) * walk, tail: pose[.tail] * roll, step: walk)
    }

    /// Where the loose yarn ends. The ball lies on it while it rolls. When it
    /// stands up, the end goes under the near foot, which hides it.
    static func tailEnd(ball: Double, nearFoot: Double, feet: Double) -> Double {
        ball + (nearFoot - ball) * min(max(feet * 2, 0), 1)
    }

    /// How much of a cheek shows. It is flat and wide, so it would stand out of
    /// the ball near the side. `facing` is 1 at the front and 0 at the side; a
    /// cheek at rest has 0.7.
    static func cheekOpacity(facing: Double) -> Double {
        min(max((facing - 0.4) / 0.15, 0), 1)
    }

    /// Where a point of the ball is after the body turns, and how narrow a
    /// feature looks there. `nil` when it has gone round the side.
    static func place(
        x: Double, y: Double, radius: Double, turn: Double
    ) -> (x: Double, narrowing: Double, facing: Double)? {
        let ring = max(radius * radius - y * y, 1).squareRoot()
        let start = asin(min(max(x / ring, -1), 1))
        let facing = cos(start + turn)
        guard facing > 0.05, cos(start) > 0 else { return nil }
        return (ring * sin(start + turn), facing / cos(start), facing)
    }
}

/// Draws the yarn mascot in one pose. It puts still layers of the 3D model at
/// the place, the turn and the stretch that the pose gives them. The face
/// slides round the ball when the body turns, because the pictures are flat.
///
/// `script/mascot/preview_layers.py` does the same in Python, to look at a
/// change without a Mac. Keep the two in step.
struct RafuMascotYarnRenderer {
    let pose: RafuMascotPose
    let mood: RafuMascotMood
    let layout: RafuMascotLayout
    let images: [RafuMascotLayer: Image]
    /// The side of the square that the mascot stands in, in points.
    let size: CGFloat
    var detail = RafuMascotYarnDetail.fine

    /// The ground is this far above the bottom, as in the vector artwork.
    static let groundInset: CGFloat = 53

    func draw(in context: inout GraphicsContext, canvas: CGSize) {
        let scale = size / RafuMascotGeometry.designSize
        guard scale > 0 else { return }
        context.translateBy(x: canvas.width / 2, y: canvas.height - Self.groundInset * scale)
        context.scaleBy(x: scale, y: scale)

        let travel = RafuMascotYarnGeometry.travel(
            pose, halfWidth: canvas.width / scale / 2, radius: layout.radius)
        let settled = layout.settled
        let standing = CGAffineTransform(translationX: travel.x, y: -pose[.lift])
            .rotated(by: radians(pose[.lean]))
            .scaledBy(x: settled.width * pose[.width], y: settled.height * pose[.height])
        let hub = standing.translatedBy(x: 0, y: -layout.hub)
        let ball = hub.rotated(by: radians(pose[.roll]))

        let feet = footPlaces(step: travel.step)
        drawTail(in: context, travel, nearFoot: feet[0].applying(hub).x)
        drawAntenna(in: context, ball: ball)
        // The outline of the small ball is not round, so its shade must stay on it.
        // On a light board it is a grey edge if it does not.
        if detail == .small {
            context.drawLayer { layer in
                draw(.ballSmall, in: layer, at: ball)
                layer.blendMode = .sourceAtop
                draw(.shade, in: layer, at: hub)
            }
        } else {
            draw(.ball, in: context, at: ball)
            draw(.shade, in: context, at: hub)
        }
        drawFace(in: context, ball: ball)
        drawFeet(in: context, hub: hub, at: feet)
    }

    // MARK: Parts

    /// Loose yarn on the ground, from where the roll began to the ball.
    private func drawTail(
        in context: GraphicsContext, _ travel: RafuMascotYarnGeometry.Travel, nearFoot: Double
    ) {
        guard travel.tail > 0.002, let box = layout.box(.tail) else { return }
        let start = travel.x - box.width * travel.tail
        let end = RafuMascotYarnGeometry.tailEnd(
            ball: travel.x, nearFoot: nearFoot, feet: pose[.feet])
        guard end > start else { return }
        var part = context
        part.clip(
            to: Path(
                CGRect(x: start, y: box.y - 10, width: end - start, height: box.height + 20)))
        draw(.tail, in: part, at: CGAffineTransform(translationX: travel.x, y: 0))
    }

    private func drawAntenna(in context: GraphicsContext, ball: CGAffineTransform) {
        let antenna = about(
            layout.point(.antenna), in: ball, degrees: pose[.antennaTilt],
            scale: pose[.antennaLength])
        draw(.antenna, in: context, at: antenna)
        switch mood {
        case .idle: break
        case .working:
            let trail = about(layout.point(.loop), in: antenna, degrees: pose[.spin])
            draw(.trail, in: context, at: trail)
        case .needsYou:
            let bead = about(layout.point(.loop), in: antenna, scale: pose[.bead])
            draw(.bead, in: context, at: bead)
        case .replyReady:
            let star = pose[.star]
            for (layer, anchor) in [
                (RafuMascotLayer.sparkleBig, RafuMascotLayout.Anchor.sparkleBig),
                (.sparkleSmall, .sparkleSmall),
            ] {
                let sparkle = about(
                    layout.point(anchor), in: antenna, degrees: (star - 1) * 57, scale: star)
                draw(layer, in: context, at: sparkle)
            }
        }
    }

    private func drawFace(in context: GraphicsContext, ball: CGAffineTransform) {
        for layer in [RafuMascotLayer.blushLeft, .blushRight] {
            guard let center = layout.box(layer)?.center,
                let place = RafuMascotYarnGeometry.place(
                    x: center.x, y: center.y, radius: layout.radius, turn: radians(pose[.turn]))
            else { continue }
            let shown = RafuMascotYarnGeometry.cheekOpacity(facing: place.facing)
            guard shown > 0 else { continue }
            var part = context
            part.opacity = 0.85 * shown
            drawFeature(layer, in: part, ball: ball, from: center, to: center, scale: 1)
        }
        switch mood {
        case .idle: drawEyes(.eyeIdle, .eyeIdle, .eyeRightIdle, in: context, ball: ball)
        case .working:
            drawEyes(.eyeWorking, .eyeWorking, .eyeRightWorking, in: context, ball: ball)
        case .needsYou:
            drawEyes(.eyeNeedsYou, .eyeNeedsYou, .eyeRightNeedsYou, in: context, ball: ball)
        case .replyReady: drawMiddle(.eyesReplyReady, in: context, ball: ball)
        }
        drawMiddle(detail.mouth(for: mood), in: context, ball: ball)
    }

    private func drawEyes(
        _ layer: RafuMascotLayer, _ left: RafuMascotLayout.Anchor,
        _ right: RafuMascotLayout.Anchor, in context: GraphicsContext, ball: CGAffineTransform
    ) {
        // An open eye that is almost flat looks angry, not closed.
        guard
            !RafuMascotYarnGeometry.eyesAreClosed(blink: pose[.blink], height: pose[.height])
        else {
            drawMiddle(.eyesAsleep, in: context, ball: ball)
            return
        }
        for anchor in [left, right] {
            drawFeature(
                layer, in: context, ball: ball, from: layout.point(left), to: layout.point(anchor),
                gaze: CGSize(width: pose[.gazeX], height: pose[.gazeY]), blink: pose[.blink])
        }
    }

    private func drawMiddle(
        _ layer: RafuMascotLayer, in context: GraphicsContext, ball: CGAffineTransform
    ) {
        guard let box = layout.box(layer) else { return }
        let middle = CGPoint(x: 0, y: box.center.y)
        drawFeature(layer, in: context, ball: ball, from: middle, to: middle)
    }

    /// One flat feature on the round ball. `from` is its middle in the
    /// picture, `to` its place on the ball. The turn of the body moves it
    /// along the surface and makes it narrow near the side.
    private func drawFeature(
        _ layer: RafuMascotLayer, in context: GraphicsContext, ball: CGAffineTransform,
        from: CGPoint, to: CGPoint, gaze: CGSize = .zero, blink: Double = 1, scale: Double? = nil
    ) {
        let scale = scale ?? detail.faceScale
        let turn = radians(pose[.turn]) + Double(gaze.width) / layout.radius
        guard
            let place = RafuMascotYarnGeometry.place(
                x: to.x, y: to.y, radius: layout.radius, turn: turn)
        else { return }
        let feature = ball.translatedBy(x: place.x, y: to.y + gaze.height)
            .scaledBy(x: place.narrowing * scale, y: blink * scale)
            .translatedBy(x: -from.x, y: -from.y)
        draw(layer, in: context, at: feature)
    }

    /// The middle of each foot, from the middle of the ball. The first one is
    /// nearer to the loose yarn.
    private func footPlaces(step: Double) -> [CGPoint] {
        let foot = layout.point(.foot)
        let settled = layout.settled
        let tucked = 30 * (1 - min(pose[.feet], 1))
        // The feet touch the ground, so their steps are not squashed.
        return [
            (1.0, pose[.leftFootX], pose[.leftFootY]),
            (-1.0, pose[.rightFootX], pose[.rightFootY]),
        ].map { side, stepX, stepY in
            CGPoint(
                x: side * foot.x + stepX * step / settled.width,
                y: foot.y - stepY / settled.height - tucked)
        }
    }

    private func drawFeet(in context: GraphicsContext, hub: CGAffineTransform, at feet: [CGPoint]) {
        let grown = pose[.feet]
        guard grown > 0.01 else { return }
        let foot = layout.point(.foot)
        for place in feet {
            draw(
                .foot, in: context,
                at: hub.translatedBy(x: place.x, y: place.y)
                    .scaledBy(x: grown, y: grown)
                    .translatedBy(x: -foot.x, y: -foot.y))
        }
    }

    // MARK: Drawing

    private func draw(
        _ layer: RafuMascotLayer, in context: GraphicsContext, at place: CGAffineTransform
    ) {
        guard let image = images[layer], let box = layout.box(layer) else { return }
        var part = context
        part.concatenate(place)
        part.draw(image, in: box.rect)
    }

    /// A turn and a scale round a point.
    private func about(
        _ point: CGPoint, in parent: CGAffineTransform, degrees: Double = 0, scale: Double = 1
    ) -> CGAffineTransform {
        parent.translatedBy(x: point.x, y: point.y)
            .rotated(by: radians(degrees))
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -point.x, y: -point.y)
    }

    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
}

/// The yarn mascot as a still picture, for the board and the pocket pictures. It
/// has no task and no state, so it costs nothing after it is drawn.
///
/// Increase Contrast shows the vector artwork, which has a solid outline. So does
/// a missing picture.
struct RafuMascotYarnFigure: View {
    nonisolated enum Still: Sendable {
        case awake
        /// It stands, with its eyes shut.
        case shutEyes
        /// It lies down, as at the start of a nap.
        case nap
    }

    let mood: RafuMascotMood
    var still = Still.awake
    let size: CGFloat
    var detail = RafuMascotYarnDetail.small
    /// The layer of a `Canvas` has the pixels of its own size, also below a
    /// `scaleEffect`, so a zoom in makes it soft. A figure that is zoomed is drawn
    /// this many times larger and made smaller again.
    var pixelRoom: CGFloat = 1
    private static let headroom: CGFloat = 0.1
    private let yarn = RafuMascotYarnChoice()
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if contrast != .increased, let assets = RafuMascotYarnAssets.shared {
            let renderer = RafuMascotYarnRenderer(
                pose: Self.pose(still, assets.moves), mood: mood, layout: assets.layout,
                images: RafuMascotYarnPaint.shared.images(
                    assets, theme, look: yarn.look, on: .board(theme)),
                size: size * pixelRoom, detail: detail)
            Canvas { context, canvas in
                renderer.draw(in: &context, canvas: canvas)
            }
            // The working thread touches the top of the square, so there is a
            // little more room. It takes no place.
            .frame(width: size * pixelRoom, height: size * pixelRoom * (1 + Self.headroom))
            .scaleEffect(1 / pixelRoom, anchor: .bottom)
            .frame(width: size, height: size, alignment: .bottom)
            .accessibilityHidden(true)
        } else {
            RafuMascotArtwork(
                mood: mood, colors: RafuMascotColors(theme: theme), size: size,
                outlined: contrast == .increased, blink: still == .awake ? 1 : 0.001
            )
            .overlay { if still != .awake { CanvasMascotShutEyes(size: size) } }
        }
    }

    static func pose(_ still: Still, _ moves: RafuMascotMoveTable) -> RafuMascotPose {
        var pose = RafuMascotPose()
        switch still {
        case .awake: break
        case .shutEyes: pose[.blink] = 0.09
        case .nap: pose = moves.pose(.nap, at: 0)
        }
        return pose
    }
}

/// What the mascot does in the strip of the notch and in the Dynamic Island
/// capsule: `RafuMascotRoutine.stripAct`.
struct RafuMascotStrip {
    /// The strip is hovered, expanded or pinned.
    let engaged: Bool
    /// `true` one time for each reply, so the mascot hops one time for it.
    let claimBounce: (UUID) -> Bool
}

/// The mascot of Up next: Rafu as a ball of yarn, made in Blender. While nothing
/// runs, it jumps, rolls over, ducks, shakes a tangle out and falls asleep.
/// While agents work, it walks up and down.
///
/// It is made of still layers, not a live 3D scene. RealityKit has no public
/// way to pause its render loop, so a live scene would draw on every display
/// frame for as long as the panel is open (`motion-gate-and-idle-cpu.md`).
/// The motion stops with `\.rafuMotionAllowed`, under Reduce Motion, and at the
/// Calm and Off motion levels: they show the pose at rest with the face of the
/// mood.
///
/// With a `strip` it is the small mascot of the notch strip and the Dynamic
/// Island capsule. That one stays in its place, and at rest it runs no task.
///
/// Increase Contrast shows `RafuMascotView`, which has a solid outline.
struct RafuMascotYarnView: View {
    let state: RafuMascotState
    var size: CGFloat = 88
    var strip: RafuMascotStrip?
    /// The time of the motion. A test gives a clock that it moves by hand.
    var clock: any Clock<Duration> = ContinuousClock()
    private let yarn = RafuMascotYarnChoice()
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if contrast != .increased, let assets = RafuMascotYarnAssets.shared {
            // The first call for a theme paints it, a few milliseconds. A frame
            // of the motion does not come here: the pose is in the stage.
            RafuMascotYarnStage(
                state: state, size: size, assets: assets,
                images: RafuMascotYarnPaint.shared.images(assets, theme, look: yarn.look),
                animates: motionAllowed && !reduceMotion, strip: strip, clock: clock)
        } else {
            RafuMascotView(
                state: state, engaged: strip?.engaged ?? true, size: size,
                claimBounce: strip?.claimBounce ?? { _ in false })
        }
    }
}

/// The part of the yarn mascot that moves. A move is plain state writes, 8 to
/// 30 a second, in one task. The idle routine has an end: after it the mascot
/// sleeps, no task runs and nothing is drawn. It wakes when the pointer goes on
/// it, when the mood changes, or when the panel opens again.
private struct RafuMascotYarnStage: View {
    let state: RafuMascotState
    let size: CGFloat
    let assets: RafuMascotYarnAssets
    let images: [RafuMascotLayer: Image]
    let animates: Bool
    let strip: RafuMascotStrip?
    let clock: any Clock<Duration>
    @State private var pose = RafuMascotPose()
    /// The last act is a nap, also after its end. `body` does not read it.
    @State private var naps = false
    /// How many times the pointer woke the mascot.
    @State private var wakes = 0

    /// The drawing is this much taller than `size`, so a jump is not cut off.
    private static let headroom: CGFloat = 0.45

    var body: some View {
        let shown = animates ? pose : RafuMascotPose()
        let renderer = RafuMascotYarnRenderer(
            pose: strip == nil ? shown : RafuMascotYarnGeometry.inStrip(shown), mood: state.mood,
            layout: assets.layout, images: images, size: size,
            detail: strip == nil ? .fine : .small)
        Canvas { context, canvas in
            renderer.draw(in: &context, canvas: canvas)
        }
        .frame(height: size * (1 + Self.headroom))
        // The strip has no room for a walk, and its wing holds other things.
        .frame(width: strip == nil ? nil : size)
        .frame(maxWidth: strip == nil ? .infinity : nil)
        // The headroom covers the empty space above and takes no room.
        .padding(.top, -size * Self.headroom)
        .allowsHitTesting(false)
        .overlay {
            Color.clear
                .frame(width: size, height: size)
                .contentShape(Rectangle())
                .help("Rafu · " + state.label)
                .onHover { inside in
                    if inside, naps { wakes += 1 }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rafu")
        .accessibilityValue(state.label)
        .task(
            id: MotionKey(
                mood: state.mood, reply: state.replyID, enabled: animates, wakes: wakes,
                engaged: strip?.engaged == true && state.mood == .idle)
        ) {
            await perform()
        }
    }

    private struct MotionKey: Equatable {
        let mood: RafuMascotMood
        let reply: UUID?
        let enabled: Bool
        let wakes: Int
        /// Changes only the idle mood.
        let engaged: Bool
    }

    /// At rest already, it writes nothing.
    private func rest() {
        if pose != RafuMascotPose() { pose = RafuMascotPose() }
    }

    /// Starts from the pose that the last act left, also when the mood changes
    /// in the middle of a move.
    private func perform() async {
        naps = false
        guard animates else {
            // Ready for the next start.
            rest()
            return
        }
        if let strip {
            let mood = state.mood
            let hops = mood == .replyReady && state.replyID.map(strip.claimBounce) == true
            func act(_ step: Int) -> RafuMascotRoutine.Act? {
                RafuMascotRoutine.stripAct(step, mood: mood, engaged: strip.engaged, hops: hops)
            }
            guard act(0) != nil else {
                rest()
                return
            }
            await clock.playMascot(act, from: pose, moves: assets.moves, write: { pose = $0 })
            return
        }
        await clock.playMascot(
            state.mood, from: pose, moves: assets.moves,
            begin: { naps = $0.move == .nap }, write: { pose = $0 })
    }
}

/// The stage holds its clock as `any Clock<Duration>`, which Swift does not open
/// for the generic `RafuMascotRoutine.play`. A method of the clock does.
extension Clock where Duration == Swift.Duration {
    @MainActor
    fileprivate func playMascot(
        _ acts: (Int) -> RafuMascotRoutine.Act?, from start: RafuMascotPose,
        moves: RafuMascotMoveTable, write: (RafuMascotPose) -> Void
    ) async {
        await RafuMascotRoutine.play(acts, from: start, moves: moves, clock: self, write: write)
    }

    @MainActor
    fileprivate func playMascot(
        _ mood: RafuMascotMood, from start: RafuMascotPose, moves: RafuMascotMoveTable,
        begin: (RafuMascotRoutine.Act) -> Void, write: (RafuMascotPose) -> Void
    ) async {
        await RafuMascotRoutine.play(
            mood, from: start, moves: moves, clock: self, begin: begin, write: write)
    }
}
