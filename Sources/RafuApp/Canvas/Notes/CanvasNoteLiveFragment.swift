import AppKit

/// Draws a rule, a picture, a table or the part of a box around one line.
nonisolated final class CanvasNoteLiveFragment: NSTextLayoutFragment {
    var decoration: CanvasNoteDecoration = .none
    var style: CanvasNoteEditStyle?
    /// Made on the main thread, because drawing makes no icon.
    var icons: [CanvasNoteIcon: NSImage] = [:]
    /// The paragraph spacing of the line: the space of the box or the picture.
    var space: CGFloat = 0
    /// The last line of the note, with no line break after it. TextKit gives
    /// no paragraph spacing to that line, so the space is a margin.
    var isUnterminated = false

    override var bottomMargin: CGFloat { isUnterminated ? space : super.bottomMargin }

    /// The lower edge of the line with its space, from the top of the fragment.
    /// After a line break at the end of the note, the fragment also has the
    /// empty line below, which is not a part of the picture or the box.
    var ownHeight: CGFloat {
        guard let last = textLineFragments.last(where: { $0.characterRange.length > 0 }) else {
            return layoutFragmentFrame.height
        }
        return last.typographicBounds.maxY + space
    }

    private var containerWidth: CGFloat {
        textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(
            CGRect(
                x: -layoutFragmentFrame.minX - 3, y: -7,
                width: max(containerWidth, layoutFragmentFrame.width) + 6,
                height: max(ownHeight, layoutFragmentFrame.height) + 8))
    }

    /// The icon of a callout, in the space at the left of its first line.
    static func iconFrame(isFirst: Bool) -> CGRect {
        CGRect(x: 9, y: isFirst ? 12 : 0, width: 20, height: 22)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        defer { super.draw(at: point, in: context) }
        guard let style else { return }
        // An indent moves the fragment; the box starts at the edge of the text.
        let area = CGRect(
            x: point.x - layoutFragmentFrame.minX, y: point.y, width: containerWidth,
            height: ownHeight)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        switch decoration {
        case .none: break
        case .rule:
            let strong = style.borderStrong
            let clear = strong.withAlphaComponent(0)
            NSGradient(
                colors: [clear, strong, strong, clear], atLocations: [0, 0.12, 0.88, 1],
                colorSpace: .sRGB)?
                .draw(
                    in: CGRect(x: area.minX, y: area.midY - 0.5, width: area.width, height: 1),
                    angle: 0)
        case .quote:
            style.accent.setFill()
            CGRect(x: area.minX + 1, y: area.minY, width: 2.5, height: area.height).fill()
        case .callout(let kind, let edge, let hasIcon):
            let color = style.callouts[kind] ?? style.info
            box(
                area, edge, radius: 9, fill: color.withAlphaComponent(0.10),
                line: [color, color.withAlphaComponent(0.18)])
            if hasIcon {
                let icon = Self.iconFrame(isFirst: edge.isFirst)
                    .offsetBy(dx: area.minX, dy: area.minY).insetBy(dx: 2.5, dy: 3.5)
                draw(kind == .note ? .note : (kind == .tip ? .tip : .warning), in: icon, color)
            }
        case .code(let edge, let language):
            box(area, edge, radius: 8, fill: style.elevated, line: [style.border, style.border])
            if let language {
                let label = NSAttributedString(
                    string: language,
                    attributes: [
                        .font: NSFont.rafuMonospaced(
                            ofSize: style.layout.body * 0.75, weight: .regular),
                        .foregroundColor: style.muted,
                    ])
                label.draw(at: CGPoint(x: area.maxX - label.size().width - 9, y: area.minY - 5))
            }
        case .separator(let columns, let isLast):
            table(area, columns, isHeader: false, isLast: isLast, hasCells: false)
        case .row(let columns, let isHeader, let isLast):
            table(area, columns, isHeader: isHeader, isLast: isLast, hasCells: true)
        case .picture(let image, let size, let caption): picture(image, size, caption, area)
        case .emptyFrame: emptyFrame(area)
        }
    }

    /// One slice of a box. The slices of the lines join, so only the first and
    /// the last one have corners.
    private func box(
        _ area: CGRect, _ edge: CanvasNoteLiveContext.Edge, radius: CGFloat, fill: NSColor,
        line: [NSColor]
    ) {
        guard let style else { return }
        let top = area.minY + (edge.isFirst ? 4 : -radius * 2)
        let bottom = area.maxY - (edge.isLast ? 4 : -radius * 2)
        let rect = CGRect(x: area.minX - 2, y: top, width: area.width + 2, height: bottom - top)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // Half a point more than the line, or a hair of light shows between two
        // slices at some zoom levels.
        CGRect(x: rect.minX, y: area.minY, width: rect.width, height: area.height).clip()
        let path = NSBezierPath(
            roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        style.background.setFill()
        path.fill()
        fill.setFill()
        path.fill()
        guard let outline = NSGraphicsContext.current?.cgContext else { return }
        outline.addPath(path.cgPath)
        outline.setLineWidth(1)
        outline.replacePathWithStrokedPath()
        outline.clip()
        NSGradient(colors: line, atLocations: [0, 0.55], colorSpace: .sRGB)?
            .draw(in: rect, angle: 0)
    }

    private func table(
        _ area: CGRect, _ columns: [CGFloat], isHeader: Bool, isLast: Bool, hasCells: Bool
    ) {
        guard let style, let width = columns.last else { return }
        let top = area.minY + (isHeader ? 6 : 0)
        let bottom = area.maxY - (isLast ? 6 : 0)
        let radius: CGFloat = 8
        let whole = CGRect(
            x: area.minX - 2, y: isHeader ? top : top - 2 * radius, width: width,
            height: (isLast ? bottom : bottom + 2 * radius) - (isHeader ? top : top - 2 * radius))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        CGRect(x: whole.minX, y: top, width: width, height: bottom - top).clip()
        let path = NSBezierPath(
            roundedRect: whole.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        if isHeader {
            style.elevated.setFill()
            path.fill()
        }
        style.border.setFill()
        if hasCells {
            for x in columns.dropFirst().dropLast() {
                CGRect(x: whole.minX + x - 1, y: top, width: 1, height: bottom - top).fill()
            }
            if !isLast {
                CGRect(x: whole.minX, y: bottom - 1, width: width, height: 1).fill()
            }
        }
        style.border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func picture(_ image: NSImage?, _ size: NSSize, _ caption: String, _ area: CGRect) {
        guard let style else { return }
        let gap = CanvasNoteDecoration.pictureGap
        let words = NSAttributedString(
            string: caption,
            attributes: [
                .font: CanvasNoteDecoration.captionFont(style.layout.body),
                .foregroundColor: style.secondary,
            ])
        let below = CanvasNoteDecoration.captionHeight(
            caption, width: size.width, body: style.layout.body)
        let frame = CGRect(
            x: area.minX, y: area.maxY - gap - below - size.height, width: size.width,
            height: size.height)
        if !caption.isEmpty {
            words.draw(
                with: CGRect(
                    x: frame.minX + 2, y: frame.maxY + 4, width: max(20, size.width - 4),
                    height: below), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        let path = NSBezierPath(
            roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if let image, image.size.width > 0 {
            // The card cuts a high picture at its top and bottom.
            let height = size.width * image.size.height / image.size.width
            image.draw(
                in: CGRect(
                    x: frame.minX, y: frame.midY - height / 2, width: size.width, height: height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            style.elevated.setFill()
            frame.fill()
            draw(
                .image, in: CGRect(x: frame.midX - 8, y: frame.midY - 8, width: 16, height: 16),
                style.muted)
        }
        NSGraphicsContext.restoreGraphicsState()
        style.border.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// The line around it goes from accent to violet in dashes.
    private func emptyFrame(_ area: CGRect) {
        guard let style else { return }
        let frame = CGRect(
            x: area.minX,
            y: area.maxY - CanvasNoteDecoration.frameHeight - CanvasNoteDecoration.pictureGap,
            width: area.width, height: CanvasNoteDecoration.frameHeight)
        let path = NSBezierPath(
            roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        path.lineWidth = 1
        for (color, phase) in [(style.accent, 0.0), (style.violet, 12.0)] {
            path.setLineDash([7, 17], count: 2, phase: 24 - phase)
            color.setStroke()
            path.stroke()
        }
        draw(
            .image, in: CGRect(x: frame.minX + 14, y: frame.midY - 7.5, width: 15, height: 15),
            style.secondary)
        let words = NSAttributedString(
            string: "Paste, drop or choose an image",
            attributes: [
                .font: NSFont.systemFont(ofSize: style.layout.body * 0.88),
                .foregroundColor: style.secondary,
            ])
        words.draw(at: CGPoint(x: frame.minX + 37, y: frame.midY - words.size().height / 2))
    }

    private func draw(_ icon: CanvasNoteIcon, in rect: CGRect, _ color: NSColor) {
        guard let image = icons[icon], let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        // A template image takes its colour from a layer.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(
            in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
            hints: nil)
        color.setFill()
        rect.fill(using: .sourceAtop)
        context.endTransparencyLayer()
    }
}
