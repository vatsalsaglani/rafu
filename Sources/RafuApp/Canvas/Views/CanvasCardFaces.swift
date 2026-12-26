import RafuCore
import SwiftUI

/// A terminal card with nothing to show: a picture, what happened, and the
/// next step.
struct CanvasCardFace<Actions: View>: View {
    enum Art: Equatable { case pocket, warning }

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuWindowSurface) private var windowSurface
    let art: Art
    let title: String
    var detail: String?
    var lines = 2
    @ViewBuilder let actions: Actions

    var body: some View {
        // The smallest card has no room for the picture.
        ViewThatFits(in: .vertical) {
            content(showsArt: true)
            content(showsArt: false)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(windowSurface.fill(theme.palette.editorBackground, .cardContent))
    }

    private func content(showsArt: Bool) -> some View {
        VStack(spacing: 6) {
            if art == .warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.rafu(22))
                    .foregroundStyle(CanvasCardPalette.of(theme).state(.failed))
                    .accessibilityHidden(true)
            } else if showsArt {
                CanvasPocketArt(theme: theme).frame(width: 118, height: 88)
            }
            Text(title).font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .padding(.top, 2)
            if let detail, !detail.isEmpty {
                Text(detail).font(.rafu(11.5)).foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(lines).multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
            actions.padding(.top, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The start of a terminal that ended, below the text it left.
struct CanvasCardStrip<Actions: View>: View {
    @Environment(\.rafuTheme) private var theme
    let symbol: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(text).font(.rafu(11.5)).foregroundStyle(theme.palette.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 6))
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(theme.palette.elevatedBackground)
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(theme.palette.textPrimary.opacity(0.06))
        }
        .padding(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
    }
}

/// "Resume", "Start", "Restart" or "Show Here": the one button with a word.
struct CanvasCardMainButton: View {
    let title: String
    var symbol: String? = "play.fill"
    /// The full name for the tooltip and VoiceOver.
    let name: String
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.rafu(9.5, weight: .semibold)) }
                Text(title)
            }
            .lineLimit(1)
            .fixedSize()
        }
        .buttonStyle(RafuProminentButtonStyle(compact: true))
        .help(help ?? name)
        .accessibilityLabel(name)
    }
}

/// The pocket of a card that stopped: a paper with a square, the thread
/// sprite asleep, and a stitched pocket. A still picture in theme colours,
/// drawn in the 240 by 180 space of its design.
///
/// The pocket of an empty Ensemble has a terminal, a note and a web page.
struct CanvasPocketArt: View {
    enum Papers { case terminal, board }

