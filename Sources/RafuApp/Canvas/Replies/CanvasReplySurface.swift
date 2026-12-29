import SwiftUI

extension EnvironmentValues {
    /// The form of the surface of the replies. Only a test and a picture change it;
    /// the app changes `CanvasReplyGlass.standard`.
    @Entry var canvasReplyGlass = CanvasReplyGlass.standard
}

/// The surface of one slip or sheet: glass, a material, or solid. It is a view of
/// its own, so that a movement of the board runs only this body.
struct CanvasReplySurface: View {
    /// `pair`: messages between agents, with no colour of an agent.
    nonisolated enum Edge: Equatable, Sendable { case agent, pair, question, problem }

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.canvasReplyGlass) private var standard
    @Environment(\.rafuMotionLevel) private var level
    let tint: CanvasReplyTint
    var edge = Edge.agent
    let mode: CanvasReplyMode
    let radius: CGFloat
    let motion: CanvasBoardMotion
    /// One pass of light over a new object.
    var showsLight = false

    static let hasAppleGlass = if #available(macOS 26, *) { true } else { false }

    var body: some View {
        let form = CanvasReplyGlass.resolve(
            .init(
                hasAppleGlass: Self.hasAppleGlass, reduceTransparency: reduceTransparency,
                increaseContrast: contrast == .increased, movement: motion.movement, mode: mode),
            standard: standard)
        let isSolid = form == .solid
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            CanvasReplyShadow(shape: shape, isDark: theme.isDark, mode: mode)
            if !isSolid { glass(form, shape) }
            // At once when the board starts to move, with a short fade at its end.
            shape.fill(theme.palette.elevatedBackground)
                .opacity(isSolid ? 1 : 0)
                .animation(isSolid ? nil : level.once(.easeOut(duration: 0.2)), value: isSolid)
            if !isSolid, mode == .flow { light(shape) }
            if showsLight, !isSolid { CanvasReplyLightPass(shape: shape) }
            line(shape)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glass(_ form: CanvasReplyGlass.Form, _ shape: RoundedRectangle) -> some View {
        let fill = tint.fill
        let color = fill.tone.color.opacity(fill.opacity)
        if form == .apple, #available(macOS 26, *) {
            Color.clear.glassEffect(.regular.tint(color), in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .environment(\.colorScheme, theme.isDark ? .dark : .light)
            shape.fill(color)
        }
    }

    /// Light from above, and the bright line at the top edge.
    private func light(_ shape: RoundedRectangle) -> some View {
        let isDark = theme.isDark
        return ZStack {
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(isDark ? 0.12 : 0.46), location: 0),
                        .init(color: .white.opacity(isDark ? 0.03 : 0.18), location: 0.38),
                        .init(color: .white.opacity(isDark ? 0 : 0.08), location: 0.70),
                    ], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(.white.opacity(isDark ? 0.11 : 0.55), lineWidth: 1)
            shape.strokeBorder(.white.opacity(isDark ? 0.46 : 1), lineWidth: 1)
                .mask(alignment: .top) {
                    LinearGradient(
                        colors: [.white, .clear], startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: radius / 2)
                }
        }
    }

    private func line(_ shape: RoundedRectangle) -> some View {
        let palette = theme.palette
        let cards = CanvasCardPalette.of(theme)
        let isAgent = edge == .agent || edge == .pair
        let color =
            switch edge {
            case .agent, .pair: tint.agent.color
            case .question: cards.attention
            case .problem: cards.state(.failed)
            }
        let style: AnyShapeStyle
        if contrast == .increased {
            style = AnyShapeStyle(isAgent ? palette.textPrimary : color)
        } else {
            let quiet = palette.borderSubtle.mix(with: palette.borderStrong, by: 0.5)
            style = AnyShapeStyle(
                LinearGradient(
                    stops: edge == .pair
                        ? [.init(color: quiet, location: 0)]
                        : isAgent
                            ? [
                                .init(
                                    color: palette.borderSubtle.mix(with: color, by: 0.85),
                                    location: 0),
                                .init(color: quiet, location: 0.40),
                                .init(color: quiet, location: 0.64),
                                .init(
                                    color: palette.borderSubtle.mix(with: palette.accent, by: 0.65),
                                    location: 1),
                            ]
                            : [
                                .init(color: color, location: 0),
                                .init(
                                    color: palette.borderSubtle.mix(with: color, by: 0.45),
                                    location: 1),
                            ], startPoint: UnitPoint(x: 0, y: 0.3),
                    endPoint: UnitPoint(x: 1, y: 0.7)))
        }
        return shape.strokeBorder(style, lineWidth: contrast == .increased ? 1.5 : 1)
            .opacity(isAgent && mode == .flow && contrast != .increased ? 0.6 : 1)
    }
}

