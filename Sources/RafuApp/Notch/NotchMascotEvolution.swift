import SwiftUI

/// How the yarn of the mascot is dyed. `theme` is one colour, the accent of the
/// theme. The other three are the evolutions: a gradient that begins with the accent
/// and goes on to two more colours of the same theme, so each theme has its own. The
/// user picks any of them in Settings ▸ Notch & Island; none has to be earned.
nonisolated enum RafuMascotYarnLook: String, CaseIterable, Sendable {
    case theme
    /// Dipped: the accent at the top, the third colour at the feet.
    case dipDyed
    /// The colours change along each strand.
    case spaceDyed
    /// Three balls wound in one: each winding has one colour.
    case threeYarns

    static let key = "mascotYarnLook"

    var title: String {
        switch self {
        case .theme: "Theme colour"
        case .dipDyed: "Dip-dyed"
        case .spaceDyed: "Space-dyed"
        case .threeYarns: "Three yarns"
        }
    }

    /// The channel of `dye.png` with the place of each strand on the gradient. The
    /// order is that of `dye_at` in `script/mascot/build_mascot.py`.
    var channel: Int? {
        switch self {
        case .theme: nil
        case .dipDyed: 0
        case .spaceDyed: 1
        case .threeYarns: 2
        }
    }
}

extension EnvironmentValues {
    /// A look in place of the stored one: the picture in Settings, and tests.
    @Entry var rafuMascotYarnLook: RafuMascotYarnLook?
}

/// The look for a view of the mascot. It follows a change in Settings at once.
struct RafuMascotYarnChoice: DynamicProperty {
    @AppStorage(RafuMascotYarnLook.key) private var stored = RafuMascotYarnLook.theme
    @Environment(\.rafuMascotYarnLook) private var given

    init() {}

    var look: RafuMascotYarnLook { given ?? stored }
}

