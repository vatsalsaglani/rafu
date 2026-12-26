import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Change of the interface text size")
@MainActor
struct InterfaceSizeChangeTests {
    /// The view of a window at one text size and one density.
    private struct Page<Content: View>: View {
        let size: RafuInterfaceTextSize
        let density: RafuDensity
        let content: Content

        var body: some View {
            content.rafuTypeScope(size.scale).environment(\.rafuDensity, density)
        }
    }

    @MainActor private final class Log {
        var made = 0
    }

    /// Stands for the view of a live terminal.
    private struct Native: NSViewRepresentable {
        let log: Log

        func makeNSView(context: Context) -> NSView {
            log.made += 1
            return NSView()
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private func size(_ view: some View, scale: CGFloat = 1) -> CGSize {
        NSHostingController(rootView: view.rafuTypeScope(scale))
            .sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
    }

    @Test("A frame that grows is the plain frame at Standard")
    func frames() {
        let box = Color.clear.rafuFrame(width: 22.5, height: 13)
        #expect(size(box) == CGSize(width: 22.5, height: 13))
        #expect(size(box, scale: 1.31) == CGSize(width: 29, height: 17))
        let row = Color.clear.rafuFrame(minWidth: 40, maxWidth: 40, minHeight: 24, maxHeight: 24)
        #expect(size(row) == CGSize(width: 40, height: 24))
        #expect(size(row, scale: 1.15) == CGSize(width: 46, height: 28))
        #expect(CGFloat.infinity.rafuScaled(1.31) == .infinity)
        let drawing = Color.clear.frame(width: 100, height: 50)
            .rafuScaledDrawing(CGSize(width: 100, height: 50))
        #expect(size(drawing) == CGSize(width: 100, height: 50))
        #expect(size(drawing, scale: 1.31) == CGSize(width: 131, height: 66))
    }

    @Test("Text that must be read wraps when it is larger")
    func wraps() {
        let text = Text("Claude Code").font(.rafu(13)).rafuLineLimit(1).frame(width: 60)
        #expect(size(text).height == size(Text("Claude").font(.rafu(13))).height)
        #expect(size(text, scale: 1.31).height > size(Text("C").font(.rafu(26))).height)
        #expect(size(Text("Details").rafuKeepsWidth().frame(width: 10)).width == 10)
    }

    @Test("A new text size and density keep the view of a terminal")
    func terminal() async throws {
        let log = Log()
        let ignore: (TerminalGroupSplitID, Double) -> Void = { _, _ in }
        let split = TerminalGroupSplitView(
            id: TerminalGroupSplitID(), axis: .columns, fraction: 0.5,
            onUserDividerChange: ignore
        ) {
            Native(log: log)
        } second: {
            Native(log: log)
        }
        let view = NSHostingView(
            rootView: Page(size: .standard, density: .compact, content: split))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 200)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        try await until("both panes show") {
            view.layoutSubtreeIfNeeded()
            return log.made >= 2
        }
        let made = log.made
        view.rootView = Page(size: .larger, density: .comfortable, content: split)
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        #expect(log.made == made)
    }

    @Test("A new text size and density keep the text view, the selection and undo of the editor")
    func editor() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-size-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "a.txt")
        try "one\ntwo\n".write(to: file, atomically: true, encoding: .utf8)
        let suite = TestDefaultsSuite.name("interface-size-change")
        defer { TestDefaultsSuite.remove(suite) }
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: suite, bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(usesDisk: false))
        session.descriptor = WorkspaceDescriptor(
            displayName: "app", location: .local(.init(path: root.path)))
        session.open(WorkspaceFileNode(url: file, relativePath: "a.txt", isDirectory: false))

        let canvas = EditorCanvasView(session: session, openFolder: {})
        let view = NSHostingView(
            rootView: Page(size: .standard, density: .compact, content: canvas))
        view.sizingOptions = []
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        try await until("the editor shows") {
            view.layoutSubtreeIfNeeded()
            return Self.textView(in: view)?.string == "one\ntwo\n"
        }
        let text = try #require(Self.textView(in: view))
        text.insertText("new ", replacementRange: NSRange(location: 4, length: 0))
        text.setSelectedRange(NSRange(location: 1, length: 2))

        view.rootView = Page(size: .larger, density: .comfortable, content: canvas)
        view.layoutSubtreeIfNeeded()
        await Task.yield()
        view.layoutSubtreeIfNeeded()
        #expect(Self.textView(in: view) === text)
        #expect(text.string == "one\nnew two\n")
        #expect(text.selectedRange() == NSRange(location: 1, length: 2))
        let undo = try #require(text.undoManager)
        #expect(undo.canUndo)
        undo.undo()
        #expect(text.string == "one\ntwo\n")
    }

    private static func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, !text.isFieldEditor { return text }
        return view.subviews.lazy.compactMap(textView(in:)).first
    }
}
