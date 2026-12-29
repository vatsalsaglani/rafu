import SwiftUI

/// The small line icons of the views: one for each kind, and the ones of the
/// two buttons in the title line. They are drawn on a grid of 16 units.
nonisolated enum ChatViewIcon: Hashable, Sendable {
    case facts, tests, steps, files, compare, chart, timeline, choice, link
    case source, copy, tilde
    /// A rich view, one that is gone, and an answer that goes to the message field.
    case view, gone, toField
    /// One file of the project.
    case file
    /// For content that is not one of the nine kinds.
    case system(String)
}

struct ChatViewIconImage: View {
    let icon: ChatViewIcon
    let size: CGFloat
    var lineWidth: CGFloat = 1.6

    var body: some View {
        if case .system(let name) = icon {
            Image(systemName: name)
                .resizable().scaledToFit()
                .frame(width: size, height: size)
        } else {
            ChatViewIconShape(icon: icon)
                .stroke(
                    style: .init(
                        lineWidth: lineWidth * size / 16, lineCap: .round, lineJoin: .round)
                )
                .frame(width: size, height: size)
        }
    }
}

nonisolated struct ChatViewIconShape: Shape {
    let icon: ChatViewIcon

    func path(in rect: CGRect) -> Path {
        drawing.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / 16, y: rect.height / 16))
    }

    private var drawing: Path {
        var path = Path()
        func line(_ points: (CGFloat, CGFloat)..., isClosed: Bool = false) {
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            if isClosed { path.closeSubpath() }
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            path.addEllipse(
                in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            path.addRoundedRect(
                in: CGRect(x: x, y: y, width: width, height: height),
                cornerSize: CGSize(width: 1.5, height: 1.5))
        }
        switch icon {
        case .facts:
            for y in [4.5, 8, 11.5] {
                line((3, y), (6, y))
                line((8.5, y), (13, y))
            }
        case .tests:
            line((6, 2.5), (10, 2.5))
            line(
                (6.8, 2.5), (6.8, 6.2), (3.4, 12), (3.5, 13.1), (4.3, 13.5), (11.7, 13.5),
                (12.5, 13.1), (12.6, 12), (9.2, 6.2), (9.2, 2.5))
            line((5.3, 9.5), (10.7, 9.5))
        case .steps:
            circle(4, 4, 1.5)
            circle(4, 12, 1.5)
            line((4, 5.5), (4, 10.5))
            line((8, 4), (13, 4))
            line((8, 12), (13, 12))
        case .files:
            line(
                (9, 2.5), (4.5, 2.5), (3.5, 3.5), (3.5, 12.5), (4.5, 13.5), (11, 13.5),
                (12, 12.5), (12, 5.5), isClosed: true)
            line((9, 2.5), (9, 5.5), (12, 5.5))
            line((6, 9), (10, 9))
            line((8, 7), (8, 11))
        case .compare:
            box(2, 3, 12, 10)
            line((2, 6.5), (14, 6.5))
            line((6.5, 3), (6.5, 13))
        case .chart:
            line((3, 3), (3, 13), (13, 13))
            line((5.8, 10.5), (5.8, 8))
            line((8.5, 10.5), (8.5, 5))
            line((11.2, 10.5), (11.2, 6.8))
        case .timeline:
            line((2, 8), (14, 8))
            circle(5, 8, 1.6)
            circle(11, 8, 1.6)
            line((5, 6.4), (5, 4))
            line((11, 9.6), (11, 12))
        case .choice:
            line((8, 13.5), (8, 9), (4, 5), (4, 2.8))
            line((8, 9), (12, 5), (12, 2.8))
            line((4, 5), (1.8, 5))
            line((12, 5), (14.2, 5))
        case .link:
            path.move(to: CGPoint(x: 7, y: 9))
            path.addQuadCurve(to: CGPoint(x: 10.5, y: 9), control: CGPoint(x: 8.75, y: 10.6))
            path.addArc(
                center: CGPoint(x: 10.75, y: 5.25), radius: 2.475, startAngle: .degrees(45),
                endAngle: .degrees(-135), clockwise: true)
            path.addLine(to: CGPoint(x: 8.3, y: 4.2))
            path.move(to: CGPoint(x: 9, y: 7))
            path.addQuadCurve(to: CGPoint(x: 5.5, y: 7), control: CGPoint(x: 7.25, y: 5.4))
            path.addArc(
                center: CGPoint(x: 5.25, y: 10.75), radius: 2.475, startAngle: .degrees(-135),
                endAngle: .degrees(-315), clockwise: true)
            path.addLine(to: CGPoint(x: 7.7, y: 11.8))
        case .source:
            line((5.5, 4.5), (2, 8), (5.5, 11.5))
            line((10.5, 4.5), (14, 8), (10.5, 11.5))
        case .copy:
            box(5.5, 5.5, 8, 8)
            line(
                (10.5, 5.5), (10.5, 4), (10, 2.9), (9, 2.5), (4, 2.5), (2.9, 2.9), (2.5, 4),
                (2.5, 9), (2.9, 10.1), (4, 10.5), (5.5, 10.5))
        case .file:
            line(
                (9, 2.5), (4.5, 2.5), (3.5, 3.5), (3.5, 12.5), (4.5, 13.5), (11, 13.5),
                (12, 12.5), (12, 5.5), isClosed: true)
            line((9, 2.5), (9, 5.5), (12, 5.5))
        case .view:
            box(2, 2.5, 12, 11)
            line((2, 6), (14, 6))
            line((6.5, 6), (6.5, 13.5))
        case .gone:
            box(2, 2.5, 12, 11)
            line((6, 6.5), (10, 10.5))
            line((10, 6.5), (6, 10.5))
        case .toField:
            box(2, 9.5, 12, 4)
            line((8, 2), (8, 7))
            line((6, 5.2), (8, 7.2), (10, 5.2))
        case .tilde:
            path.move(to: CGPoint(x: 3, y: 9))
            path.addCurve(
                to: CGPoint(x: 8, y: 8), control1: CGPoint(x: 4.2, y: 6.4),
                control2: CGPoint(x: 5.8, y: 6.4))
            path.addCurve(
                to: CGPoint(x: 13, y: 7), control1: CGPoint(x: 10.2, y: 9.6),
                control2: CGPoint(x: 11.8, y: 9.6))
        case .system:
            break
        }
        return path
    }
}
