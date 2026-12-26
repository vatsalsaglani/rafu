import RafuCore
import SwiftUI

// The drawn layers of Bent screen and Real frost.
//
// Core Animation has no layer for a gradient in a path of its own: SwiftUI then
// makes a bitmap of the whole card for each fill and each line. A gradient here
// is always a rectangle, cut with a mask, and a path always has one colour.
// The terminal itself has no mask: it ends above the curve
// (`CanvasCardMetrics.bentBodyInset`).

/// A card with a curved top and bottom edge and straight sides.
nonisolated struct CanvasBentOutline: InsettableShape {
    let bow: CGFloat
    /// The edges that curve. The header needs only the top one.
    var edges: Edge.Set = .vertical
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> CanvasBentOutline {
        var copy = self
        copy.inset += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let top = edges.contains(.top) ? bow : 0
        let bottom = edges.contains(.bottom) ? bow : 0
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY + top))
        path.addBow(from: r.minX, to: r.maxX, y: r.minY + top, height: -top)
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
        path.addBow(from: r.maxX, to: r.minX, y: r.maxY - bottom, height: bottom)
        path.closeSubpath()
        return path
    }
}

/// A band along the curved top or bottom edge.
nonisolated struct CanvasBentBand: Shape {
    let bow: CGFloat
    var edge = VerticalEdge.top
    let thickness: CGFloat

    func path(in rect: CGRect) -> Path {
        let isTop = edge == .top
        let height = isTop ? -bow : bow
        let outer = isTop ? rect.minY + bow : rect.maxY - bow
        let inner = outer + (isTop ? thickness : -thickness)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: outer))
        path.addBow(from: rect.minX, to: rect.maxX, y: outer, height: height)
        path.addLine(to: CGPoint(x: rect.maxX, y: inner))
        path.addBow(from: rect.maxX, to: rect.minX, y: inner, height: height)
        path.closeSubpath()
        return path
    }
}

nonisolated extension Path {
    /// A half ellipse from the current point at `from` to the point at `to`.
    mutating func addBow(
        from: CGFloat, to end: CGFloat, y: CGFloat, height: CGFloat
    ) {
        let k = 0.5523  // a quarter of an ellipse as one cubic curve
        let middle = (from + end) / 2
        let reach = (end - from) / 2
        addCurve(
            to: CGPoint(x: middle, y: y + height),
            control1: CGPoint(x: from, y: y + height * k),
            control2: CGPoint(x: middle - reach * k, y: y + height))
        addCurve(
            to: CGPoint(x: end, y: y),
            control1: CGPoint(x: middle + reach * k, y: y + height),
            control2: CGPoint(x: end, y: y + height * k))
    }
}

/// What cuts the content of a card. A bent card has the plain rectangle: its
/// content is inside the curve by itself, and a curve here is a mask over the
/// live terminal on each frame.
nonisolated struct CanvasCardClip: Shape {
    let radius: CGFloat
    let isBent: Bool

    func path(in rect: CGRect) -> Path {
        isBent ? Path(rect) : Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
    }
}

/// The region of a rectangle that is not in `insets`.
nonisolated struct CanvasMarginShape: Shape {
    let insets: EdgeInsets

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRect(
            CGRect(
                x: rect.minX + insets.leading, y: rect.minY + insets.top,
                width: max(0, rect.width - insets.leading - insets.trailing),
                height: max(0, rect.height - insets.top - insets.bottom)))
        return path
    }
}

/// The layers over the content of a card that has no keyboard focus.
struct CanvasCardGlass: View {
    let look: CanvasCardLook
    let style: AppearanceUnfocusedTerminals
    let palette: CanvasCardPalette
    let bow: CGFloat
    let width: Double
    let level: RafuMotionLevel

    var body: some View {
        switch style {
        case .flat: EmptyView()
        case .glassSlab:
            CanvasGlassSlab(opacity: look.slabOpacity, tint: palette.glass, level: level)
        case .bentScreen:
            // The outline changes at once and the shade fades, as in the
            // prototype.
            CanvasBentScreen(tint: palette.bent, bow: bow, width: width)
                .opacity(look.bentOpacity)
                .animation(
                    CanvasFocusMotion.animation(level, duration: 0.14), value: look.bentOpacity)
        case .realFrost:
            ZStack {
                CanvasGlassSlab(opacity: look.slabOpacity, tint: palette.glass, level: level)
                CanvasFrostSheen(opacity: look.frostOpacity, tint: palette.frost, level: level)
            }
        }
    }
}