/// The colours of an evolution: three colours of a theme and the gradient between
/// them. A still layer gets a colour for each pixel in place of one colour, once for
/// each theme, so the motion costs the same as with plain yarn.
///
/// `script/mascot/dye.py` does the same in Python. Keep the two in step: it prints
/// the numbers of `NotchMascotEvolutionTests`.
nonisolated struct RafuMascotDye: Hashable, Sendable {
    /// Red, green and blue in sRGB, 0 to 1.
    typealias RGB = SIMD3<Double>

    let look: RafuMascotYarnLook
    /// The yarn colour of the theme, the middle and the end of the gradient.
    let stops: [RGB]
    let surface: RafuMascotSurface

    /// `nil` for the plain yarn. `base` is `RafuMascotColors.body`.
    init?(
        _ look: RafuMascotYarnLook, base: Color, theme: RafuTheme,
        on surface: RafuMascotSurface = .notch
    ) {
        guard look.channel != nil else { return nil }
        self.look = look
        stops = Self.stops(accent: Self.rgb(base), others: Self.others(of: theme))
        self.surface = surface
    }

    /// The colours of the code, in the order of their names.
    static func others(of theme: RafuTheme) -> [RGB] {
        theme.syntax.sorted { $0.key < $1.key }
            .compactMap { $0.value.color }
            .map { rgb(Color(rafuHex: $0)) }
    }

    static func rgb(_ color: Color) -> RGB {
        let plain = color.resolve(in: EnvironmentValues())
        let value = RGB(Double(plain.red), Double(plain.green), Double(plain.blue))
        return value.clamped(lowerBound: .zero, upperBound: .one)
    }

    // MARK: The three colours

    /// A colour that the gradient could have.
    private nonisolated struct Candidate {
        let color: OKLab
        /// Degrees from the accent, in the direction of the gradient.
        let away: Double
        let cost: Double
    }

    /// The accent and two more colours, which go one way round the colour wheel: the
    /// second about 55 degrees from the accent, the third about 115. Colours of the
    /// theme come first. The accent turned on the wheel fills in for a theme that
    /// has none there, and keeps the gradient away from a green in the middle.
    static func stops(accent: RGB, others: [RGB]) -> [RGB] {
        let start = OKLab(accent)
        // A grey accent has no hue.
        let hue = start.strength < 0.02 ? 290 : start.hue
        let startsGreen = isGreen(hue)
        let kept = others.filter { OKLab($0).strength > 0.07 }

        var best: (cost: Double, second: OKLab, third: OKLab)?
        for way in [1.0, -1.0] {
            let made = [60.0, 115.0].map { degrees in
                OKLab(
                    lightness: max(start.lightness, 0.68), strength: max(start.strength, 0.11),
                    hue: hue + way * degrees
                ).color
            }
            func candidate(_ color: RGB, cost: Double) -> Candidate {
                let value = OKLab(color)
                return Candidate(
                    color: value, away: turn(from: hue, to: value.hue) * way, cost: cost)
            }
            let pool =
                kept.map { candidate($0, cost: 0) } + made.map { candidate($0, cost: 25) }
            for second in pool where (25...110).contains(second.away) {
                for third in pool where (second.away + 25...175).contains(third.away) {
                    var cost = abs(second.away - 55) + abs(third.away - 115)
                    cost += second.cost + third.cost
                    if !startsGreen {
                        for other in [second, third] where isGreen(other.color.hue) {
                            cost += 150
                        }
                    }
                    if best.map({ cost < $0.cost }) ?? true {
                        best = (cost, second.color, third.color)
                    }
                }
            }
        }
        // The made colours are always a pair.
        guard let best else { return [accent, accent, accent] }
        // As light as the accent or a little lighter, and almost as strong.
        func fitted(_ found: OKLab) -> RGB {
            let light = max(found.lightness, start.lightness - 0.04)
            return OKLab(
                lightness: min(light, start.lightness + 0.10),
                strength: max(found.strength, 0.8 * start.strength), hue: found.hue
            ).color
        }
        return [accent, fitted(best.second), fitted(best.third)]
    }

    private static func isGreen(_ hue: Double) -> Bool { hue > 95 && hue < 175 }

    /// From -180 to 180 degrees.
    private static func turn(from: Double, to: Double) -> Double {
        let turn = (to - from + 180).truncatingRemainder(dividingBy: 360)
        return (turn < 0 ? turn + 360 : turn) - 180
    }

    // MARK: The gradient

    static let steps = 32

    /// `steps + 1` colours from the first to the third, mixed in OKLab. `white` is
    /// mixed in.
    static func gradient(_ stops: [RGB], white: Double = 0) -> [RGB] {
        let points = stops.map { OKLab($0) }
        return (0...steps).map { step in
            let place = 2 * Double(step) / Double(steps)
            let first = points[min(Int(place), 1)]
            let second = points[min(Int(place), 1) + 1]
            let part = place - Double(min(Int(place), 1))
            var mixed = first.mixed(with: second, by: part)
            // Half-way between two hues a mix is weaker. Keep it strong.
            let want = 0.86 * (first.strength + (second.strength - first.strength) * part)
            let now = mixed.strength
            if now > 0.02, now < want {
                mixed.a *= want / now
                mixed.b *= want / now
            }
            return mixed.mixed(with: .white, by: white).color
        }
    }

    /// The gradient in the light of the render, readable on the surface, in 256
    /// steps: one for each value of a dye map.
    nonisolated struct Ramps {
        let body: [SIMD3<Float>]
        let thread: [SIMD3<Float>]
        let rim: SIMD3<Float>
    }

    func ramps() -> Ramps {
        let rim = OKLab(stops[2]).mixed(with: .white, by: 0.5).color
        return Ramps(
            body: Self.fine(
                Self.gradient(stops).map { ready($0, RafuMascotLight.leastBallContrast) }),
            thread: Self.fine(
                Self.gradient(stops, white: 0.2).map {
                    ready($0, RafuMascotLight.leastThreadContrast)
                }),
            rim: ready(rim, RafuMascotLight.leastThreadContrast))
    }

    private func ready(_ color: RGB, _ contrast: Double) -> SIMD3<Float> {
        let plain = Color.Resolved(
            colorSpace: .sRGB, red: Float(color.x), green: Float(color.y), blue: Float(color.z))
        var lit = RafuMascotLight.readable(RafuMascotLight.lit(plain))
        if case .paper(let paper) = surface {
            lit = RafuMascotLight.onPaper(lit, luminance: paper, contrast: contrast)
        }
        return SIMD3(lit.red, lit.green, lit.blue)
            .clamped(lowerBound: .zero, upperBound: .one)
    }

    private static func fine(_ colors: [SIMD3<Float>]) -> [SIMD3<Float>] {
        (0...255).map { value in
            let place = Float(value) / 255 * Float(colors.count - 1)
            let index = min(Int(place), colors.count - 2)
            return colors[index] + (colors[index + 1] - colors[index]) * (place - Float(index))
        }
    }

    // MARK: The layers

    /// A grey layer in the colours of the gradient. `nil` for a layer that keeps its
    /// own colour. `map` is the dye map of the ball, pixel for pixel.
    func painted(
        _ layer: RafuMascotLayer, _ picture: CGImage, map: CGImage?, ramps: Ramps
    ) -> CGImage? {
        switch layer {
        case .ball, .ballSmall:
            guard let map, let channel = look.channel, map.width == picture.width,
                map.height == picture.height,
                let places = RafuMascotLight.channel(channel, of: map)
            else { return nil }
            let width = picture.width
            return RafuMascotLight.recolored(picture) { column, row in
                ramps.body[Int(places[row * width + column])]
            }
        case .antenna:
            // From the ball to its tip, which is the first row.
            let last = max(picture.height - 1, 1)
            return RafuMascotLight.recolored(picture) { _, row in
                ramps.thread[(last - row) * 255 / last]
            }
        case .tail:
            // There and back, one and a half times.
            let last = Double(max(picture.width - 1, 1))
            return RafuMascotLight.recolored(picture) { column, _ in
                let turn = (Double(column) / last * 3).truncatingRemainder(dividingBy: 2)
                return ramps.body[Int((1 - abs(turn - 1)) * 255)]
            }
        case .foot:
            let color = ramps.body[look == .threeYarns ? 128 : 255]
            return RafuMascotLight.recolored(picture) { _, _ in color }
        case .bead, .trail:
            return RafuMascotLight.recolored(picture) { _, _ in ramps.thread[255] }
        case .sparkleBig, .sparkleSmall:
            return RafuMascotLight.recolored(picture) { _, _ in ramps.rim }
        default: return nil
        }
    }
}

