import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// The model picker in a window that never shows on the screen, with a choice
/// applied to its values as an agent does it.
@MainActor
final class EffortMount {
    @Observable
    final class Model {
        var values: ModelPickerValues
        var style: EffortControlStyle
        var choices: [ModelPickerChoice] = []

        init(values: ModelPickerValues, style: EffortControlStyle) {
            self.values = values
            self.style = style
        }

        func apply(_ choice: ModelPickerChoice) {
            choices.append(choice)
            if case .id(let id) = choice.model { values.currentModel = id }
            if let effort = choice.effort { values.currentEffort = effort }
            if let speed = choice.speed { values.currentSpeed = speed }
        }
    }

    private struct Root: View {
        let model: Model
        let tint: Color

        var body: some View {
            RafuModelPickerPopover(
                content: .init(
                    headline: "Restarts and keeps the conversation", tint: tint,
                    values: model.values)
            ) { model.apply($0) }
            .environment(\.effortControlStyle, model.style)
        }
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    let model: Model
    let host: NSHostingView<AnyView>
    private let window: NSWindow
    private let probe = EffortPointerProbe()
    private var start = CGPoint.zero

    init(
        _ values: ModelPickerValues, _ style: EffortControlStyle,
        theme: RafuTheme = RafuThemeCatalog.indigo, motion: RafuMotionLevel = .off
    ) {
        _ = NSApplication.shared
        model = Model(values: values, style: style)
        host = NSHostingView(
            rootView: AnyView(
                Root(model: model, tint: theme.palette.info)
                    .environment(\.effortPointerProbe, probe)
                    .environment(\.rafuMotionLevel, motion)
                    .environment(\.rafuMotionAllowed, false)
                    .rafuStopsAnimations(motion == .off)
                    .rafuTheme(theme)
                    .environment(\.colorScheme, theme.isDark ? .dark : .light)))
        host.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        host.safeAreaRegions = []
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        window = KeyWindow(
            contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        settle()
    }

    /// Runs the work that SwiftUI put on the main run loop. It does not wait.
    func settle() {
        for _ in 0..<8 {
            RunLoop.main.run(until: Date())
            host.layoutSubtreeIfNeeded()
        }
    }

    func close() {
        host.rootView = AnyView(EmptyView())
        settle()
        window.close()
    }

    var effort: String? { model.values.currentEffort }
    var height: CGFloat { host.bounds.height }

    // MARK: Pointer

    /// The points are in the control. SwiftUI gives no gesture to a mouse event
    /// that a test process makes, thus this starts at the handlers of the gesture.
    func press(_ point: CGPoint) {
        start = point
        drag(point)
    }

    func drag(_ point: CGPoint) {
        probe.pointer?.moved(start, point)
        settle()
    }

    func release(_ point: CGPoint) {
        probe.pointer?.ended(point)
        probe.pointer?.stopped()
        settle()
    }

    /// The system takes the pointer away.
    func cancel() {
        probe.pointer?.stopped()
        settle()
    }

    func speed(_ speed: CodexSpeed) {
        probe.speed?(speed)
        settle()
    }

    func click(_ point: CGPoint) {
        press(point)
        release(point)
    }

    func key(_ character: Int, _ code: UInt16) throws {
        let text = String(try #require(UnicodeScalar(character)))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero,
                modifierFlags: character > 255 ? [.function, .numericPad] : [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        window.sendEvent(event)
        settle()
    }

    func up() throws { try key(NSUpArrowFunctionKey, 126) }
    func down() throws { try key(NSDownArrowFunctionKey, 125) }
    func left() throws { try key(NSLeftArrowFunctionKey, 123) }
    func right() throws { try key(NSRightArrowFunctionKey, 124) }
    func enter() throws { try key(13, 36) }

    func picture() throws -> Data {
        let size = host.bounds.size
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
                pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    // MARK: Places

    /// A point on the plate of the gear lever, inside its line.
    func plate(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + 1, y: point.y + 1) }
    func dial(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func slider(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: 11) }
    func stitch(_ x: CGFloat) -> CGPoint { CGPoint(x: x, y: 13) }
    func rail(_ y: CGFloat) -> CGPoint { CGPoint(x: 11, y: y) }
    func ladder(_ y: CGFloat) -> CGPoint { CGPoint(x: 30, y: y) }
}
