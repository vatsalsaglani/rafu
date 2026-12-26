import AppKit
import RafuCore
import SwiftTerm
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Code, terminal, chat and note text sizes")
@MainActor
struct RafuTextSizesTests {
    private let indigo = RafuThemeCatalog.indigo

    // MARK: Values

    @Test("With no choice each text keeps the size it has in the theme")
    func defaults() throws {
        let sizes = RafuTextSizes(AppearanceValues())
        #expect(sizes == RafuTextSizes())
        for size in [nil, 9.0, 16, 24] {
            let theme = try Self.theme(editorSize: size).sized(sizes)
            #expect(theme.editorFontSize == size.map { CGFloat($0) } ?? 13)
            #expect(theme.terminalFontSize == theme.editorFontSize)
        }
        for base in [12, 13, 14, 15, 20] as [CGFloat] {
            #expect(sizes.reading.size(base) == base)
        }
    }

    @Test("Terminals follow the code size until they have their own")
    func codeAndTerminal() throws {
        var values = AppearanceValues()
        values.codeFontSize = 18
        var theme = try Self.theme(editorSize: 16).sized(RafuTextSizes(values))
        #expect(theme.editorFontSize == 18 && theme.terminalFontSize == 18)
        #expect(theme.resolvedEditorFont().pointSize == 18)
        #expect(WorkspaceTerminalController.terminalFont(for: theme).pointSize == 18)
        values.terminalFontSize = 11
        theme = theme.sized(RafuTextSizes(values))
        #expect(theme.editorFontSize == 18 && theme.terminalFontSize == 11)
        // No code size: the theme decides again, and the terminal keeps its own.
        values.codeFontSize = nil
        theme = theme.sized(RafuTextSizes(values))
        #expect(theme.editorFontSize == 16 && theme.terminalFontSize == 11)
    }

    @Test("A size out of 11 to 20 points is not used, and stays stored")
    func limits() throws {
        let name = TestDefaultsSuite.name("text-sizes")
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppearanceSettings(defaults: defaults, system: .init())
        for option in [AppearanceOption.codeFontSize, .terminalFontSize] {
            #expect(!store.set(option, to: .points(10.5)) && !store.set(option, to: .points(21)))
            #expect(store.set(option, to: .points(11)) && store.set(option, to: .points(20)))
            defaults.set(40, forKey: option.key)
        }
        let next = AppearanceSettings(defaults: defaults, system: .init())
        #expect(RafuTextSizes(next.effective) == RafuTextSizes())
        #expect(defaults.integer(forKey: AppearanceOption.codeFontSize.key) == 40)
    }

    @Test("Body text has the points of the option, and a heading its proportion")
    func reading() {
        for size in AppearanceReadingTextSize.allCases where size != .standard {
            #expect(size.size(14) == size.points)
            #expect(size.size(15, body: 15) == size.points)
            #expect(abs(size.size(20) / size.size(14) - 20.0 / 14) < 0.001)
        }
        let font = RafuFont.rafuReading(14)
        // The interface text size does not change it.
        #expect(font.resolved(scale: 1.31) == .system(size: 14))
        #expect(font.resolved(scale: 1, reading: .large) == .system(size: 17))
        #expect(RafuFont.rafu(14).resolved(scale: 1, reading: .large) == .system(size: 14))
    }

    @Test("The theme of a window gets the sizes from the environment")
    func environment() {
        let probe = Probe()
        let view = NSHostingView(
            rootView: ProbeView(probe: probe).rafuTheme(indigo)
                .environment(\.rafuTextSizes, RafuTextSizes(code: 15, terminal: 12)))
        view.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        view.layoutSubtreeIfNeeded()
        #expect(probe.theme?.editorFontSize == 15 && probe.theme?.terminalFontSize == 12)
    }

