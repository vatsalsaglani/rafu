import CoreGraphics

/// The scale and the place of the sample window in its box. Pure, so that the
/// drawing and the pointer use one rule.
nonisolated struct PreviewCamera: Equatable, Sendable {
    var scale: CGFloat
    var offset: CGSize

    /// The smallest Rafu window.
    static let window = CGSize(width: 774, height: 480)
    /// The space at an edge of the box.
    static let margin: CGFloat = 8
    /// A dragged window keeps this much in the box.
    static let grip: CGFloat = 48

    /// The whole window, or the window at actual size with `part` in the
    /// middle. A part that is larger than the box shows its start.
    static func showing(
        _ part: CGRect?, zoom: CustomizePreviewZoom, in box: CGSize
    ) -> PreviewCamera {
        let whole = min(
            1, (box.width - 2 * margin) / window.width, (box.height - 2 * margin) / window.height)
        let scale = zoom == .wholeWindow ? max(0.05, whole) : 1
        func place(_ length: CGFloat, _ box: CGFloat, start: CGFloat?, size: CGFloat) -> CGFloat {
            let shown = length * scale
            guard shown > box - 2 * margin else { return (box - shown) / 2 }
            let wanted =
                if let start {
                    size * scale > box - 28
                        ? 14 - start * scale : box / 2 - (start + size / 2) * scale
                } else {
                    margin
                }
            return max(box - shown - margin, min(margin, wanted))
        }
        return PreviewCamera(
            scale: scale,
            offset: CGSize(
                width: place(
                    window.width, box.width, start: part?.minX, size: part?.width ?? 0),
                height: place(
                    window.height, box.height, start: part?.minY, size: part?.height ?? 0)))
    }

    /// The camera after the user moved the window by `distance`.
    func moved(by distance: CGSize, in box: CGSize) -> PreviewCamera {
        func limit(_ value: CGFloat, _ length: CGFloat, _ box: CGFloat) -> CGFloat {
            min(max(value, Self.grip - length * scale), box - Self.grip)
        }
        return PreviewCamera(
            scale: scale,
            offset: CGSize(
                width: limit(offset.width + distance.width, Self.window.width, box.width),
                height: limit(offset.height + distance.height, Self.window.height, box.height)))
    }

    /// A point of the box in the points of the sample window.
    func windowPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - offset.width) / scale, y: (point.y - offset.height) / scale)
    }

    func boxRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX * scale + offset.width, y: rect.minY * scale + offset.height,
            width: rect.width * scale, height: rect.height * scale)
    }
}
