import AppKit

/// The text view of a note. It gives the text the space of `CanvasNoteLayout`
/// and tells `CanvasNoteTools` where the pointer is. The text itself, its
/// undo steps and its styles belong to `CanvasNoteBuffer`.
final class CanvasNoteTextView: NSTextView {
    weak var tools: CanvasNoteTools?

    var noteLayout = CanvasNoteLayout(.card) {
        didSet { if noteLayout != oldValue { fitContainer() } }
    }

    private var sideSpace: CGFloat {
        max(0, (frame.width - CanvasNoteLayout.maximumWidth) / 2)
    }

    override var textContainerOrigin: NSPoint {
        NSPoint(x: sideSpace + noteLayout.leading, y: noteLayout.top)
    }

    /// The text container has its own width: the space at the left has the
    /// block handle, and the text stays at most 720 points wide.
    func fitContainer() {
        textContainerInset = NSSize(width: 0, height: (noteLayout.top + noteLayout.bottom) / 2)
        let width = frame.width - 2 * sideSpace - noteLayout.leading - noteLayout.trailing
        let size = NSSize(width: max(20, width), height: .greatestFiniteMagnitude)
        if textContainer?.size != size { textContainer?.size = size }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitContainer()
    }

    // MARK: Places of blocks

    /// The rectangle of whole lines, in this view.
    func frame(of range: NSRange) -> CGRect? {
        var result: CGRect?
        eachFragment(in: range) { result = result?.union($0) ?? $0 }
        return result
    }

    /// The first line of text at `offset`.
    func firstLine(at offset: Int) -> CGRect? {
        var result: CGRect?
        eachFragment(in: NSRange(location: offset, length: 0)) { result = result ?? $0 }
        return result
    }

    private func eachFragment(in range: NSRange, _ body: (CGRect) -> Void) {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
            let start = content.location(
                content.documentRange.location, offsetBy: range.location)
        else { return }
        let end = NSMaxRange(range)
        // Without the layout of the text above, a frame is only an estimate.
        if let last = content.location(start, offsetBy: range.length),
            let above = NSTextRange(location: content.documentRange.location, end: last)
        {
            layout.ensureLayout(for: above)
        }
        let origin = textContainerOrigin
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let offset = content.offset(
                from: content.documentRange.location, to: fragment.rangeInElement.location)
            guard offset <= max(end - 1, range.location) else { return false }
            let frame = fragment.layoutFragmentFrame
            for line in range.length == 0
                ? Array(fragment.textLineFragments.prefix(1)) : fragment.textLineFragments
            {
                body(
                    line.typographicBounds.offsetBy(
                        dx: frame.minX + origin.x, dy: frame.minY + origin.y))
            }
            return range.length > 0
        }
    }

    /// The offset of the text line at a height in this view.
    func offset(atHeight y: CGFloat) -> Int? {
        guard let layout = textLayoutManager, let content = layout.textContentManager,
            let fragment = layout.textLayoutFragment(
                for: CGPoint(x: 0, y: y - textContainerOrigin.y))
        else { return nil }
        return content.offset(
            from: content.documentRange.location, to: fragment.rangeInElement.location)
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard !trackingAreas.contains(where: { $0.userInfo?["note"] != nil }) else { return }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: ["note": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        tools?.pointerMoved(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        tools?.pointerLeft()
    }

    /// `super` returns when the button goes up, so the selection is complete.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        tools?.refreshBar()
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { tools?.closeAll() }
        return resigned
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { tools?.closeAll() }
    }
}

/// The six dots beside the block with the pointer.
final class CanvasNoteGrip: NSView {
    weak var tools: CanvasNoteTools?
    var color = NSColor.secondaryLabelColor
    var hoverColor = NSColor.labelColor
    var fill = NSColor.clear
    private var isHovering = false { didSet { needsDisplay = true } }
    private var start: NSPoint?
    private var isDragging = false

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 20))
        toolTip = CanvasNoteGripDots.help
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Block menu")
        setAccessibilityHelp(CanvasNoteGripDots.help)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        if isHovering {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        (isHovering ? hoverColor : color).setFill()
        for x in [3.0, 7.0] {
            for y in [3.0, 7.0, 11.0] {
                NSBezierPath(
                    ovalIn: NSRect(x: 3 + x - 1.1, y: 3 + y - 1.1, width: 2.2, height: 2.2)
                ).fill()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(
            NSTrackingArea(
                rect: .zero,
                options: [
                    .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect,
                ],
                owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = event.locationInWindow
        if !isDragging {
            guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
            isDragging = true
            tools?.beginDrag()
        }
        superview?.autoscroll(with: event)
        if let superview { tools?.drag(to: superview.convert(point, from: nil).y) }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging { tools?.endDrag() } else { tools?.showGripMenu() }
        start = nil
        isDragging = false
    }

    override func accessibilityPerformPress() -> Bool {
        tools?.showGripMenu()
        return true
    }
}

/// Where the dragged block lands.
final class CanvasNoteDropLineView: NSView {
    private let gradient = CAGradientLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.cornerRadius = 1
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(at frame: NSRect, colors: [NSColor]) {
        self.frame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.colors = colors.map(\.cgColor)
        gradient.frame = bounds
        CATransaction.commit()
        isHidden = false
    }
}
