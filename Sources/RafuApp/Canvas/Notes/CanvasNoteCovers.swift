import RafuCore
import SwiftUI

/// The covers that Rafu draws in the colours of the theme. The name is saved
/// with the card, not in the Markdown.
nonisolated enum CanvasNoteCover: String, CaseIterable, Sendable {
    case thread, dusk, field, stitch, weave, yarn, paper, grid, contour, dawn, ink, mist

    var title: String { rawValue.capitalized }
}

/// The band at the top of a note: a drawn cover, or a picture file of the
/// workspace. `CanvasCard.noteCover` holds `value`.
nonisolated enum CanvasNoteCoverChoice: Equatable, Sendable {
    case drawn(CanvasNoteCover)
    /// A path in the workspace, as `CanvasCardContent.image` has it.
    case picture(String)

    private static let filePrefix = "file:"
    /// The value comes from a file, so its length has a limit.
    static let maximumBytes = 512

    /// Nil for no cover, a name from a newer Rafu, and a path that leaves the
    /// workspace.
    init?(value: String?) {
        guard let value, value.utf8.count <= Self.maximumBytes else { return nil }
        if value.hasPrefix(Self.filePrefix) {
            self.init(file: String(value.dropFirst(Self.filePrefix.count)))
        } else if let cover = CanvasNoteCover(rawValue: value) {
            self = .drawn(cover)
        } else {
            return nil
        }
    }

    init?(card: CanvasCard) { self.init(value: card.noteCover) }

    init?(file path: String) {
        guard CanvasCardContent.validRelativePath(path),
            path.utf8.count + Self.filePrefix.utf8.count <= Self.maximumBytes
        else { return nil }
        self = .picture(path)
    }

    var value: String {
        switch self {
        case .drawn(let cover): cover.rawValue
        case .picture(let path): Self.filePrefix + path
        }
    }

    var picture: CanvasNotePicture? {
        guard case .picture(let path) = self else { return nil }
        return CanvasNotePicture(path: CanvasNotePicture.target(ofFile: path))
    }
}

/// The cover at the size that it gets.
struct CanvasNoteCoverView: View {
    @Environment(\.rafuTheme) private var theme
    let cover: CanvasNoteCoverChoice
    let images: CanvasNotePictureImages

    /// A band is wide, so it needs more pixels than a picture in a full note.
    static let minimumPixels = 768

    var body: some View {
        switch cover {
        case .drawn(let drawn): CanvasNoteCoverBand(cover: drawn)
        case .picture:
            if let picture = cover.picture { band(picture) }
        }
    }

    private func band(_ picture: CanvasNotePicture) -> some View {
        Rectangle().fill(theme.palette.hover)
            .overlay {
                if let image = images.image(for: picture) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .accessibilityHidden(true)
                } else if images.failed.contains(picture.path) {
                    ViewThatFits(in: .vertical) {
                        Label {
                            Text("The cover picture is not in the workspace")
                        } icon: {
                            CanvasNoteIconView(icon: .image)
                        }
                        .font(.rafu(11))
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(1)
                        Color.clear
                    }
                }
            }
            .clipped()
            .task(id: picture.path) {
                _ = images.image(
                    for: picture, isNeeded: true, minimumPixels: Self.minimumPixels)
            }
    }
}

/// One drawn cover. It follows the theme, and it is the same for each draw.
struct CanvasNoteCoverBand: View {
    @Environment(\.rafuTheme) private var theme
    let cover: CanvasNoteCover

    var body: some View {
        let palette = theme.palette
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            CanvasNoteCoverDrawing(palette: palette, context: context, size: size).draw(cover)
        }
        .accessibilityHidden(true)
    }
}

private struct CanvasNoteCoverDrawing {
    let palette: RafuThemePalette
    let context: GraphicsContext
    let size: CGSize

    func draw(_ cover: CanvasNoteCover) {
        switch cover {
        case .thread: thread()
        case .dusk:
            ground([palette.violet, palette.info])
            glow(
                palette.remoteIndicator, at: CGPoint(x: 0.85, y: 0),
                radius: CGSize(width: 1.2, height: 1.6), end: 0.60)
        case .field:
            ground([palette.accent, palette.warning])
            glow(
                palette.success, at: CGPoint(x: 0.1, y: 1),
                radius: CGSize(width: 0.9, height: 1.8), end: 0.62)
        case .stitch: stitch()
        case .weave: weave()
        case .yarn: yarn()
        case .paper: paper()
        case .grid: grid()
        case .contour: contour()
        case .dawn: dawn()
        case .ink: ink()
        case .mist: mist()
        }
    }

    // MARK: Covers

