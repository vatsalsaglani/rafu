import AppKit
import SwiftUI

/// Follows the keyboard of the message field. The composer keeps its focus to
/// itself, so this view looks at the first responder of the window: the field
/// has the keys while its field editor has them. It also gives the field the
/// keys when the state asks, and returns them to the board for Escape and ⌃⇥.
struct CanvasMessageFieldKeys: NSViewRepresentable {
    let state: CanvasMessageFieldState
    let wantsKeys: Bool
    /// The `@` list or the agent list is open: Escape closes that one.
    let escapeIsUsed: Bool
    /// Escape closes the front reply first. False when there is none.
    let dismissReply: () -> Bool
    let tookKeys: () -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.state = state
        view.tookKeys = tookKeys
        view.escapeIsUsed = escapeIsUsed
        view.dismissReply = dismissReply
        if wantsKeys { view.focusField() }
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) {
        view.detach()
        view.state?.setHasKeys(false)
    }

    enum Key { case escape, returnToBoard }

    /// The keys that leave the field.
    nonisolated static func key(code: UInt16, flags: NSEvent.ModifierFlags) -> Key? {
        let relevant = flags.intersection([.control, .command, .option, .shift])
        if code == 53, relevant.isEmpty { return .escape }
        return code == 48 && relevant == .control ? .returnToBoard : nil
    }

    final class Host: NSView {
        weak var state: CanvasMessageFieldState?
        var tookKeys: (() -> Void)?
        var escapeIsUsed = false
        var dismissReply: (() -> Bool)?
        private var observation: NSKeyValueObservation?
        private var monitor: Any?
        private var focusTask: Task<Void, Never>?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            observation = window.observe(\.firstResponder) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.responderChanged() }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.takes(event) == true ? nil : event
            }
            if state?.wantsKeys == true { focusField() }
        }

        func detach() {
            observation = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            focusTask?.cancel()
        }

        isolated deinit { detach() }

        private func contains(_ view: NSView) -> Bool {
            let place = view.convert(view.bounds, to: nil)
            return convert(bounds, to: nil).contains(CGPoint(x: place.midX, y: place.midY))
        }

        private var editor: ChatMessageEditor? {
            (window?.firstResponder as? ChatMessageEditor).flatMap { contains($0) ? $0 : nil }
        }

        private func responderChanged() {
            let hasKeys = editor != nil
            guard let state, state.hasKeys != hasKeys else { return }
            state.setHasKeys(hasKeys)
            if hasKeys { tookKeys?() }
        }

        /// In a later turn: the field can be new, and the state must not change
        /// while SwiftUI updates its views.
        func focusField() {
            focusTask?.cancel()
            focusTask = Task { [weak self] in
                guard !Task.isCancelled, let self, state?.wantsKeys == true,
                    let field = field(in: window?.contentView)
                else { return }
                state?.keysHandled()
                guard field.currentEditor() == nil, window?.makeFirstResponder(field) == true
                else { return }
                let end = (field.stringValue as NSString).length
                field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
            }
        }

        private func field(in view: NSView?) -> ChatMessageTextField? {
            guard let view else { return nil }
            if let field = view as? ChatMessageTextField { return contains(field) ? field : nil }
            for child in view.subviews {
                if let field = field(in: child) { return field }
            }
            return nil
        }

        /// The field keeps each other key, and Escape while text is composed.
        private func takes(_ event: NSEvent) -> Bool {
            guard event.window === window, let state, state.hasKeys, let editor,
                let key = CanvasMessageFieldKeys.key(
                    code: event.keyCode, flags: event.modifierFlags)
            else { return false }
            if key == .escape, escapeIsUsed || editor.hasMarkedText() { return false }
            if key == .escape, dismissReply?() == true { return true }
            state.returnToBoard()
            return true
        }
    }
}
