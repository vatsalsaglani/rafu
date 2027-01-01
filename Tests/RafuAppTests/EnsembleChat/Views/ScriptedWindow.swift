import AppKit

/// A window far off the screen that gives the events of a test to a tracking loop.
/// The real queue of events stops the test runner
/// (docs/references/appkit-click-tracking-and-synthetic-events.md).
final class ScriptedWindow: NSWindow {
    var script: [NSEvent] = []
    /// For a picture: AppKit draws a selection in grey when the app is not active, and
    /// the app of a test never is.
    var looksActive = false

    convenience init(_ view: NSView) {
        self.init(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = view
        setFrameOrigin(CGPoint(x: -6_000, y: -6_000))
        orderBack(nil)
        view.layoutSubtreeIfNeeded()
    }

    /// AppKit moves a window with a title bar back to the display when it is ordered in.
    /// Then it covers the work of the user.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { looksActive || super.isKeyWindow }
    @objc var hasKeyAppearance: Bool { looksActive }

    /// Does what `sendEvent` does in the key window of an active app: it finds the
    /// view, gives it the keyboard, and sends it the event.
    ///
    /// AppKit stops the run loop when it puts an event of its own in the queue. The
    /// test runner then ends with no error, so the event has a run loop of its own.
    func press(_ event: NSEvent) -> NSView? {
        guard let view = contentView?.hitTest(event.locationInWindow) else { return nil }
        nonisolated(unsafe) let press = event
        var isDone = false
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                if view.acceptsFirstResponder { self.makeFirstResponder(view) }
                view.mouseDown(with: press)
                isDone = true
            }
        }
        while !isDone { CFRunLoopRunInMode(.defaultMode, 1, true) }
        CFRunLoopRunInMode(.defaultMode, 0.01, false)
        return view
    }

    /// - Parameter keeps: AppKit only looks, for example at a press on selected text.
    private func next(_ mask: NSEvent.EventTypeMask, keeps: Bool = false) -> NSEvent? {
        guard let index = script.firstIndex(where: { mask.contains(.init(type: $0.type)) })
        else { return nil }
        return keeps ? script[index] : script.remove(at: index)
    }

    override func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? { next(mask) }

    override func nextEvent(
        matching mask: NSEvent.EventTypeMask, until expiration: Date?,
        inMode mode: RunLoop.Mode, dequeue deqFlag: Bool
    ) -> NSEvent? { next(mask, keeps: !deqFlag) }

    /// A press on selected text takes the release out and puts it back.
    override func postEvent(_ event: NSEvent, atStart flag: Bool) {
        script.insert(event, at: flag ? 0 : script.count)
    }

    override func trackEvents(
        matching mask: NSEvent.EventTypeMask, timeout: TimeInterval, mode: RunLoop.Mode,
        handler trackingHandler: (NSEvent?, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stop = ObjCBool(false)
        while !stop.boolValue, let event = next(mask) { trackingHandler(event, &stop) }
    }
}
