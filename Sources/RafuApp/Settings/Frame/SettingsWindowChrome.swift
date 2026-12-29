import AppKit
import SwiftUI

/// The title of the Settings window, in the zone of the traffic lights. It
/// moves the window, because `FlatWindowChrome` stops the drag of the system.
struct SettingsTitleRow: View {
    @Environment(\.rafuTheme) private var theme
    let title: String

    var body: some View {
        Text(title)
            // The height of the title bar is fixed, thus the text is too.
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
            .allowsHitTesting(false)
            // VoiceOver reads the title of the window.
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity)
            .frame(height: SettingsPresentationLayout.titleRowHeight)
            .background(WindowDragHandle())
    }
}

/// Opens a window with the old width at the new one. macOS keeps the frame of
/// the window, so without this each user would see the sidebar with icons only
/// after the update.
struct SettingsOldWindowWidth: NSViewRepresentable {
    func makeNSView(context: Context) -> AttachmentView { AttachmentView() }

    func updateNSView(_ view: AttachmentView, context: Context) {}

    final class AttachmentView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI puts the saved frame on the window after it adds the content.
            Task { [weak self] in
                guard let window = self?.window else { return }
                SettingsOldWindowWidth.widenOldFrame(of: window)
            }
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
