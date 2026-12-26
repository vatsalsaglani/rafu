import AppKit
import SwiftUI

/// One still picture of a part of the 3D model, in
/// `Resources/Mascot/3D/<rawValue>.png`. `script/mascot/render_layers.py`
/// renders them from the front.
nonisolated enum RafuMascotLayer: String, CaseIterable, Sendable {
    /// The strands. The light on them is even, so the ball can roll.
    case ball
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

    /// Pixels for each point of the 512-point design space. The layers stay
    /// sharp up to 128 points on a 2x display.
    static let pixelsPerDesignPoint: Double = 0.5

    /// A colour of `RafuMascotColors`.
    nonisolated enum Tint: Sendable { case body, thread, rim, blush }

    /// The theme colour that this layer takes. `nil`: it has its own colours.
    var tint: Tint? {
        switch self {
        case .ball, .foot, .tail: .body
        case .antenna, .bead, .trail: .thread
        case .sparkleBig, .sparkleSmall: .rim
        case .blushLeft, .blushRight: .blush
        default: nil
        }
    }

    static func mouth(for mood: RafuMascotMood) -> RafuMascotLayer {
        switch mood {
        case .idle: .mouthIdle
        case .working: .mouthWorking
        case .needsYou: .mouthNeedsYou
        case .replyReady: .mouthReplyReady
        }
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
        let plain = color.resolve(in: EnvironmentValues())
        let peak = max(plain.linearRed, plain.linearGreen, plain.linearBlue)
        let boost = Float(gain(peak: Double(peak)))
        return Color.Resolved(
            colorSpace: .sRGBLinear, red: plain.linearRed * boost,
            green: plain.linearGreen * boost, blue: plain.linearBlue * boost)
    }

    /// A grey layer in a colour. The result keeps the transparency.
    static func tinted(_ image: CGImage, _ color: Color.Resolved) -> CGImage? {
        let width = image.width
        let height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let count = width * height * 4
        let bytes = data.bindMemory(to: UInt8.self, capacity: count)
        let factors = [color.red, color.green, color.blue]
        for pixel in stride(from: 0, to: count, by: 4) {
            for channel in 0..<3 {
                let value = Float(bytes[pixel + channel]) * min(max(factors[channel], 0), 1)
                bytes[pixel + channel] = UInt8(value.rounded())
            }
        }
        return context.makeImage()
    }
}

/// The pictures, the layout and the moves, read once on first use. `nil` when
/// one is missing, so the mascot falls back to the vector artwork as a whole
/// and never shows a part of a sprite.
struct RafuMascotYarnAssets {
    let layout: RafuMascotLayout
    let moves: RafuMascotMoveTable
    private let pictures: [RafuMascotLayer: CGImage]

    static let shared: RafuMascotYarnAssets? = load()

    /// Reads the files again. Only `shared` and a measurement use it.
    static func load() -> RafuMascotYarnAssets? {
        let decoder = JSONDecoder()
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
        return RafuMascotYarnAssets(layout: layout, moves: moves, pictures: pictures)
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
    func painted(_ colors: RafuMascotColors) -> [RafuMascotLayer: Image] {
        var painted: [RafuMascotLayer: Image] = [:]
        for (layer, picture) in pictures {
            var result = picture
            if let tint = layer.tint {
                let color =
                    switch tint {
                    case .body: colors.body
                    case .thread: colors.thread
                    case .rim: colors.rim
                    case .blush: colors.blush
                    }
                result = RafuMascotLight.tinted(picture, RafuMascotLight.lit(color)) ?? picture
            }
            painted[layer] = Image(decorative: result, scale: 1).interpolation(.high)
        }
        return painted
    }
}

/// The four theme colours that the layers take, resolved. Two themes with one
/// accent can differ here: a light theme lifts the accent, and the blush has
/// the error colour in it.
struct RafuMascotTints: Hashable {
    let body: Color.Resolved
    let thread: Color.Resolved
    let rim: Color.Resolved
    let blush: Color.Resolved

    init(_ colors: RafuMascotColors) {
        let plain = EnvironmentValues()
        body = colors.body.resolve(in: plain)
        thread = colors.thread.resolve(in: plain)
        rim = colors.rim.resolve(in: plain)
        blush = colors.blush.resolve(in: plain)
    }
}

/// The painted layers of the last themes in use, so that the first frame of an
/// opened panel has its pictures and a new theme is painted once. About 0.3 MB
/// for each theme.
@MainActor
final class RafuMascotYarnPaint {
    static let shared = RafuMascotYarnPaint()

