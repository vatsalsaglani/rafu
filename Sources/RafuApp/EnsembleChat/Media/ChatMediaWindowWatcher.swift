import AppKit
import SwiftUI

/// Tells that the window of this view closes. A closed window can keep its views for
/// a while, and a sound with no window has no control.
struct ChatMediaWindowWatcher: NSViewRepresentable {
    let closes: () -> Void

    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.closes = closes
        return view
    }

    func updateNSView(_ view: Host, context: Context) { view.closes = closes }

    static func dismantleNSView(_ view: Host, coordinator: ()) {
        NotificationCenter.default.removeObserver(view)
    }

    final class Host: NSView {
        var closes: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(willClose), name: NSWindow.willCloseNotification,
                object: window)
        }

        @objc private func willClose() { closes?() }
    }
}