/// The shadow, only outside the shape: the glass would show it.
private struct CanvasReplyShadow: View {
    let shape: RoundedRectangle
    let isDark: Bool
    let mode: CanvasReplyMode

    private static let room: CGFloat = 72

    var body: some View {
        let color = isDark ? Color.black : Color(rafuHex: "#3C2D14")
        ZStack {
            if mode == .flow {
                // Smaller than the object, so a slip has only the near one.
                shape.fill(color).padding(18)
                    .shadow(color: color.opacity(isDark ? 0.6 : 0.34), radius: 23, y: 24)
                shape.fill(color).padding(5)
                    .shadow(color: color.opacity(isDark ? 0.35 : 0.2), radius: 6, y: 5)
            } else {
                shape.fill(color)
                    .shadow(color: color.opacity(isDark ? 0.45 : 0.18), radius: 14, y: 10)
            }
        }
        .mask {
            ZStack {
                Rectangle().padding(-Self.room)
                shape.blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }
}

/// It runs one time and then draws nothing.
private struct CanvasReplyLightPass: View {
    @State private var place = -0.7
    @State private var isDone = false
    let shape: RoundedRectangle

    var body: some View {
        if !isDone {
            shape.fill(
                LinearGradient(
                    colors: [.clear, .white.opacity(0.2), .clear],
                    startPoint: UnitPoint(x: place, y: 0.4),
                    endPoint: UnitPoint(x: place + 0.6, y: 0.6))
            )
            .onAppear {
                withAnimation(.timingCurve(0.3, 0.1, 0.2, 1, duration: 0.9)) {
                    place = 1.1
                } completion: {
                    isDone = true
                }
            }
        }
    }
}

/// The time that the front object stays, as a line that gets shorter. Core
/// Animation moves it, so no view runs while it does.
struct CanvasReplyTimeLine: NSViewRepresentable {
    let time: CanvasReplyBoard.ReadingTime
    let color: Color

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) { view.show(time, NSColor(color)) }

    final class Host: NSView {
        private let line = CALayer()
        private var time: CanvasReplyBoard.ReadingTime?
        /// The part of the time that is left, when the line last changed.
        private(set) var part = 0.0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            line.anchorPoint = CGPoint(x: 0, y: 0.5)
            line.cornerRadius = 1
            layer?.addSublayer(line)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            line.bounds = bounds
            line.position = CGPoint(x: bounds.minX, y: bounds.midY)
            CATransaction.commit()
        }

        func show(_ time: CanvasReplyBoard.ReadingTime, _ color: NSColor) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            line.backgroundColor = color.cgColor
            guard time != self.time else { return }
            self.time = time
            let left = time.remaining(at: Date())
            part = time.total > 0 ? left / time.total : 0
            line.removeAllAnimations()
            line.transform = CATransform3DMakeScale(part, 1, 1)
            guard time.runningSince != nil, left > 0 else { return }
            let motion = CABasicAnimation(keyPath: "transform.scale.x")
            motion.fromValue = part
            motion.toValue = 0
            motion.duration = left
            motion.fillMode = .forwards
            // The object goes away at the end.
            motion.isRemovedOnCompletion = false
            line.add(motion, forKey: "time")
        }
    }
}
