import AppKit
import RafuCore
import SwiftUI

// The drawn layers of a card. None of them takes a click, moves at rest,
// makes a picture of the content or masks it.

/// Light and shade over a card that has no keyboard focus: the Glass slab.
/// Gradients and two lines, with no bitmap (`CanvasCardBoardTests.bitmaps`). The light behind the header is in
/// `CanvasCardHeaderFill`.
struct CanvasGlassSlab: View {
    let glass: CanvasCardLook.Glass
    let tint: CanvasGlassTint
    let level: RafuMotionLevel

    private static let rimWidth: CGFloat = 13

    var body: some View {
        let shade = tint.shadeTone.color
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(height: CanvasCardMetrics.bodyTop)
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(tint.light), location: 0),
                        .init(color: .white.opacity(0), location: 0.30),
                        .init(color: shade.opacity(0), location: 0.34),
                        .init(color: shade.opacity(tint.shade), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }
            HStack(spacing: 0) {
                rim(shade, from: .trailing, to: .leading).frame(width: Self.rimWidth)
                Spacer(minLength: 0)
                rim(shade, from: .leading, to: .trailing).frame(width: Self.rimWidth)
            }
            // Only the last points are dark: no text is there.
            rim(shade, from: .top, to: .bottom).frame(height: 7)
                .frame(maxHeight: .infinity, alignment: .bottom)
            // One colour: a stroke with a gradient makes a bitmap of the size of
            // the card. The bright line at the top is a layer of its own.
            RoundedRectangle(cornerRadius: CanvasCardMetrics.radius - 1, style: .continuous)
                .strokeBorder(.white.opacity(tint.edgeSide), lineWidth: 1)
                .padding(1)
            Rectangle().fill(.white.opacity(tint.edgeTop - tint.edgeSide))
                .frame(height: 1)
                .padding(.horizontal, CanvasCardMetrics.radius)
                .padding(.top, 1)
        }
        .opacity(Self.opacity(glass))
        .animation(CanvasFocusMotion.animation(level, duration: 0.14), value: glass)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func opacity(_ glass: CanvasCardLook.Glass) -> Double {
        switch glass {
        case .none: 0
        case .slab: 1
        case .awake: 0.45
        }
    }

    private func rim(_ shade: Color, from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        LinearGradient(
            colors: [shade.opacity(0), shade.opacity(tint.rim * 0.6)], startPoint: start,
            endPoint: end)
    }
}

/// What lies behind the text of a header: the light of the slab and the wash
/// of the state colour.
struct CanvasCardHeaderFill: View {
    let look: CanvasCardLook
    let status: AgentCardStatus?
    let palette: CanvasCardPalette
    let level: RafuMotionLevel

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.glass.headerTop.color, palette.glass.headerBottom.color],
                startPoint: .top, endPoint: .bottom
            )
            .opacity(CanvasGlassSlab.opacity(look.glass))
            .animation(CanvasFocusMotion.animation(level, duration: 0.14), value: look.glass)
            if look.tintsHeader, let status {
                LinearGradient(
                    colors: [palette.state(status).opacity(0.11), .clear], startPoint: .top,
                    endPoint: .bottom)
            }
            if look.border == .attention {
                // The amber light at the top of a card that waits for the user.
                LinearGradient(
                    colors: [palette.attention.opacity(0.24), .clear], startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.55))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// State edge: a thin line on the top edge. The glyph and the word say the
/// same, so the colour is never alone.
struct CanvasCardStateEdge: View {
    let status: AgentCardStatus
    let cli: ConductorCLIID?
    let palette: CanvasCardPalette