/// A colour as lightness and two colour axes that the eye sees as even steps (OKLab
/// by Björn Ottosson). A mix in it has no grey part between two colours.
nonisolated struct OKLab: Sendable {
    var lightness: Double
    var a: Double
    var b: Double

    init(lightness: Double, a: Double, b: Double) {
        self.lightness = lightness
        self.a = a
        self.b = b
    }

    /// `hue` is in degrees.
    init(lightness: Double, strength: Double, hue: Double) {
        let angle = hue * .pi / 180
        self.init(lightness: lightness, a: strength * cos(angle), b: strength * sin(angle))
    }

    init(_ color: SIMD3<Double>) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let light = SIMD3<Double>(linear(color.x), linear(color.y), linear(color.z))
        let cones = SIMD3<Double>(
            cbrt(Self.dot(Self.toCones[0], light)), cbrt(Self.dot(Self.toCones[1], light)),
            cbrt(Self.dot(Self.toCones[2], light)))
        self.init(
            lightness: Self.dot(Self.toAxes[0], cones), a: Self.dot(Self.toAxes[1], cones),
            b: Self.dot(Self.toAxes[2], cones))
    }

    private static let toCones: [SIMD3<Double>] = [
        [0.4122214708, 0.5363325363, 0.0514459929], [0.2119034982, 0.6806995451, 0.1073969566],
        [0.0883024619, 0.2817188376, 0.6299787005],
    ]
    private static let toAxes: [SIMD3<Double>] = [
        [0.2104542553, 0.7936177850, -0.0040720468],
        [1.9779984951, -2.4285922050, 0.4505937099],
        [0.0259040371, 0.7827717662, -0.8086757660],
    ]
    private static let fromAxes: [SIMD3<Double>] = [
        [1, 0.3963377774, 0.2158037573], [1, -0.1055613458, -0.0638541728],
        [1, -0.0894841775, -1.2914855480],
    ]
    private static let fromCones: [SIMD3<Double>] = [
        [4.0767416621, -3.3077115913, 0.2309699292],
        [-1.2684380046, 2.6097574011, -0.3413193965],
        [-0.0041960863, -0.7034186147, 1.7076147010],
    ]

    private static func dot(_ row: SIMD3<Double>, _ value: SIMD3<Double>) -> Double {
        (row * value).sum()
    }

    static let white = OKLab(lightness: 1, a: 0, b: 0)

    var strength: Double { (a * a + b * b).squareRoot() }

    /// 0 to 360 degrees.
    var hue: Double {
        let angle = atan2(b, a) * 180 / .pi
        return angle < 0 ? angle + 360 : angle
    }

    /// sRGB, 0 to 1. A colour that sRGB does not have goes to its edge.
    var color: SIMD3<Double> {
        let axes = SIMD3<Double>(lightness, a, b)
        let roots = SIMD3<Double>(
            Self.dot(Self.fromAxes[0], axes), Self.dot(Self.fromAxes[1], axes),
            Self.dot(Self.fromAxes[2], axes))
        let cones = roots * roots * roots
        func coded(_ row: SIMD3<Double>) -> Double {
            let value = min(max(Self.dot(row, cones), 0), 1)
            return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        return SIMD3<Double>(
            coded(Self.fromCones[0]), coded(Self.fromCones[1]), coded(Self.fromCones[2]))
    }

    func mixed(with other: OKLab, by part: Double) -> OKLab {
        OKLab(
            lightness: lightness + (other.lightness - lightness) * part,
            a: a + (other.a - a) * part, b: b + (other.b - b) * part)
    }
}
