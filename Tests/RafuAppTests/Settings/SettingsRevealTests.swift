import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// A request with a row must scroll to that row: on a page that is already
/// there and on the first visit, in the old sections and in the new ones.
@Suite("Settings: going to a row", .serialized)
@MainActor
struct SettingsRevealTests {
    @Test("The page scrolls to the row", arguments: [false, true], [false, true])
    func scrolls(isFirstVisit: Bool, hasNewRows: Bool) async throws {
        let model = SettingsWindowModel(pane: isFirstVisit ? .general : .voice)
        let view = NSHostingView(
            rootView: SettingsWindowFrame(window: model) { pane in
                if pane == .voice {
                    LongPage(hasNewRows: hasNewRows)
                } else {
                    Text(pane.title)
                }
            }
            .rafuTheme(RafuThemeCatalog.indigo))
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 500)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        await PreviewRig.settle(view, 5)
        if !isFirstVisit { #expect(try offset(in: view) <= 1) }

        model.show(.voice, row: .debugTranscript)
        for _ in 0..<100 where try offset(in: view) <= 1 { await PreviewRig.settle(view, 1) }
        #expect(try offset(in: view) > 400)
    }

    /// A hidden page stays alive, thus `onAppear` runs one time only.
    @Test("A page can refresh each time that it comes into view")
    func refreshes() async {
        let model = SettingsWindowModel(pane: .general)
        let shown = Shown()
        let view = NSHostingView(
            rootView: SettingsWindowFrame(window: model) { pane in
                Text(pane.title).onSettingsPageShown { shown.panes.append(pane) }
            }
            .rafuTheme(RafuThemeCatalog.indigo))
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 500)
        await PreviewRig.settle(view, 3)
        for pane in [SettingsPane.voice, .general, .voice] {
            model.show(pane)
            await PreviewRig.settle(view, 3)
        }
        #expect(shown.panes == [.general, .voice, .general, .voice])
    }

    private final class Shown { var panes: [SettingsPane] = [] }

    /// How far the longest page is scrolled.
    private func offset(in view: NSView) throws -> CGFloat {
        scrollViews(in: view).map { $0.contentView.bounds.minY }.max() ?? 0
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews(in:))
    }

    private struct LongPage: View {
        let hasNewRows: Bool

        var body: some View {
            SettingsPage(.voice) {
                if hasNewRows {
                    SettingsSection("Debugging") {
                        ForEach(0..<40, id: \.self) { Text("Row \($0)").frame(height: 30) }
                        // The search opens the fold first.
                        SettingsAdvanced([.debugTranscript]) {
                            SettingsSwitchRow(.debugTranscript, isOn: .constant(false))
                        }
                    }
                } else {
                    SettingsFormSections {
                        Section {
                            ForEach(0..<40, id: \.self) { Text("Row \($0)").frame(height: 30) }
                            Text("Debug transcript").settingsAnchor(.debugTranscript)
                        }
                    }
                }
            }
        }
    }
}