    @Test("The options are built")
    func built() {
        #expect(
            AppearanceBuiltOptions.list.isSuperset(of: [
                .codeFontSize, .terminalFontSize, .readingTextSize, .motion,
            ]))
    }

    @Test("The column under the pointer in a diff follows the text scale")
    func diffColumn() {
        let text = String(repeating: "a", count: 80)
        for scale in [1, 1.15, 1.31] {
            let font = NSFont.monospacedSystemFont(ofSize: 12 * scale, weight: .regular)
            let width = (String(text.prefix(40)) as NSString)
                .size(withAttributes: [.font: font]).width
            #expect(GitDiffCell.column(forX: width, in: text, scale: scale) == 40)
        }
        #expect(GitDiffCell.column(forX: 9_000, in: "abc", scale: 1) == 3)
    }

    // MARK: Editor

    @Test("A new code size keeps the top line, the selection and undo")
    func editor() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "a.swift")
        let source = (1...400).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let document = EditorDocument(url: file)
        func root(_ size: CGFloat?) -> some View {
            EditorHost(document: document).rafuTheme(indigo)
                .environment(\.rafuTextSizes, RafuTextSizes(code: size))
        }
        let view = NSHostingView(rootView: root(nil))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        let window = hiddenWindow(view)
        defer { window.close() }
        try await until("the file is open") {
            view.layoutSubtreeIfNeeded()
            return document.textSnapshotProvider?() == source
        }
        let scrollView = try #require(document.editorResources?.scrollView)
        let text = try #require(scrollView.documentView as? RafuTextView)
        #expect(text.font?.pointSize == 13)
        text.insertText("// new\n", replacementRange: NSRange(location: 0, length: 0))
        let edited = text.string
        let line = (edited as NSString).range(of: "let value200 ")
        text.setSelectedRange(line)
        text.scroll(CGPoint(x: 0, y: 2_000))
        let top = Self.topLine(of: text, in: scrollView)
        for size in [20, 11, 13.5] as [CGFloat] {
            view.rootView = root(size)
            view.layoutSubtreeIfNeeded()
            #expect(text.font?.pointSize == size)
            #expect(Self.topLine(of: text, in: scrollView) == top)
            #expect(text.selectedRange() == line)
            #expect(text.string == edited)
        }
        #expect(document.editorResources?.scrollView === scrollView)
        text.undoManager?.undo()
        #expect(text.string == source)
    }

    private static func topLine(of text: NSTextView, in scrollView: NSScrollView) -> String {
        let y = scrollView.contentView.bounds.minY - text.textContainerOrigin.y
        guard let layout = text.layoutManager, let container = text.textContainer else { return "" }
        let glyph = layout.glyphIndex(for: CGPoint(x: 0, y: y + 1), in: container)
        let content = text.string as NSString
        return content.substring(
            with: content.lineRange(
                for: NSRange(location: layout.characterIndexForGlyph(at: glyph), length: 0)))
    }

    // MARK: Terminal

    private func terminal() -> (WorkspaceTerminalController, RafuTerminalView, GridRecorder) {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        let view = RafuTerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 400))
        controller.applyTheme(indigo, to: view)
        let recorder = GridRecorder()
        view.terminalDelegate = recorder
        return (controller, view, recorder)
    }

    @Test("A new terminal size resizes the grid one time and keeps the modes")
    func terminalResize() {
        let (controller, view, recorder) = terminal()
        // The mode of the arrow keys that a full-screen program sets.
        view.feed(text: "\u{1B}[?1h")
        #expect(view.getTerminal().applicationCursor)
        let columns = view.getTerminal().cols
        let large = indigo.sized(RafuTextSizes(terminal: 20))
        for _ in 0..<3 { controller.applyTheme(large, to: view) }
        #expect(view.font.pointSize == 20)
        #expect(recorder.sizes.count == 1)
        #expect(view.getTerminal().cols < columns)
        #expect(view.getTerminal().applicationCursor)
        #expect(view.frame.size == CGSize(width: 640, height: 400))
        // The next layout agrees: no second resize.
        view.setFrameSize(view.frame.size)
        #expect(recorder.sizes.count == 1)
        controller.applyTheme(indigo, to: view)
        #expect(recorder.sizes.count == 2 && view.getTerminal().cols == columns)
    }

    @Test("Only a new font clears the terminal selection")
    func terminalSelection() {
        let (controller, view, recorder) = terminal()
        view.feed(text: "one two three")
        view.selectAll(nil)
        #expect(view.selectionActive)
        // The alpha of the background changes with the window and the focus.
        controller.applyTheme(indigo, backgroundAlpha: 0.7, to: view)
        controller.applyTheme(RafuThemeCatalog.khadi, to: view)
        #expect(view.selectionActive && recorder.sizes.isEmpty)
    }

    @Test("A terminal that the user scrolled stays near its place")
    func terminalScroll() {
        let (controller, view, _) = terminal()
        view.feed(text: (1...600).map { "line \($0)" }.joined(separator: "\r\n"))
        #expect(view.scrollPosition == 1)
        controller.applyTheme(indigo.sized(RafuTextSizes(code: 18)), to: view)
        #expect(view.scrollPosition == 1)
        view.scroll(toPosition: 0.5)
        let top = view.getTerminal().getTopVisibleRow()
        controller.applyTheme(indigo.sized(RafuTextSizes(code: 12)), to: view)
        #expect(abs(view.getTerminal().getTopVisibleRow() - top) <= 1)
    }

    // MARK: Chat and notes

    @Test("The message field grows, and keeps the selection and undo")
    func messageField() throws {
        let draft = Draft()
        func root(_ size: AppearanceReadingTextSize) -> some View {
            FieldHost(draft: draft).environment(\.rafuTextSizes, RafuTextSizes(reading: size))
        }
        let view = NSHostingView(rootView: root(.standard))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        let window = hiddenWindow(view)
        defer { window.close() }
        let field = try #require(Self.first(ChatMessageTextField.self, in: view))
        #expect(field.font?.pointSize == 14)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 2, length: 5))
        let height = field.frame.height
        view.rootView = root(.large)
        view.layoutSubtreeIfNeeded()
        #expect(field.font?.pointSize == 17 && editor.font?.pointSize == 17)
        #expect(field.frame.height > height)
        #expect(field.currentEditor() === editor)
        #expect(editor.selectedRange() == NSRange(location: 2, length: 5))
        editor.undoManager?.undo()
        #expect(editor.string.isEmpty)
    }

    @Test("A note that the user edits keeps its place, the selection and undo")
    func note() {
        let source = (1...200).map { "Line \($0) of the *note*" }.joined(separator: "\n")
        let note = CanvasNoteBuffer(snapshot: source)
        note.scrollView.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        note.scrollView.layoutSubtreeIfNeeded()
        func style(_ size: AppearanceReadingTextSize) -> CanvasNoteEditStyle {
            CanvasNoteEditStyle(palette: indigo.palette, baseSize: size.size(13, body: 13))
        }
        note.apply(style: style(.standard))
        note.replace(NSRange(location: 0, length: 0), with: "New\n")
        let edited = note.textView.string
        let selection = (edited as NSString).range(of: "Line 90 ")
        note.textView.setSelectedRange(selection)
        if let layout = note.textView.textLayoutManager {
            layout.ensureLayout(for: layout.documentRange)
        }
        note.textView.sizeToFit()
        note.textView.scroll(CGPoint(x: 0, y: 1_510))
        let top = Self.topLine(of: note)
        #expect(top.hasPrefix("Line "))
        for size in [AppearanceReadingTextSize.large, .small, .standard] {
            note.apply(style: style(size))
            #expect(note.textView.font?.pointSize == size.size(13, body: 13))
            #expect(Self.topLine(of: note) == top, "\(size)")
            #expect(note.textView.selectedRange() == selection)
        }
        #expect(note.textView.string == edited)
        note.undo()
        #expect(note.textView.string == source && !note.canUndo)
    }

    private static func topLine(of note: CanvasNoteBuffer) -> String {
        let text = note.textView
        let y = note.scrollView.contentView.bounds.minY - text.textContainerOrigin.y
        guard let layout = text.textLayoutManager,
            let start = layout.textLayoutFragment(for: CGPoint(x: 0, y: y))?.rangeInElement.location
        else { return "" }
        let content = text.string as NSString
        let offset = layout.offset(from: layout.documentRange.location, to: start)
        return content.substring(with: content.lineRange(for: NSRange(location: offset, length: 0)))
    }

    @Test("Chat rows, notes and the preview use the reading size")
    func readingPlaces() throws {
        for (path, text) in [
            ("EnsembleChat/Screen/ChatRowView.swift", ".font(.rafuReading(14))"),
            ("EnsembleChat/Screen/ChatRowView.swift", "followsReadingSize: true"),
            ("EnsembleChat/Screen/ChatPeerRow.swift", ".rafuReading(13.5"),
            ("Markdown/MarkdownPreviewView.swift", "followsReadingSize: true"),
            ("Markdown/MDXComponentView.swift", "followsReadingSize: true"),
        ] {
            let source = try String(
                contentsOf: AppearanceSource.root().appending(path: path), encoding: .utf8)
            #expect(source.contains(text), "\(path)")
        }
    }

    // MARK: Parts

    private func hiddenWindow(_ view: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    private static func first<Wanted: NSView>(_ type: Wanted.Type, in view: NSView) -> Wanted? {
        if let view = view as? Wanted { return view }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }

    /// Indigo as a theme file of the user, with its own editor size.
    private static func theme(editorSize: Double?) throws -> RafuTheme {
        let size = editorSize.map { #","fonts":{"editor":{"size":\#($0)}}"# } ?? ""
        let json = """
            {"name":"Mine","appearance":"dark","ui":{"appBackground":"#111111",\
            "editorBackground":"#111111","elevatedBackground":"#222222","textPrimary":"#EEEEEE",\
            "textSecondary":"#AAAAAA","accent":"#E0A050","borderSubtle":"#333333",\
            "selection":"#333333"},"editor":{"background":"#111111","foreground":"#EEEEEE",\
            "cursor":"#EEEEEE","selectionBackground":"#333333","lineHighlight":"#222222"},\
            "syntax":{}\(size)}
            """
        return try JSONDecoder().decode(RafuTheme.self, from: Data(json.utf8))
    }

    private final class Probe {
        var theme: RafuTheme?
        func record(_ theme: RafuTheme) { self.theme = theme }
    }

    private struct ProbeView: View {
        @SwiftUI.Environment(\.rafuTheme) private var theme
        let probe: Probe
        var body: some View {
            let _ = probe.record(theme)
            Color.clear
        }
    }

    private struct EditorHost: View {
        @SwiftUI.Environment(\.rafuTheme) private var theme
        let document: EditorDocument
        var body: some View { CodeEditorView(document: document, theme: theme) }
    }

    @Observable
    final class Draft { var text = "" }

    private struct FieldHost: View {
        @Bindable var draft: Draft
        var body: some View {
            VStack {
                ChatMessageField(
                    text: $draft.text, prompt: "Message", handle: ChatMessageFieldHandle(),
                    press: { _ in false }, take: { _ in false }, focusChanged: { _ in },
                    dropChanged: { _ in })
                Spacer(minLength: 0)
            }
        }
    }
}

/// Counts what a terminal program would get as SIGWINCH.
private final class GridRecorder: TerminalViewDelegate {
    private(set) var sizes: [(Int, Int)] = []

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        sizes.append((newCols, newRows))
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func clipboardCopy(source: TerminalView, content: Data) {}
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