    let theme: RafuTheme
    var papers = Papers.terminal
    /// The papers of a board rise one time, 0 to 1 for each one.
    var rise: [Double] = [1, 1, 1]

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 240, proxy.size.height / 180)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in back(context) }
                if papers == .board {
                    ForEach(0..<3, id: \.self) { index in
                        Canvas { context, _ in paper(index, context) }
                            .opacity(rise[index])
                            .offset(y: 16 * (1 - rise[index]))
                    }
                }
                sprite.offset(x: 30, y: 37)
                Canvas { context, _ in front(context) }
            }
            .frame(width: 240, height: 180, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// The sprite of the app. With a card that stopped it sleeps.
    private var sprite: some View {
        RafuMascotArtwork(
            mood: .idle, colors: RafuMascotColors(theme: theme), size: 42,
            blink: papers == .terminal ? 0.001 : 1
        )
        .overlay { if papers == .terminal { CanvasMascotShutEyes(size: 42) } }
    }

    private func back(_ context: GraphicsContext) {
        let palette = theme.palette
        let line = palette.borderSubtle.mix(with: palette.borderStrong, by: 0.55)
        context.fill(
            Path(ellipseIn: CGRect(x: 34, y: 162, width: 172, height: 12)),
            with: .color(.black.opacity(0.16)))
        let board = Path(
            roundedRect: CGRect(x: 38, y: 40, width: 164, height: 116), cornerRadius: 13)
        context.fill(board, with: .color(palette.appBackground.mix(with: .black, by: 0.2)))
        context.stroke(board, with: .color(palette.borderSubtle))
        guard papers == .terminal else { return }

        var paper = context
        paper.translateBy(x: 112, y: 86)
        paper.rotate(by: .degrees(-3))
        paper.translateBy(x: -112, y: -86)
        let sheet = Path(
            roundedRect: CGRect(x: 66, y: 36, width: 92, height: 84), cornerRadius: 7)
        paper.fill(sheet, with: .color(palette.elevatedBackground))
        paper.fill(
            UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7)
                .path(in: CGRect(x: 66, y: 36, width: 92, height: 15)),
            with: .color(palette.hover))
        paper.stroke(sheet, with: .color(line))
        paper.stroke(
            Path(roundedRect: CGRect(x: 73, y: 40, width: 7, height: 7), cornerRadius: 1.5),
            with: .color(palette.textMuted), lineWidth: 1.5)
        for (x, y, width) in [(85.0, 42.0, 40.0), (74, 60, 62), (74, 69, 44)] {
            paper.fill(
                Path(roundedRect: CGRect(x: x, y: y, width: width, height: 3.2), cornerRadius: 1.6),
                with: .color(palette.borderSubtle))
        }
    }

    /// One paper of an empty Ensemble.
    private func paper(_ index: Int, _ context: GraphicsContext) {
        let palette = theme.palette
        let cards = CanvasCardPalette.of(theme)
        let edge = palette.borderSubtle.mix(with: palette.borderStrong, by: 0.55)
        var context = context
        func turn(_ degrees: Double, _ x: Double, _ y: Double) {
            context.translateBy(x: x, y: y)
            context.rotate(by: .degrees(degrees))
            context.translateBy(x: -x, y: -y)
        }
        func bar(_ x: Double, _ y: Double, _ width: Double, _ color: Color? = nil) {
            context.fill(
                Path(roundedRect: CGRect(x: x, y: y, width: width, height: 3.2), cornerRadius: 1.6),
                with: .color(color ?? palette.borderSubtle))
        }
        func sheet(_ rect: CGRect, _ radius: Double, _ fill: Color) {
            let path = Path(roundedRect: rect, cornerRadius: radius)
            context.fill(path, with: .color(fill))
            context.stroke(path, with: .color(edge))
        }
        switch index {
        case 0:
            turn(-7, 100, 76)
            sheet(CGRect(x: 60, y: 22, width: 80, height: 94), 7, palette.elevatedBackground)
            context.fill(
                UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7)
                    .path(in: CGRect(x: 60, y: 22, width: 80, height: 14)),
                with: .color(palette.hover))
            context.fill(
                Path(ellipseIn: CGRect(x: 65.8, y: 25.8, width: 6.4, height: 6.4)),
                with: .color(cards.agent(.claudeCode)))
            bar(76, 27.5, 34)
            var prompt = Path()
            prompt.addLines([CGPoint(x: 68, y: 47), CGPoint(x: 73, y: 51), CGPoint(x: 68, y: 55)])
            context.stroke(
                prompt, with: .color(palette.accent),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            bar(78, 49.5, 40, palette.borderStrong)
            bar(68, 60, 58)
            bar(68, 68, 46)
        case 1:
            turn(4, 142, 76)
            sheet(CGRect(x: 108, y: 28, width: 66, height: 88), 7, palette.editorBackground)
            for (y, width, isDone) in [(38.0, 36.0, true), (50, 30, true), (62, 38, false)] {
                let box = Path(
                    roundedRect: CGRect(x: 116, y: y, width: 7, height: 7), cornerRadius: 2)
                if isDone {
                    context.fill(box, with: .color(palette.accent))
                } else {
                    context.stroke(box, with: .color(palette.borderStrong))
                }
                bar(127, y + 2, width)
            }
        default:
            turn(11, 176, 84)
            sheet(CGRect(x: 150, y: 46, width: 52, height: 70), 6, palette.elevatedBackground)
            var globe = Path()
            globe.move(to: CGPoint(x: 167, y: 66))
            globe.addLine(to: CGPoint(x: 185, y: 66))
            for side in [1.0, -1] {
                globe.move(to: CGPoint(x: 176, y: 57))
                globe.addCurve(
                    to: CGPoint(x: 176, y: 75), control1: CGPoint(x: 176 + 4 * side, y: 61),
                    control2: CGPoint(x: 176 + 4 * side, y: 71))
            }
            context.stroke(
                Path(ellipseIn: CGRect(x: 167, y: 57, width: 18, height: 18)),
                with: .color(palette.info), lineWidth: 1.6)
            context.stroke(globe, with: .color(palette.info), lineWidth: 1.3)
        }
    }

    private func front(_ context: GraphicsContext) {
        let palette = theme.palette
        let pocket = Self.pocket(inset: 0)
        context.fill(
            pocket,
            with: .linearGradient(
                Gradient(colors: [
                    palette.elevatedBackground.opacity(0.80),
                    palette.elevatedBackground.opacity(0.97),
                ]), startPoint: CGPoint(x: 0, y: 73), endPoint: CGPoint(x: 0, y: 154)))
        context.stroke(
            pocket,
            with: .color(palette.borderSubtle.mix(with: palette.borderStrong, by: 0.45)))
        context.stroke(
            Self.pocket(inset: 6), with: .color(palette.accent.opacity(0.8)),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [5, 5]))
    }

    /// The front of the pocket, with its cut at the top. The seam is the same
    /// shape, 6 points inside.
    private static func pocket(inset: CGFloat) -> Path {
        let left = 32 + inset
        let right = 208 - inset
        let bottom = 154 - inset
        let top = 73 + inset
        let shoulder = 94 + inset
        let radius = 13 - inset * 0.6
        var path = Path()
        path.move(to: CGPoint(x: left, y: top + radius))
        path.addQuadCurve(
            to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
        path.addLine(to: CGPoint(x: 105 - inset / 2, y: top))
        path.addQuadCurve(
            to: CGPoint(x: 117 - inset / 2, y: top + 7),
            control: CGPoint(x: 113 - inset / 2, y: top))
        path.addLine(to: CGPoint(x: 122 - inset / 2, y: shoulder - 6))
        path.addQuadCurve(
            to: CGPoint(x: 133, y: shoulder), control: CGPoint(x: 126, y: shoulder))
        path.addLine(to: CGPoint(x: right - radius, y: shoulder))
        path.addQuadCurve(
            to: CGPoint(x: right, y: shoulder + radius), control: CGPoint(x: right, y: shoulder))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addQuadCurve(
            to: CGPoint(x: right - radius, y: bottom), control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addQuadCurve(
            to: CGPoint(x: left, y: bottom - radius), control: CGPoint(x: left, y: bottom))
        path.closeSubpath()
        return path
    }
}
