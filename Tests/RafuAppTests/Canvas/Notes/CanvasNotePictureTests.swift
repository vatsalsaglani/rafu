import AppKit
import SwiftUI
import Testing

@testable import RafuApp

/// Off in a normal run. `RAFU_NOTE_PICS=<folder>` draws the parts of a note as
/// they are in the prototype (`docs/plans/look-and-feel/notes.html`), one
/// picture for each part and theme, for a side-by-side sheet. The windows are
/// not on a screen.
@Suite("Pictures of the notes", .serialized)
@MainActor
struct CanvasNotePictureTests {
    private nonisolated static let folder = ProcessInfo.processInfo.environment["RAFU_NOTE_PICS"]

    private nonisolated static let claude = UUID(
        uuidString: "00000000-0000-0000-0000-000000007F3A")!
    private nonisolated static let codex = UUID(
        uuidString: "00000000-0000-0000-0000-000000004C1E")!
    private static let icons: [UUID: ConductorCLIID] = [claude: .claudeCode, codex: .codex]

    nonisolated static let flow = """
        # Board flow

        How a message goes from [@Claude](rafu://node/\(claude)) to [@Codex](rafu://node/\(codex)) \
        on the Ensemble board. Agents read this note as **plain Markdown**.

        > [!TIP]
        > Type `/` for blocks. Select text for the format bar.

        ## Steps

        1. Claude calls `send_message`.
        2. Rafu holds it until Codex ends its turn.
        3. Codex replies in the linked terminal.

        ## Open questions

        - [x] Does a paused link keep the message?
        - [ ] Show the hold time on the edge

        > Every change an agent makes is visible and can be undone.
        """
    nonisolated static let blocks = """
        ---

        | Agent  | Task  | State |
        | ------ | ----- | ----- |
        | Claude | Plan  | Done  |
        | Codex  | Build | Runs  |

        ```mermaid
        flowchart LR
          Claude --> Rafu --> Codex
        ```

        ```swift
        board.select([card.id])
        ```

        > [!WARNING]
        > A note holds at most 64 KiB of Markdown.
        """
    static let extra = """
        # Heading 1 at the top

        # Heading 1

        ## Heading 2

        ### Heading 3

        Text with **bold**, *italic*, ~~struck~~, `code`, ==highlight== and a \
        [link](https://example.com).

        - Bulleted list with a line that is so long that it must go on below its own text
          - An item below it
          - [x] A task below it
        - Last item

        > [!NOTE]
        > A note.
        """