    var body: some View {
        let isQuiet = status == .stopped || status == .inactive
        LinearGradient(
            stops: [
                .init(color: palette.state(status), location: 0),
                .init(color: palette.edgeMiddle(status, cli), location: 0.45),
                .init(color: palette.edgeMiddle(status, cli).opacity(0), location: 0.92),
            ], startPoint: .leading, endPoint: .trailing
        )
        // The border covers the first point.
        .frame(height: 3)
        .opacity(isQuiet ? 0.45 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The one line around a card.
struct CanvasCardBorder: View {
    let look: CanvasCardLook
    let status: AgentCardStatus?
    let cli: ConductorCLIID?
    let palette: CanvasCardPalette
    let increaseContrast: Bool
    let strongBorder: Color
    var radius = CanvasCardMetrics.radius
    /// One screen point, in the units of the card. A far card has its line in
    /// screen points: a line of the card itself is too thin to see there.
    var unit: CGFloat = 1

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(color, lineWidth: width * unit)
            .background {
                if look.border == .attention, !increaseContrast {
                    // A soft ring outside the card, as light from the edge.
                    RoundedRectangle(
                        cornerRadius: radius + 3 * unit, style: .continuous
                    )
                    .strokeBorder(palette.attention.opacity(0.13), lineWidth: 3 * unit)
                    .padding(-3 * unit)
                }
            }
            // Fun mode: one stitch when a long turn ends.
            .canvasTurnStitch(status: status, radius: radius, unit: unit)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var width: CGFloat {
        switch look.border {
        case .rest, .hover, .state:
            unit == 1 ? CanvasCardMetrics.line : CanvasCardMetrics.strongLine
        case .selected, .focused, .attention:
            increaseContrast ? 2.5 : CanvasCardMetrics.strongLine
        }
    }

    private var color: Color {
        switch look.border {
        case .focused:
            switch look.focusEffect {
            case .none: palette.accent
            case .glow: palette.glowBorder(cli)
            case .halo: palette.haloBorder(cli)
            }
        case .selected: palette.accent
        case .attention: increaseContrast ? palette.attention : palette.attentionBorder
        case .state: increaseContrast ? strongBorder : palette.border(of: status, isFar: unit != 1)
        case .hover: increaseContrast ? strongBorder : palette.hoverBorder
        case .rest: increaseContrast ? strongBorder : palette.restBorder
        }
    }
}

/// Glow and Spotlight, behind the focused card.
struct CanvasCardFocusEffect: View {
    let effect: CanvasCardLook.FocusEffect
    let cli: ConductorCLIID?
    let palette: CanvasCardPalette
    let level: RafuMotionLevel

    var body: some View {
        ZStack {
            // Mounted only on the focused card: a blur for each card of a
            // board is a cost on each pan frame.
            if effect == .glow {
                glow.transition(.opacity)
            } else if effect == .halo {
                halo.transition(.opacity)
            }
        }
        .animation(CanvasFocusMotion.animation(level, duration: 0.15), value: effect)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var glow: some View {
        let radius = CanvasCardMetrics.radius
        return ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(palette.agent(cli))
                .shadow(color: palette.agent(cli).opacity(0.55), radius: 20, y: 14)
                .padding(8)
            RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
                .fill(palette.accent.opacity(0.13))
                .padding(-4)
        }
    }

    private var halo: some View {
        EllipticalGradient(
            colors: [palette.agent(cli).opacity(0.26), palette.agent(cli).opacity(0)],
            center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5
        )
        .padding(-70)
    }
}

/// Spotlight on another card. The board colour lies over this one, so the
/// card stays opaque and no card shows through it.
struct CanvasCardDim: View {
    @Environment(\.rafuTheme) private var theme
    let isDimmed: Bool
    let level: RafuMotionLevel
    /// The part of a dimmed card that stays.
    static let kept = 0.32

    var body: some View {
        RoundedRectangle(cornerRadius: CanvasCardMetrics.radius, style: .continuous)
            .fill(theme.palette.editorBackground)
            .opacity(isDimmed ? 1 - Self.kept : 0)
            .animation(CanvasFocusMotion.animation(level, duration: 0.20), value: isDimmed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Dims the links of a board while Spotlight is on a card.
    func canvasSpotlightDim(_ board: CanvasBoardState) -> some View {
        modifier(CanvasSpotlightDim(board: board))
    }
}

private struct CanvasSpotlightDim: ViewModifier {
    @Environment(\.canvasCardAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuMotionLevel) private var level
    let board: CanvasBoardState

    func body(content: Content) -> some View {
        let dims =
            appearance.focus == .spotlight && contrast != .increased && board.contentIsActive
            && board.focusedCardID != nil
        content
            .opacity(dims ? CanvasCardDim.kept : 1)
            .animation(CanvasFocusMotion.animation(level, duration: 0.20), value: dims)
    }
}

/// The fade of a focus change. The border never fades. A change that a key
/// made shows at once.
enum CanvasFocusMotion {
    #if DEBUG
        /// Only the picture tests change it, to draw the middle of a fade.
        static var slowdown = 1.0
    #endif

    static func animation(_ level: RafuMotionLevel, duration: Double) -> Animation? {
        // Only the type is read: other properties raise for a touch.
        let isKey = NSApp?.currentEvent?.type == .keyDown
        #if DEBUG
            let duration = duration * slowdown
        #endif
        return resolve(level, duration: duration, isKeyboard: isKey)
    }

    nonisolated static func resolve(_ level: RafuMotionLevel, duration: Double, isKeyboard: Bool)
        -> Animation?
    {
        isKeyboard || level != .full ? nil : .easeOut(duration: duration)
    }
}

/// The marks of a selected card: a quarter arc outside each corner. They are
/// also the sign for the resize zone under the pointer.
nonisolated struct CanvasCornerMark: Shape {
    let edges: CanvasResizeEdges
    static let side: CGFloat = 11
    static let gap: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        let radius = CanvasCardMetrics.radius + Self.gap
        let isLeft = edges.contains(.left)
        let isTop = edges.contains(.top)
        // Only the part of the arc in the 11 pt square of the prototype.
        let center = CGPoint(
            x: isLeft ? radius : rect.width - radius, y: isTop ? radius : rect.height - radius)
        let first = Angle.degrees(isLeft ? (isTop ? 180 : 90) : (isTop ? 270 : 0))
        let cut = Angle.radians(acos(Double((radius - Self.side) / radius)))
        var path = Path()
        path.addArc(
            center: center, radius: radius, startAngle: first + .degrees(90) - cut,
            endAngle: first + cut, clockwise: false)
        return path
    }
}
