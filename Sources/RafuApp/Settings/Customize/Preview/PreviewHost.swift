import SwiftUI

/// The live preview: a sample Rafu window from the app's own views.
struct CustomizeLivePreview: CustomizePreview {
    let look: CustomizePreviewLook
    @Binding var state: CustomizePreviewState
    /// Another window uses the preview with its own sample.
    var makeSample: @MainActor () -> PreviewSample = { PreviewSample() }
    @Environment(\.rafuTheme) private var theme

    init(look: CustomizePreviewLook, state: Binding<CustomizePreviewState>) {
        self.look = look
        _state = state
    }

    var body: some View {
        PreviewHost(
            input: PreviewInput(
                theme: theme, look: look, scene: state.scene, zoom: state.zoom,
                target: state.target, serial: state.serial),
            makeSample: makeSample,
            pick: { state.pick($0) },
            report: { if state.fit != $0 { state.fit = $0 } })
    }
}

private struct PreviewHost: NSViewRepresentable {
    let input: PreviewInput
    let makeSample: @MainActor () -> PreviewSample
    let pick: (RafuPreviewPart) -> Void
    let report: (PreviewFit?) -> Void

    func makeNSView(context: Context) -> PreviewHostView {
        PreviewHostView(input: input, makeSample: makeSample, pick: pick, report: report)
    }

    func updateNSView(_ view: PreviewHostView, context: Context) {
        view.pick = pick
        view.report = report
        view.show(input)
    }

    static func dismantleNSView(_ view: PreviewHostView, coordinator: ()) { view.release() }
}

/// Holds the sample window while a person can see it. The pointer and the arrow
/// keys move the window; a click gives the part below the pointer. No event, no
/// focus and no VoiceOver cursor gets to the views inside.
final class PreviewHostView: NSView {
    private(set) var sample: PreviewSample?
    private var hosting: InertHostingView?
    private var model: PreviewStageModel?
    private var input: PreviewInput
    private let makeSample: @MainActor () -> PreviewSample
    var pick: (RafuPreviewPart) -> Void
    var report: (PreviewFit?) -> Void

    /// Differs for each request to build, so that an old one does nothing.
    private var buildRequest = 0
    private var measuring: Task<Void, Never>?
    private var drag: (start: CGPoint, pan: CGSize, isMoving: Bool)?

