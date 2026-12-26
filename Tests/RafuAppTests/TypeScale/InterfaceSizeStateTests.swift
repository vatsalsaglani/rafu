import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// The user can change the interface text size while a settings form is open.
/// What is typed there and not saved must stay.
@Suite("State of a view when the interface text size changes")
@MainActor
struct InterfaceSizeStateTests {
    @MainActor private final class Log {
        var made = 0
        var ids: Set<UUID> = []
    }

    /// Stands for a field with text that is not saved: it has `@State`, and a
    /// native view that holds the text, the keyboard and the scroll position.
    private struct Field: View {
        let log: Log
        @State private var id = UUID()

        var body: some View {
            let _ = log.ids.insert(id)
            Native(log: log).frame(width: 40, height: 20)
        }
    }

    private struct Native: NSViewRepresentable {
        let log: Log

        func makeNSView(context: Context) -> NSView {
            log.made += 1
            return NSView()
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private struct Page<Content: View>: View {
        let scale: CGFloat
        let content: Content

        var body: some View { content.rafuTypeScope(scale) }
    }

    private func host(_ view: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        _ = NSApplication.shared
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return window
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<10 {
            view.layoutSubtreeIfNeeded()
            await Task.yield()
        }
    }

    /// Shows `fields` fields at each size in turn. Each must be made one time.
    private func expectKept(
        width: CGFloat = 400, fields: Int = 1, _ content: (Log) -> some View,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let log = Log()
        let content = content(log)
        let view = NSHostingView(rootView: Page(scale: 1, content: content))
        view.sizingOptions = []
        let window = host(view, width: width, height: 300)
        defer { window.close() }
        try await until("the content shows") {
            view.layoutSubtreeIfNeeded()
            return log.made >= fields
        }
        for size in [RafuInterfaceTextSize.large, .larger, .standard] {
            view.rootView = Page(scale: size.scale, content: content)
            await settle(view)
        }
        #expect(log.ids.count == fields, "new @State", sourceLocation: sourceLocation)
        #expect(log.made == fields, "new native views", sourceLocation: sourceLocation)
    }

    @Test("A settings form keeps its unsaved text")
    func form() async throws {
        try await expectKept { log in
            Form {
                Section { Field(log: log) }
            }
            .formStyle(.grouped)
            .rafuSystemButtons()
        }
    }

    @Test("The list of the Agents pane keeps its rows")
    func list() async throws {
        try await expectKept { log in
            List { Field(log: log) }.listStyle(.sidebar).rafuSystemButtons()
        }
    }

    /// The row has a menu with a sheet, in which the user types a model name.
    @Test("A row keeps its controls, on one line and on two", arguments: [400, 60])
    func row(width: CGFloat) async throws {
        try await expectKept(width: width, fields: 2) { log in
            RafuRowOrTwoLines {
                Field(log: log)
            } trailing: {
                Field(log: log)
            }
        }
    }

    /// Each kind of button that a form or a pane can hold.
    private struct Buttons: View {
        var hasDefault = true

        var body: some View {
            Group {
                HStack {
                    Button("Cancel", role: .cancel) {}.keyboardShortcut(.cancelAction)
                    Button("Save") {}.keyboardShortcut(hasDefault ? .defaultAction : nil)
                    Button("Remove", role: .destructive) {}
                    Button("Off") {}.disabled(true)
                }
                HStack {
                    Button("Small") {}.controlSize(.small)
                    Button("Mini") {}.controlSize(.mini)
                    Button("Large") {}.controlSize(.large)
                    Button {
                    } label: {
                        Label("Folder", systemImage: "folder")
                    }
                    Button("Tint") {}.tint(.green)
                }
                Button("Alone in its row") {}
                HStack {
                    Button("Prominent") {}.buttonStyle(.borderedProminent)
                    Button("Borderless") {}.buttonStyle(.borderless)
                    Button("Link") {}.buttonStyle(.link)
                    Button("Rafu") {}.buttonStyle(RafuSecondaryButtonStyle())
                }
                HStack {
                    Link("Web", destination: URL(filePath: "/")).buttonStyle(.link)
                    Menu("Menu") { Button("One") {} }
                    Menu("Quiet") { Button("One") {} }.menuStyle(.borderlessButton)
                    Toggle("Toggle", isOn: .constant(true)).toggleStyle(.button)
                }
                LabeledContent("Row") { Button("Choose…") {} }
                Picker("Pick", selection: .constant(1)) { Text("One").tag(1) }
                Toggle("Switch", isOn: .constant(true))
                Stepper("Step", value: .constant(1))
                DisclosureGroup("Closed") { Text("Hidden") }
            }
        }
    }

    /// A drawing off-screen, as in the key window: only there a default button
    /// has its accent.
    @MainActor private final class Drawing {
        let view: NSView
        let window: NSWindow

        init(_ content: some View, host: (NSView) -> NSWindow) {
            let hosting = NSHostingView(
                rootView: content.transaction { $0.disablesAnimations = true }
                    .environment(\.colorScheme, .light)
                    .environment(\.controlActiveState, .key))
            hosting.sizingOptions = []
            view = hosting
            window = host(hosting)
            window.appearance = NSAppearance(named: .aqua)
        }

        func pixels() throws -> Data {
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(PreviewRig.draw(view, pixels: 1))
            return Data(
                bytes: try #require(bitmap.bitmapData),
                count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        }
    }

    private func drawing(_ content: some View) -> Drawing {
        Drawing(content) { host($0, width: 520, height: 620) }
    }

    /// The system draws a form or a list some turns after it shows, and later
    /// on a busy Mac. So this waits for two equal pictures.
    private func expectSameAtStandard(_ content: (Buttons) -> some View) async throws {
        let plain = drawing(content(Buttons()))
        let helped = drawing(content(Buttons()).rafuSystemButtons())
        let larger = drawing(content(Buttons()).rafuSystemButtons().rafuTypeScope(1.31))
        let noDefault = drawing(content(Buttons(hasDefault: false)))
        defer { for drawing in [plain, helped, larger, noDefault] { drawing.window.close() } }
        for drawing in [plain, helped, larger, noDefault] {
            await PreviewRig.settle(drawing.view, 5)
        }
        // The pictures show the text size and the accent, or this proves nothing.
        try await until("the pictures show the buttons") {
            try? await Task.sleep(for: .milliseconds(20))
            guard let one = try? plain.pixels() else { return false }
            return one != (try? larger.pixels()) && one != (try? noDefault.pixels())
        }
        try await until("the two pictures are equal") {
            try? await Task.sleep(for: .milliseconds(20))
            guard let one = try? plain.pixels() else { return false }
            return one == (try? helped.pixels())
        }
    }

    @Test("At Standard each system button of a form is the same picture, also the default one")
    func standardForm() async throws {
        try await expectSameAtStandard { buttons in
            Form { Section { buttons } }.formStyle(.grouped)
        }
    }

    @Test("At Standard each system button of a list is the same picture, also the default one")
    func standardList() async throws {
        try await expectSameAtStandard { buttons in List { buttons }.listStyle(.sidebar) }
    }
}
