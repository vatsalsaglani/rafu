import AppKit
import SwiftUI

/// Reports that the keyboard went to a view outside the panel, such as the
/// composer. The board has "click the empty board" to end card content; the
/// chat has not, so without this a card stays content-active while the user
/// types elsewhere, and the next focus request takes the keys back.
struct ChatPanelFocusWatcher: NSViewRepresentable {
    let left: () -> Void

    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.left = left
        return view
    }
    func updateNSView(_ view: Host, context: Context) { view.left = left }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.detach() }

    /// Both frames are in window coordinates. A responder that overlaps the
    /// panel is inside it, or is the hosting view around everything.
    nonisolated static func isOutside(responder: CGRect, panel: CGRect) -> Bool {
        !responder.isEmpty && !panel.isEmpty && !responder.intersects(panel)
    }

    final class Host: NSView {
        var left: (() -> Void)?
        private var observation: NSKeyValueObservation?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var acceptsFirstResponder: Bool { false }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            observation = window?.observe(\.firstResponder) { [weak self] _, _ in
                // After the responder change ends: `left` can change it again.
                Task { @MainActor in self?.check() }
            }
        }

        private func check() {
            guard let window, let responder = window.firstResponder as? NSView,
                responder.window === window,
                ChatPanelFocusWatcher.isOutside(
                    responder: responder.convert(responder.bounds, to: nil),
                    panel: convert(bounds, to: nil))
            else { return }
            left?()
        }

        func detach() {
            observation?.invalidate()
            observation = nil
        }

        isolated deinit { detach() }
    }
}
