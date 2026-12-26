import AppKit
import RafuCore
import SwiftUI

/// The thread mascot on the card of the agent that gets the message. A view of
/// its own: it alone reads who has the mascot, and only the small modifier
/// below reads the viewport. A card never runs for it.
struct CanvasMascotLayer: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let field: CanvasMessageFieldState
    var services: EnsembleChatServices = .shared

    @Environment(\.rafuMotionLevel) private var level
    @Environment(CanvasCardStandIns.self) private var standIns: CanvasCardStandIns?
    @State private var motion = CanvasMascotMotion.hop(1)
    /// Rises by one for each motion, so a whole number is the pose at rest.
    @State private var progress = 0.0

    var body: some View {
        let rule = rule
        CanvasMascotFigure(mood: rule?.mood ?? .asleep)
            .opacity(rule == nil ? 0 : 1)
            .modifier(
                CanvasMascotPlace(
                    board: board, card: rule?.card, motion: motion, progress: progress)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(rule == nil)
            .accessibilityLabel("Rafu")
            .accessibilityValue(rule.map { value($0) } ?? "")
            .onChange(of: rule) { old, new in
                let isKeyboard = NSApp?.currentEvent?.type == .keyDown
                guard
                    let next = CanvasMascotMotion.resolve(
                        from: old, to: new, level: level,
                        isKeyboard: isKeyboard)
                else { return }
                start(next)
            }
    }

    private var rule: CanvasMascotRule? {
        if let standIns {
            // The live preview has no field with a choice in it.
            return CanvasMascotRule.resolve(
                messaged: field.messagedCard ?? board.focusedCardID,
                agents: CanvasMessageFieldAgents.samples(on: board, standIns))
        }
        return CanvasMascotRule.resolve(
            messaged: field.messagedCard,
            agents: services.directory?.agents(on: board, session: session) ?? [])
    }

    private func value(_ rule: CanvasMascotRule) -> String {
        let title = board.cards.first { $0.id == rule.card }?.title ?? ""
        return "\(title): \(rule.mood.word)"
    }

    private func start(_ next: CanvasMascotMotion) {
        motion = next
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { progress = progress.rounded(.down) }
        withAnimation(.linear(duration: next.duration * Self.slowdown)) { progress += 1 }
    }

    #if DEBUG
        /// Only the picture tests change it, to draw the middle of a walk.
        static var slowdown = 1.0
    #else
        static let slowdown = 1.0
    #endif
}

/// Puts the figure on the top edge of its card. It is the only part that runs
/// on a frame of a pan or a zoom, as `CanvasCardPlacement` does for a card.
private struct CanvasMascotPlace: ViewModifier {
    let board: CanvasBoardState
    let card: CanvasCardID?
    let motion: CanvasMascotMotion
    let progress: Double

    func body(content: Content) -> some View {
        let rect =
            card.flatMap { id in
                board.liveGeometry.rect(for: id) ?? board.cards.first { $0.id == id }?.rect
            } ?? CanvasRect(x: 0, y: 0, width: 0, height: 0)
        content.modifier(
            CanvasMascotStep(
                rect: rect, motion: motion, progress: progress, zoom: board.viewport.scale,
                x: board.viewport.x, y: board.viewport.y))
    }
}

/// The figure at one moment. The card is not part of the animation, so the
/// mascot never flies from one card to another; it follows the glide of the
/// board as the cards do.
private struct CanvasMascotStep: ViewModifier, Animatable {
    let rect: CanvasRect
    let motion: CanvasMascotMotion
    var progress: Double
    var zoom: Double
    var x: Double
    var y: Double

    var animatableData:
        AnimatablePair<Double, AnimatablePair<Double, AnimatablePair<Double, Double>>>
    {
        get { .init(progress, .init(zoom, .init(x, y))) }
        set {
            progress = newValue.first
            zoom = newValue.second.first
            x = newValue.second.second.first
            y = newValue.second.second.second
        }
    }

    func body(content: Content) -> some View {
        let part = progress - progress.rounded(.down)
        let pose = part == 0 ? .rest : motion.pose(at: part)
        let scale = CanvasMascotMetrics.scale(zoom: zoom) * zoom
        let left =
            CanvasMascotMetrics.restOffset(cardWidth: rect.width)
            - pose.way * CanvasMascotMetrics.walkLength(cardWidth: rect.width)
        let feet = CGPoint(
            x: (rect.x + left + CanvasMascotMetrics.size / 2) * zoom + x,
            y: (rect.y + CanvasMascotMetrics.overlap) * zoom + y)
        content
            .frame(width: CanvasMascotMetrics.size, height: CanvasMascotMetrics.size)
            .offset(y: -pose.lift)
            .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
            .scaleEffect(scale, anchor: .bottom)
            .offset(x: feet.x - CanvasMascotMetrics.size / 2, y: feet.y - CanvasMascotMetrics.size)
            .allowsHitTesting(false)
    }
}

/// The drawing of the notch mascot, in one still pose.
struct CanvasMascotFigure: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let mood: CanvasMascotMood
    var size: CGFloat = CanvasMascotMetrics.size

    var body: some View {
        RafuMascotArtwork(
            mood: mood.pose, colors: RafuMascotColors(theme: theme), size: size,
            outlined: contrast == .increased, blink: mood == .asleep ? 0.001 : 1
        )
        .overlay { if mood == .asleep { CanvasMascotShutEyes(size: size) } }
    }
}

/// The shut eyes of a mascot that sleeps, in the 512-point space of the art.
struct CanvasMascotShutEyes: View {
    let size: CGFloat

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: size / 512, y: size / 512)
            for x in [170.0, 294] {
                var eye = Path()
                eye.move(to: CGPoint(x: x, y: 300))
                eye.addCurve(
                    to: CGPoint(x: x + 48, y: 300), control1: CGPoint(x: x + 6, y: 318),
                    control2: CGPoint(x: x + 42, y: 318))
                context.stroke(
                    eye, with: .color(RafuMascotColors.inkMid),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