    private func thread() {
        ground(
            stops: [
                .init(color: palette.accent, location: 0),
                .init(color: palette.violet, location: 0.58),
                .init(color: palette.info, location: 1),
            ], angle: 110)
        // A light line of 1 pt after each 9 pt, at 115 degrees.
        let angle = 115 * CGFloat.pi / 180
        let direction = CGVector(dx: sin(angle), dy: -cos(angle))
        let length = abs(size.width * direction.dx) + abs(size.height * direction.dy)
        var lines = Path()
        for step in stride(from: 9.5, to: length, by: 10) {
            let offset = step - length / 2
            let point = CGPoint(
                x: size.width / 2 + direction.dx * offset,
                y: size.height / 2 + direction.dy * offset)
            let reach = size.width + size.height
            lines.move(
                to: CGPoint(x: point.x - direction.dy * reach, y: point.y + direction.dx * reach))
            lines.addLine(
                to: CGPoint(x: point.x + direction.dy * reach, y: point.y - direction.dx * reach))
        }
        context.stroke(lines, with: .color(.white.opacity(0.10)), lineWidth: 1)
    }

    /// Two rows of running stitch.
    private func stitch() {
        ground([palette.violet, palette.accent], angle: 100)
        let dash = unit * 0.2
        for (row, y) in [0.34, 0.68].enumerated() {
            var seam = Path()
            seam.move(to: CGPoint(x: 0, y: y * size.height))
            seam.addLine(to: CGPoint(x: size.width, y: y * size.height))
            context.stroke(
                seam, with: .color(.white.opacity(row == 0 ? 0.62 : 0.36)),
                style: StrokeStyle(
                    lineWidth: max(1, unit * 0.045), lineCap: .round,
                    dash: [dash, dash * 0.8], dashPhase: row == 0 ? 0 : dash * 0.9))
        }
    }

    /// Bands that go over and under each other.
    private func weave() {
        ground([palette.info, palette.success], angle: 100)
        let cell = unit / 3
        var across = Path()
        var down = Path()
        for column in 0...Int(size.width / cell) {
            for row in 0..<3 {
                let box = CGRect(
                    x: CGFloat(column) * cell, y: CGFloat(row) * size.height / 3, width: cell,
                    height: size.height / 3)
                if (column + row).isMultiple(of: 2) {
                    across.addRoundedRect(
                        in: box.insetBy(dx: -cell * 0.06, dy: box.height * 0.16),
                        cornerSize: CGSize(width: 2, height: 2))
                } else {
                    down.addRoundedRect(
                        in: box.insetBy(dx: cell * 0.16, dy: -box.height * 0.06),
                        cornerSize: CGSize(width: 2, height: 2))
                }
            }
        }
        context.fill(across, with: .color(.white.opacity(0.24)))
        context.fill(down, with: .color(.black.opacity(0.14)))
    }

