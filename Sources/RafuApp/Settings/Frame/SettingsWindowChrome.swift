import AppKit
import SwiftUI

/// Gives the title bar of the Settings window the colour of the page below
/// it, and opens a window with the old width at the new one. macOS keeps the
/// frame of the window, so without this each user would see the sidebar with
/// icons only after the update.
struct SettingsWindowChrome: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> AttachmentView { AttachmentView() }

    func updateNSView(_ view: AttachmentView, context: Context) {
        view.color = color
        view.paint()
    }

    final class AttachmentView: NSView {
        var color = NSColor.windowBackgroundColor

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            paint()
            // SwiftUI puts the saved frame on the window after it adds the content.
            Task { [weak self] in
                guard let window = self?.window else { return }
                SettingsWindowChrome.widenOldFrame(of: window)
            }
        }

        func paint() {
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = color
        }
    }

    /// The new frame for a window with the fixed width of before, inside
    /// `screen`. `nil`: the user chose this width.
    nonisolated static func widenedFrame(_ frame: CGRect, screen: CGRect?) -> CGRect? {
        guard abs(frame.width - SettingsPresentationLayout.widthBeforeSidebar) < 0.5 else {
            return nil
        }
        var wide = frame
        wide.size.width = SettingsPresentationLayout.windowWidth
        if let screen { wide.origin.x = max(min(wide.minX, screen.maxX - wide.width), screen.minX) }
        return wide
    }

    static func widenOldFrame(of window: NSWindow) {
        guard let frame = widenedFrame(window.frame, screen: window.screen?.visibleFrame) else {
            return
        }
        window.setFrame(frame, display: true)
    }
}
