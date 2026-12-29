import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// macOS shows its own title and grey bar again when the title of a SwiftUI
/// window changes. `FlatWindowChrome` undoes this before the next frame.
@Suite("Settings: the title bar", .serialized)
@MainActor
struct SettingsTitleBarTests {
    /// A page title without the pages, which read the defaults of the user.
    private struct Page: View {
        let window: SettingsWindowModel

        var body: some View {
            SettingsTitleRow(title: window.title)
                .frame(width: 400, height: 200, alignment: .top)
                .navigationTitle(window.title)
                .background(FlatWindowChrome(titleBarColor: .black))
        }
    }

    @Test("Another page never brings the bar of macOS back")
    func pageChange() async throws {
        _ = NSApplication.shared
        let model = SettingsWindowModel(pane: .general)
        let host = NSHostingController(rootView: Page(window: model))
        host.sceneBridgingOptions = [.title]
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        await PreviewRig.settle(host.view, 10)

        var resets = 0
        let resetWatch = window.observe(\.titleVisibility) { window, _ in
            MainActor.assumeIsolated { if window.titleVisibility == .visible { resets += 1 } }
        }
        // The state at the end of each run-loop turn is what a frame can show.
        var visibleTurns = 0
        let turnWatch = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max
        ) { _, _ in
            MainActor.assumeIsolated { if window.titleVisibility == .visible { visibleTurns += 1 } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), turnWatch, .commonModes)
        defer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), turnWatch, .commonModes)
            resetWatch.invalidate()
        }

        for pane in [SettingsPane.languageServers, .ensemble, .general] {
            model.show(pane)
            await PreviewRig.settle(host.view, 10)
            #expect(window.title == pane.title)
            #expect(window.titleVisibility == .hidden)
            #expect(window.titlebarAppearsTransparent)
        }
        #expect(resets > 0, "macOS did not reset the title: this test proves nothing now")
        #expect(visibleTurns == 0)
    }
}