    /// A ball of yarn with its loose end.
    private func yarn() {
        ground([palette.warning, palette.accent], angle: 100)
        let radius = unit * 0.62
        let center = CGPoint(x: size.width * 0.8, y: size.height * 0.62)
        var end = Path()
        end.move(to: CGPoint(x: 0, y: size.height * 0.5))
        end.addCurve(
            to: CGPoint(x: center.x, y: center.y + radius),
            control1: CGPoint(x: size.width * 0.3, y: -size.height * 0.5),
            control2: CGPoint(x: size.width * 0.45, y: size.height * 1.7))
        let line = StrokeStyle(lineWidth: max(1, unit * 0.045), lineCap: .round)
        context.stroke(end, with: .color(.white.opacity(0.55)), style: line)
        let ball = Path(
            ellipseIn: CGRect(
                x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        context.fill(ball, with: .color(palette.violet))
        var strands = Path()
        for step in -3...3 {
            let shift = CGFloat(step) * radius * 0.3
            strands.move(to: CGPoint(x: center.x + shift - radius, y: center.y + radius * 0.7))
            strands.addQuadCurve(
                to: CGPoint(x: center.x + shift + radius, y: center.y - radius * 0.7),
                control: CGPoint(x: center.x + shift - radius * 0.2, y: center.y - radius * 0.7))
        }
        var inside = context
        inside.clip(to: ball)
        inside.stroke(strands, with: .color(.white.opacity(0.42)), style: line)
    }

    /// A ruled page.
    private func paper() {
        ground(
            [
                palette.elevatedBackground.mix(with: palette.warning, by: 0.16),
                palette.elevatedBackground.mix(with: palette.accent, by: 0.24),
            ], angle: 100)
        var lines = Path()
        for step in 1..<5 {
            let y = CGFloat(step) * size.height / 5
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(lines, with: .color(palette.info.opacity(0.42)), lineWidth: 1)
        var margin = Path()
        margin.move(to: CGPoint(x: unit * 0.5, y: 0))
        margin.addLine(to: CGPoint(x: unit * 0.5, y: size.height))
        context.stroke(margin, with: .color(palette.error.opacity(0.6)), lineWidth: 1)
    }

    /// A drawing board.
    private func grid() {
        ground([palette.info, palette.violet], angle: 120)
        let cell = unit / 5
        var lines = Path()
        for x in stride(from: cell, to: size.width, by: cell) {
            lines.move(to: CGPoint(x: x, y: 0))
            lines.addLine(to: CGPoint(x: x, y: size.height))
        }
        for y in stride(from: cell, to: size.height, by: cell) {
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(lines, with: .color(.white.opacity(0.17)), lineWidth: 1)
        context.fill(
            Path(
                CGRect(
                    x: (size.width * 0.7 / cell).rounded() * cell, y: cell, width: 3 * cell,
                    height: 2 * cell)), with: .color(.white.opacity(0.24)))
    }

    /// The height lines of a map.
    private func contour() {
        ground([palette.success, palette.remoteIndicator], angle: 100)
        for (place, count) in [(CGPoint(x: 0.72, y: 0.7), 6), (CGPoint(x: 0.16, y: 0.1), 4)] {
            for ring in 1...count {
                let reach = CGFloat(ring) * unit * 0.24
                let box = CGRect(
                    x: place.x * size.width - reach * 1.9 + CGFloat(ring) * unit * 0.05,
                    y: place.y * size.height - reach, width: reach * 3.8, height: reach * 2)
                context.stroke(
                    Path(ellipseIn: box), with: .color(.white.opacity(0.36 - Double(ring) * 0.035)),
                    lineWidth: max(1, unit * 0.02))
            }
        }
    }

    /// The sun behind a hill.
    private func dawn() {
        ground([palette.violet, palette.error, palette.warning], angle: 180)
        let radius = unit * 0.42
        context.fill(
            Path(
                ellipseIn: CGRect(
                    x: size.width * 0.7 - radius, y: size.height * 0.72 - radius,
                    width: 2 * radius, height: 2 * radius)), with: .color(.white.opacity(0.72)))
        hill(from: 0.86, bend: 0.5, to: 0.8, palette.violet.mix(with: .black, by: 0.4))
    }

    /// Drops of ink in dark water.
    private func ink() {
        let deep = palette.info.mix(with: .black, by: 0.7)
        ground([deep, palette.violet.mix(with: .black, by: 0.62)], angle: 100)
        for (x, y, share, light) in [
            (0.2, 0.9, 0.8, 0.5), (0.52, 0.1, 0.5, 0.38), (0.84, 0.7, 0.66, 0.6),
        ] {
            glow(
                (light > 0.5 ? palette.accent : palette.info).opacity(light),
                at: CGPoint(x: x, y: y),
                radius: CGSize(width: share * unit * 2 / size.width, height: share * 2),
                end: 0.9)
        }
    }

    /// Hills that go away in the mist.
    private func mist() {
        ground(
            [
                palette.editorBackground.mix(with: palette.info, by: 0.42),
                palette.editorBackground.mix(with: palette.remoteIndicator, by: 0.36),
            ], angle: 100)
        for (start, bend, end, share) in [
            (0.42, 0.0, 0.5, 0.24), (0.62, 0.95, 0.5, 0.34), (0.9, 0.5, 0.78, 0.5),
        ] {
            hill(from: start, bend: bend, to: end, palette.info.opacity(share))
        }
    }

    // MARK: Parts

    /// The height, or less for a tall and narrow area.
    private var unit: CGFloat { max(3, min(size.height, size.width)) }

    private func ground(_ colors: [Color], angle: CGFloat = 100) {
        ground(
            stops: colors.enumerated().map {
                .init(color: $1, location: CGFloat($0) / CGFloat(max(1, colors.count - 1)))
            }, angle: angle)
    }

    /// A CSS gradient at an angle.
    private func ground(stops: [Gradient.Stop], angle degrees: CGFloat) {
        let angle = degrees * .pi / 180
        let direction = CGVector(dx: sin(angle), dy: -cos(angle))
        let half = (abs(size.width * direction.dx) + abs(size.height * direction.dy)) / 2
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(stops: stops),
                startPoint: CGPoint(
                    x: size.width / 2 - direction.dx * half,
                    y: size.height / 2 - direction.dy * half),
                endPoint: CGPoint(
                    x: size.width / 2 + direction.dx * half,
                    y: size.height / 2 + direction.dy * half)))
    }

    /// An ellipse of light, as `radial-gradient(120% 160% at 85% 0%, …)`.
    private func glow(_ color: Color, at place: CGPoint, radius: CGSize, end: CGFloat) {
        var context = context
        let width = radius.width * size.width
        let height = radius.height * size.height
        guard width > 0, height > 0 else { return }
        context.translateBy(x: place.x * size.width, y: place.y * size.height)
        context.scaleBy(x: 1, y: height / width)
        context.fill(
            Path(CGRect(x: -4 * width, y: -4 * width, width: 8 * width, height: 8 * width)),
            with: .radialGradient(
                Gradient(colors: [color, color.opacity(0)]), center: .zero, startRadius: 0,
                endRadius: width * end))
    }

    /// The numbers are parts of the height.
    private func hill(from start: CGFloat, bend: CGFloat, to end: CGFloat, _ color: Color) {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: start * size.height))
        path.addQuadCurve(
            to: CGPoint(x: size.width, y: end * size.height),
            control: CGPoint(x: size.width * 0.45, y: bend * size.height))
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }
}