    @Test("Draw", .enabled(if: folder != nil), arguments: ["indigo", "khadi"])
    func draw(_ name: String) async throws {
        let theme = RafuThemeCatalog.resolved(identifier: name, systemScheme: .dark)
        let card = CanvasNoteLayout(.card)
        let panel = CanvasNoteLayout(.panel)
        for (place, layout, size) in [
            ("panel", panel, CGSize(width: 440, height: 560)),
            ("card", card, CGSize(width: 392, height: 430)),
        ] {
            try await save(read(Self.flow, layout), size, "\(place)-read", theme)
            try await save(read(Self.blocks, layout), size, "\(place)-blocks", theme)
            try await save(read(Self.extra, layout), size, "\(place)-extra", theme)
            try await save(
                read("", layout), CGSize(width: size.width, height: 200),
                "\(place)-empty", theme)
            try await save(edit(Self.flow, layout, theme), size, "\(place)-edit", theme)
            try await save(edit(Self.extra, layout, theme), size, "\(place)-edit-extra", theme)
        }
        for (part, title) in [("mini", false), ("micro", true)] {
            try await save(
                CanvasNoteSummaryFace(
                    title: "Board flow",
                    excerpt:
                        "How a message goes from Claude to Codex on the Ensemble board. Agents read this note as plain Markdown.",
                    progress: "1/2", scale: 1, cardWidth: 206, titleOnly: title),
                CGSize(width: 206, height: title ? 44 : 90), part, theme)
        }
        let agent = [
            CanvasNoteMentionTarget(
                id: Self.claude, title: "Claude", isAgent: true, hint: "agent",
                icon: .agent(.claudeCode)),
            .init(
                id: Self.codex, title: "Codex", isAgent: true, hint: "agent", icon: .agent(.codex)),
            .init(
                id: UUID(), title: "Antigravity", isAgent: true, hint: "agent",
                icon: .agent(.antigravity)),
            .init(
                id: UUID(), title: "Grok Build", isAgent: true, hint: "agent",
                icon: .agent(.grokBuild)),
            .init(id: UUID(), title: "Note 2", isAgent: false, hint: "note", icon: .drawn(.card)),
            .init(id: UUID(), title: "Frame", isAgent: false, hint: "frame", icon: .drawn(.frame)),
            .init(
                id: UUID(), title: "localhost:8777", isAgent: false, hint: "web page",
                icon: .drawn(.web)),
        ]
        for (part, kind, items) in [
            ("menu-slash", CanvasNoteMenuModel.Kind.slash, CanvasNoteMenuItem.slash),
            ("menu-filter", .slash, CanvasNoteMenuItem.filtered("he")),
            ("menu-none", .slash, []),
            ("menu-mention", .mention, CanvasNoteMenuItem.mentions(agent, "")),
            ("menu-block", .block, CanvasNoteMenuItem.block(.callout("TIP"))),
            ("menu-rest", .slash, Array(CanvasNoteMenuItem.slash.suffix(7))),
        ] {
            let model = CanvasNoteMenuModel(kind: kind, items: items) { _ in }
            try await save(CanvasNoteMenuView(model: model).padding(8), nil, part, theme)
        }
        for isLink in [false, true] {
            let model = CanvasNoteBarModel(
                perform: { _ in }, showTurnMenu: {}, beginLink: {}, endLink: { _ in })
            model.isLink = isLink
            try await save(
                CanvasNoteSelectionBar(model: model).padding(8), nil,
                isLink ? "bar-link" : "bar", theme)
        }
        // A drag: start, middle, end.
        let outline = CanvasNoteOutline(Self.flow)
        let moved = try #require(
            CanvasNoteBlockEdits.move(1, to: 2, in: Self.flow, outline: outline))
        let after = (Self.flow as NSString).replacingCharacters(
            in: moved.range, with: moved.replacement)
        for (step, text, drag) in [
            ("start", Self.flow, nil), ("middle", Self.flow, 1), ("end", after, nil as Int?),
        ] {
            try await save(
                edit(text, panel, theme, drag: drag), CGSize(width: 440, height: 360),
                "drag-\(step)", theme)
        }
    }

    private func read(_ source: String, _ layout: CanvasNoteLayout) -> some View {
        CanvasNoteReadView(
            rows: CanvasNoteRow.rows(in: source, layout: layout, baseURL: nil), layout: layout,
            collapsesCode: false, nodeIcons: Self.icons, baseURL: nil, imageRoot: nil,
            isActive: true, anchor: nil, consumeAnchor: {},
            actions: CanvasNoteReadActions(
                edit: { _, _ in }, activate: {}, toggleTask: { _ in }, toggleCheck: { _ in },
                nextCallout: { _ in }, move: { _, _ in }, showMenu: { _ in }, openLink: { _ in },
                copyMarkdown: {}, start: { _ in }), siblings: { _ in [] })
    }

    private func edit(
        _ source: String, _ layout: CanvasNoteLayout, _ theme: RafuTheme, drag: Int? = nil
    ) -> some View {
        let buffer = CanvasNoteBuffer(snapshot: source)
        buffer.textView.setSelectedRange(NSRange(location: 0, length: 0))
        buffer.tools.theme = theme
        buffer.model.beginEditing()
        buffer.setKeyHandling(false)
        return Mounted(buffer: buffer) { size in
            buffer.scrollView.frame = CGRect(origin: .zero, size: size)
            buffer.textView.frame.size = size
            buffer.apply(style: CanvasNoteEditStyle(palette: theme.palette, layout: layout))
            buffer.scrollView.drawsBackground = false
            buffer.textView.drawsBackground = false
            let outline = CanvasNoteOutline(source)
            if let line = buffer.textView.firstLine(at: outline.blocks[1].range.location) {
                buffer.tools.pointerMoved(to: CGPoint(x: 60, y: line.midY))
            }
            if let drag,
                let frame = buffer.textView.frame(of: outline.blocks[drag + 1].range)
            {
                buffer.tools.beginDrag()
                buffer.tools.drag(to: frame.maxY)
            }
        }
    }

    private struct Mounted: NSViewRepresentable {
        let buffer: CanvasNoteBuffer
        let prepare: (CGSize) -> Void

        final class Holder: NSView {
            var buffer: CanvasNoteBuffer?
            var prepare: ((CGSize) -> Void)?
            override func layout() {
                super.layout()
                guard bounds.width > 0, let work = prepare else { return }
                prepare = nil
                work(bounds.size)
            }
        }

        func makeNSView(context: Context) -> Holder {
            let view = Holder()
            view.buffer = buffer
            view.prepare = prepare
            view.addSubview(buffer.scrollView)
            return view
        }

        func updateNSView(_ view: Holder, context: Context) {}
    }

    private func save(_ view: some View, _ size: CGSize?, _ part: String, _ theme: RafuTheme)
        async throws
    {
        try await Self.save(view, size, part, theme)
    }

    static func save(_ view: some View, _ size: CGSize?, _ part: String, _ theme: RafuTheme)
        async throws
    {
        let folder = URL(filePath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let host = NSHostingView(
            rootView:
                view
                .frame(width: size?.width, height: size?.height)
                .background(theme.palette.editorBackground)
                .rafuTheme(theme).rafuTypeScope()
                .environment(\.rafuMotionLevel, .off))
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: 0), size: size ?? host.fittingSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        let bounds = host.bounds
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2),
                pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0))
        bitmap.size = bounds.size
        host.cacheDisplay(in: bounds, to: bitmap)
        let name = "\(part)-\(theme.isDark ? "indigo" : "khadi").png"
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: folder.appending(path: name))
    }
}