nonisolated extension CanvasCardLook {
    var glassStrength: Double { isAwake ? 0.45 : 1 }
    var slabOpacity: Double { glass == .slab || glass == .movingFrost ? glassStrength : 0 }
    var bentOpacity: Double { glass == .bent ? glassStrength : 0 }
    var frostOpacity: Double { glass == .frost ? glassStrength : 0 }
}

/// Bent screen: shade at the sides and the light along the curve. Everything
/// ends at the curve; the text under it stays flat.
struct CanvasBentScreen: View {
    let tint: CanvasBentTint
    let bow: CGFloat
    let width: Double

    var body: some View {
        let lower = CanvasBentOutline(bow: bow, edges: .bottom)
        let vertical = tint.vertical
        let shade = vertical.shadeTone.color
        ZStack {
            // The header has its part behind its text (`CanvasCardHeaderFill`).
            VStack(spacing: 0) {
                Color.clear.frame(height: CanvasCardMetrics.bodyTop)
                ZStack {
                    LinearGradient(
                        stops: tint.stops(width: width), startPoint: .leading, endPoint: .trailing
                    ).clipShape(lower)
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(vertical.light), location: 0),
                            .init(color: .white.opacity(0), location: 0.18),
                            .init(color: shade.opacity(0), location: 0.75),
                            .init(color: shade.opacity(vertical.shade), location: 1),
                        ], startPoint: .top, endPoint: .bottom
                    ).clipShape(lower)
                }
            }
            CanvasBentBand(bow: bow, thickness: 1.5)
                .fill(.white.opacity(vertical.edgeTop)).padding(.top, 1)
            CanvasBentBand(bow: bow, edge: .bottom, thickness: 1.5)
                .fill(.black.opacity(tint.edgeBottom)).padding(.bottom, 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Real frost: a little light from above and a fine edge.
struct CanvasFrostSheen: View {
    let opacity: Double
    let tint: CanvasFrostTint
    let level: RafuMotionLevel

    var body: some View {
        let radius = CanvasCardMetrics.radius
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Color.clear.frame(height: CanvasCardMetrics.bodyTop)
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(tint.light), location: 0),
                        .init(color: .white.opacity(0), location: 0.18),
                    ], startPoint: .top, endPoint: .bottom)
            }
            RoundedRectangle(cornerRadius: radius - 1, style: .continuous)
                .strokeBorder(.white.opacity(tint.edgeSide), lineWidth: 1)
                .padding(1)
            Rectangle().fill(.white.opacity(tint.edgeTop - tint.edgeSide))
                .frame(height: 1)
                .padding(.horizontal, radius)
                .padding(.top, 1)
        }
        .opacity(opacity)
        .animation(CanvasFocusMotion.animation(level, duration: 0.14), value: opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Behind a card with Real frost: the blurred board, or the card's own colour
/// while something moves.
///
/// It must be outside the clip of the card, because a blur in a clipped view
/// sees only that view. It has no shadow: a shadow under a card that is not
/// opaque shows through it, and to cut it out costs a mask for each card.
struct CanvasCardFrost: View {
    @Environment(\.rafuTheme) private var theme
    let isMoving: Bool
    let level: RafuMotionLevel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CanvasCardMetrics.radius, style: .continuous)
        ZStack {
            if !isMoving {
                shape.fill(.ultraThinMaterial)
                    .environment(\.colorScheme, theme.isDark ? .dark : .light)
            }
            // At once when a movement starts, with a short fade at its end.
            shape.fill(theme.palette.editorBackground)
                .opacity(isMoving ? 1 : 0)
                .animation(
                    isMoving ? nil : CanvasFocusMotion.animation(level, duration: 0.14),
                    value: isMoving)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// The opacity of the background of a terminal card's content: below 1 on a
    /// card with Real frost. The card shell sets it, and each view in the card
    /// that would paint the terminal's background paints it with this opacity.
    @Entry var canvasTerminalOpacity = 1.0
}

nonisolated enum CanvasCardOverlap {
    /// Whether a part of `card` is above another card. `cards` is in the order
    /// of the board, from back to front. A frame is behind its members as the
    /// board is, thus it does not count.
    static func liesOverACard(_ card: CanvasCard, in cards: [CanvasCard]) -> Bool {
        let rect = card.rect.cgRect
        for other in cards {
            if other.id == card.id { return false }
            if !other.content.hasDerivedSize, other.rect.cgRect.intersects(rect) { return true }
        }
        return false
    }
}