    /// The dark and the light theme of a Mac that changes with the day.
    static let capacity = 2

    /// The newest is last.
    private(set) var entries: [(tints: RafuMascotTints, images: [RafuMascotLayer: Image])] = []

    func images(
        _ assets: RafuMascotYarnAssets, _ colors: RafuMascotColors
    ) -> [RafuMascotLayer: Image] {
        let tints = RafuMascotTints(colors)
        if let index = entries.firstIndex(where: { $0.tints == tints }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
            return entry.images
        }
        let images = assets.painted(colors)
        entries.append((tints, images))
        if entries.count > Self.capacity { entries.removeFirst() }
        return images
    }
}

/// The geometry of the drawing, without any drawing. Pure, so it is testable.
nonisolated enum RafuMascotYarnGeometry {
    /// Room that the ball needs beside its centre at the end of a roll, in
    /// design points.
    static let edgeInset: Double = 190

    /// Eyes that are open less than this show the closed eyes.
    static let closedEye: Double = 0.2

    /// How much of a move's `travel` fits in half of the drawing's width. A
    /// narrow panel makes the walk and the roll shorter.
    static func reach(halfWidth: Double, travel: Double) -> Double {
        travel > 0 ? min(max((halfWidth - edgeInset) / travel, 0), 1) : 0
    }

    /// Where a point of the ball is after the body turns, and how narrow a
    /// feature looks there. `nil` when it has gone round the side.
    static func place(
        x: Double, y: Double, radius: Double, turn: Double
    ) -> (x: Double, narrowing: Double)? {
        let ring = max(radius * radius - y * y, 1).squareRoot()
        let start = asin(min(max(x / ring, -1), 1))
        let facing = cos(start + turn)
        guard facing > 0.05, cos(start) > 0 else { return nil }
        return (ring * sin(start + turn), facing / cos(start))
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

    /// The ground is this far above the bottom, as in the vector artwork.
    static let groundInset: CGFloat = 53

    func draw(in context: inout GraphicsContext, canvas: CGSize) {
        let scale = size / RafuMascotGeometry.designSize
        guard scale > 0 else { return }
        context.translateBy(x: canvas.width / 2, y: canvas.height - Self.groundInset * scale)
        context.scaleBy(x: scale, y: scale)

        // The roll goes furthest: one full turn of the ball.
        let reach = RafuMascotYarnGeometry.reach(
            halfWidth: canvas.width / scale / 2, travel: 2 * .pi * layout.radius)
        let x = pose[.x] * reach
        drawTail(in: context, x: x, length: pose[.tail] * reach)

        let settled = layout.settled
        let standing = CGAffineTransform(translationX: x, y: -pose[.lift])
            .rotated(by: radians(pose[.lean]))
            .scaledBy(x: settled.width * pose[.width], y: settled.height * pose[.height])
        let hub = standing.translatedBy(x: 0, y: -layout.hub)
        let ball = hub.rotated(by: radians(pose[.roll]))

        drawAntenna(in: context, ball: ball)
        draw(.ball, in: context, at: ball)
        draw(.shade, in: context, at: hub)
        drawFace(in: context, ball: ball)
        drawFeet(in: context, hub: hub)
    }

    // MARK: Parts

    /// Loose yarn on the ground, from where the roll began to the ball.
    private func drawTail(in context: GraphicsContext, x: Double, length: Double) {
        guard length > 0.002, let box = layout.box(.tail) else { return }
        var part = context
        part.clip(
            to: Path(
                CGRect(
                    x: x - box.width * length, y: box.y - 10, width: box.width * length,
                    height: box.height + 20)))
        draw(.tail, in: part, at: CGAffineTransform(translationX: x, y: 0))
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
            guard let center = layout.box(layer)?.center else { continue }
            var part = context
            part.opacity = 0.85
            drawFeature(layer, in: part, ball: ball, from: center, to: center)
        }
        switch mood {
        case .idle: drawEyes(.eyeIdle, .eyeIdle, .eyeRightIdle, in: context, ball: ball)
        case .working:
            drawEyes(.eyeWorking, .eyeWorking, .eyeRightWorking, in: context, ball: ball)
        case .needsYou:
            drawEyes(.eyeNeedsYou, .eyeNeedsYou, .eyeRightNeedsYou, in: context, ball: ball)
        case .replyReady: drawMiddle(.eyesReplyReady, in: context, ball: ball)
        }
        drawMiddle(.mouth(for: mood), in: context, ball: ball)
    }

    private func drawEyes(
        _ layer: RafuMascotLayer, _ left: RafuMascotLayout.Anchor,
        _ right: RafuMascotLayout.Anchor, in context: GraphicsContext, ball: CGAffineTransform
    ) {
        // An open eye that is almost flat looks angry, not closed.
        guard pose[.blink] > RafuMascotYarnGeometry.closedEye else {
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
        from: CGPoint, to: CGPoint, gaze: CGSize = .zero, blink: Double = 1
    ) {
        let turn = radians(pose[.turn]) + Double(gaze.width) / layout.radius
        guard
            let place = RafuMascotYarnGeometry.place(
                x: to.x, y: to.y, radius: layout.radius, turn: turn)
        else { return }
        let feature = ball.translatedBy(x: place.x, y: to.y + gaze.height)
            .scaledBy(x: place.narrowing, y: blink)
            .translatedBy(x: -from.x, y: -from.y)
        draw(layer, in: context, at: feature)
    }

    private func drawFeet(in context: GraphicsContext, hub: CGAffineTransform) {
        let grown = pose[.feet]
        guard grown > 0.01 else { return }
        let foot = layout.point(.foot)
        let settled = layout.settled
        let tucked = 30 * (1 - min(grown, 1))
        // The feet touch the ground, so their steps are not squashed.
        for (side, stepX, stepY) in [
            (1.0, pose[.leftFootX], pose[.leftFootY]),
            (-1.0, pose[.rightFootX], pose[.rightFootY]),
        ] {
            let x: Double = side * Double(foot.x) + stepX / settled.width
            let y: Double = Double(foot.y) - stepY / settled.height - tucked
            let place = hub.translatedBy(x: x, y: y)
                .scaledBy(x: grown, y: grown)
                .translatedBy(x: -foot.x, y: -foot.y)
            draw(.foot, in: context, at: place)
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

/// The large mascot: Rafu as a ball of yarn, made in Blender. While nothing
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
/// Increase Contrast shows `RafuMascotView`, which has a solid outline. The
/// strip always does: strands of yarn blur at 20 points.
struct RafuMascotYarnView: View {
    let state: RafuMascotState
    var size: CGFloat = 88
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
                images: RafuMascotYarnPaint.shared.images(assets, RafuMascotColors(theme: theme)),
                animates: motionAllowed && !reduceMotion)
        } else {
            RafuMascotView(state: state, engaged: true, size: size, claimBounce: { _ in false })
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
    @State private var pose = RafuMascotPose()
    /// The last act is a nap, also after its end. `body` does not read it.
    @State private var naps = false
    /// How many times the pointer woke the mascot.
    @State private var wakes = 0

    /// The drawing is this much taller than `size`, so a jump is not cut off.
    private static let headroom: CGFloat = 0.45

    var body: some View {
        let renderer = RafuMascotYarnRenderer(
            pose: animates ? pose : RafuMascotPose(), mood: state.mood, layout: assets.layout,
            images: images, size: size)
        Canvas { context, canvas in
            renderer.draw(in: &context, canvas: canvas)
        }
        .frame(height: size * (1 + Self.headroom))
        .frame(maxWidth: .infinity)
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
                mood: state.mood, reply: state.replyID, enabled: animates, wakes: wakes)
        ) {
            await perform()
        }
    }

    private struct MotionKey: Equatable {
        let mood: RafuMascotMood
        let reply: UUID?
        let enabled: Bool
        let wakes: Int
    }

    /// Starts from the pose that the last act left, also when the mood changes
    /// in the middle of a move.
    private func perform() async {
        naps = false
        guard animates else {
            // Ready for the next start. At rest already, it writes nothing.
            if pose != RafuMascotPose() { pose = RafuMascotPose() }
            return
        }
        await RafuMascotRoutine.play(
            state.mood, from: pose, moves: assets.moves, clock: ContinuousClock(),
            begin: { naps = $0.move == .nap }, write: { pose = $0 })
    }
}