    init(
        input: PreviewInput,
        makeSample: @escaping @MainActor () -> PreviewSample = { PreviewSample() },
        pick: @escaping (RafuPreviewPart) -> Void = { _ in },
        report: @escaping (PreviewFit?) -> Void = { _ in }
    ) {
        self.input = input
        self.makeSample = makeSample
        self.pick = pick
        self.report = report
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Life

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        for name in [
            NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification,
            NSWindow.didChangeOcclusionStateNotification,
        ] { center.removeObserver(self, name: name, object: nil) }
        guard let window else { return release() }
        center.addObserver(
            self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification,
            object: window)
        for name in [
            NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification,
        ] {
            center.addObserver(self, selector: #selector(windowShows), name: name, object: window)
        }
        buildSoon()
    }

    override func viewDidHide() {
        super.viewDidHide()
        release()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        buildSoon()
    }

    @objc private func windowWillClose() { release() }

    /// Settings keeps its window: it can open again with the same views.
    @objc private func windowShows() {
        if window?.isVisible == true { buildSoon() }
    }

    /// The page draws first; the sample window comes in the next turn.
    private func buildSoon() {
        guard sample == nil else { return }
        buildRequest += 1
        let request = buildRequest
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.buildRequest == request else { return }
                self.build()
            }
        }
    }

    func build() {
        guard sample == nil, window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let sample = makeSample()
        sample.show(input.scene, values: input.look.values)
        let model = PreviewStageModel(input: input)
        let hosting = InertHostingView(rootView: PreviewStage(model: model, sample: sample))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = bounds
        hosting.appearance = appearance(of: input.theme)
        addSubview(hosting)
        self.sample = sample
        self.model = model
        self.hosting = hosting
        measureSoon()
    }

    /// The sample goes at once, not with the window.
    func release() {
        buildRequest += 1
        measuring?.cancel()
        hosting?.removeFromSuperview()
        hosting = nil
        model = nil
        sample = nil
    }

    // MARK: Values

    func show(_ input: PreviewInput) {
        guard input != self.input else { return }
        let old = self.input
        self.input = input
        describe()
        guard let model, let sample, let hosting else { return }
        if old.serial != input.serial || old.zoom != input.zoom {
            model.isDirect = false
            model.pan = .zero
        }
        sample.show(input.scene, values: input.look.values)
        if old.theme.isDark != input.theme.isDark {
            hosting.appearance = appearance(of: input.theme)
        }
        model.input = input
        measureSoon()
    }

    private func appearance(of theme: RafuTheme) -> NSAppearance? {
        NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
    }

    private func describe() {
        setAccessibilityLabel("Preview of a Rafu window, \(input.scene.title)")
        setAccessibilityHelp("The arrow keys move the preview.")
    }

    // MARK: What fits

    /// After the layout, and again when the list has its new rows.
    private func measureSoon() {
        measuring?.cancel()
        measuring = Task { [weak self] in
            for wait in [Duration.zero, .milliseconds(150)] {
                guard (try? await Task.sleep(for: wait)) != nil else { return }
                self?.measure()
            }
        }
    }

    private func measure() {
        guard let hosting, sample?.session.showsSidebarPane == true else { return report(nil) }
        hosting.layoutSubtreeIfNeeded()
        guard let table = Self.table(in: hosting), let scroll = table.enclosingScrollView else {
            return report(nil)
        }
        report(
            PreviewFit(
                listSize: scroll.contentView.bounds.size, rows: PreviewFiles.rows,
                rowHeight: table.numberOfRows > 0 ? table.rect(ofRow: 0).height : 0,
                scale: input.look.values.interfaceTextSize.scale))
    }

    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap(table(in:)).first
    }

    // MARK: Pointer

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        drag = (convert(event.locationInWindow, from: nil), model?.pan ?? .zero, false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let distance = CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y)
        guard drag.isMoving || abs(distance.width) + abs(distance.height) >= 4 else { return }
        self.drag?.isMoving = true
        NSCursor.closedHand.set()
        move(
            to: CGSize(
                width: drag.pan.width + distance.width, height: drag.pan.height + distance.height))
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil }
        guard let drag else { return }
        if drag.isMoving {
            NSCursor.openHand.set()
        } else if let part = part(at: drag.start) {
            pick(part)
        }
    }

    /// The smallest part below a point: a card, and not the board behind it.
    func part(at point: CGPoint) -> RafuPreviewPart? {
        guard let sample else { return nil }
        let place = camera.windowPoint(point)
        return RafuPreviewPart.allCases
            .compactMap { part in sample.place(of: part).map { (part, $0) } }
            .filter { $0.1.contains(place) }
            .min { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    private var camera: PreviewCamera {
        let part = input.target?.previewPart.flatMap { sample?.place(of: $0) }
        return PreviewCamera.showing(part, zoom: input.zoom, in: bounds.size)
            .moved(by: model?.pan ?? .zero, in: bounds.size)
    }

    /// Keeps only the distance that the window really moves, so that the way
    /// back starts at once.
    private func move(to pan: CGSize) {
        guard let model else { return }
        let part = input.target?.previewPart.flatMap { sample?.place(of: $0) }
        let base = PreviewCamera.showing(part, zoom: input.zoom, in: bounds.size)
        let moved = base.moved(by: pan, in: bounds.size)
        model.isDirect = true
        model.pan = CGSize(
            width: moved.offset.width - base.offset.width,
            height: moved.offset.height - base.offset.height)
    }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        model?.showsFocus = NSApp.currentEvent?.type == .keyDown
        return true
    }

    override func resignFirstResponder() -> Bool {
        model?.showsFocus = false
        return true
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = 40
        let pan = model?.pan ?? .zero
        // The arrow says where to look, so the window goes the other way.
        let distance: CGSize? =
            switch event.specialKey {
            case .leftArrow: CGSize(width: step, height: 0)
            case .rightArrow: CGSize(width: -step, height: 0)
            case .upArrow: CGSize(width: 0, height: step)
            case .downArrow: CGSize(width: 0, height: -step)
            default: nil
            }
        guard let distance else { return super.keyDown(with: event) }
        model?.showsFocus = true
        move(to: CGSize(width: pan.width + distance.width, height: pan.height + distance.height))
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? { [] }
}

private final class InertHostingView: NSHostingView<PreviewStage> {
    required init(rootView: PreviewStage) { super.init(rootView: rootView) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    override func isAccessibilityHidden() -> Bool { true }
    override func accessibilityChildren() -> [Any]? { [] }
}
