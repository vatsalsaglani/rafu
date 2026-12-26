import MarkdownUI
import SwiftUI

/// What a row of Read mode asks the note to do.
struct CanvasNoteReadActions {
    var edit: (_ line: Int?, _ offset: CGFloat?) -> Void
    var activate: () -> Void
    /// The index of a task that MarkdownUI draws.
    var toggleTask: (Int) -> Void
    /// The offset of the character between the brackets.
    var toggleCheck: (Int) -> Void
    var nextCallout: (_ block: Int) -> Void
    var move: (_ block: Int, _ place: Int) -> Void
    var showMenu: (_ block: Int) -> Void
    var openLink: (URL) -> Void
    var copyMarkdown: () -> Void
    var start: (CanvasNoteBlockKind) -> Void
    var changePicture: (_ block: Int, CanvasNotePictureEdits.Change) -> Void = { _, _ in }
    /// Opens the panel that chooses a picture for the empty frame `block`.
    var choosePicture: (_ block: Int) -> Void = { _ in }
    var header = CanvasNoteHeaderActions()
}

let canvasNoteViewportSpace = "canvasNoteViewport"

/// The note as the prototype draws it: one row for each block, with a handle
/// in the space at its left.
struct CanvasNoteReadView: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    let rows: [CanvasNoteRow]
    let layout: CanvasNoteLayout
    let collapsesCode: Bool
    let nodeIcons: [UUID: ConductorCLIID]
    let baseURL: URL?
    let imageRoot: URL?
    let isActive: Bool
    let anchor: CanvasNoteModel.ExitAnchor?
    let consumeAnchor: () -> Void
    let actions: CanvasNoteReadActions
    var header = CanvasNoteHeaderLook.none
    /// Covers and icons are on, so the menu has them.
    var hasCovers = false
    var images = CanvasNotePictureImages()
    var frames = CanvasNoteRowFrames()
    /// Lines that an agent wrote now, and whether their colour goes away.
    var fresh = IndexSet()
    var isFading = false
    /// The rows that can change places, for each row: `CanvasNoteOutline`.
    let siblings: (Int) -> [Int]
    @State private var inView = RafuRowsInView<Int>()
    @State private var drag: Drag?

    fileprivate struct Drag: Equatable {
        let block: Int
        var lineY: CGFloat
        var place: Int
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if header.space > 0 {
                        CanvasNoteHeader(look: header, layout: layout, actions: actions.header)
                            .frame(height: header.space, alignment: .top)
                            .zIndex(1)
                    }
                    if rows.isEmpty {
                        CanvasNoteEmptyView(layout: layout, start: actions.start)
                            .contentShape(.rect)
                            .onTapGesture(count: 2) { actions.edit(nil, nil) }
                    } else {
                        list
                    }
                }
            }
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.01) {
                inView.ids = Set($0)
            }
            .onChange(of: sizes.reading) {
                guard let top = inView.ids.min(), top != rows.first?.id else { return }
                proxy.scrollTo(top, anchor: .top)
            }
            .onAppear { scrollToAnchor(proxy) }
            .onChange(of: rows) { _, _ in scrollToAnchor(proxy) }
        }
        .coordinateSpace(.named(canvasNoteViewportSpace))
        .environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated { actions.openLink(url) }
                return .handled
            }
        )
        .simultaneousGesture(TapGesture().onEnded { actions.activate() })
        .contextMenu {
            Button("Edit Note") { actions.edit(nil, nil) }
            Button("Copy Note as Markdown", action: actions.copyMarkdown)
            if hasCovers {
                Divider()
                Button(header.cover == nil ? "Add a Cover" : "Change the Cover") {
                    actions.header.setCover(header.cover?.next ?? .thread)
                }
                if header.cover != nil {
                    Button("Remove the Cover") { actions.header.setCover(nil) }
                }
                Button("Choose an Icon…", action: actions.header.chooseIconAtPointer)
            }
        }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                CanvasNoteRowView(
                    row: row, layout: layout, collapsesCode: collapsesCode, nodeIcons: nodeIcons,
                    baseURL: baseURL, imageRoot: imageRoot, isDragged: drag?.block == row.block,
                    images: images, actions: actions
                )
                .equatable()
                .padding(.leading, layout.gutter)
                .modifier(
                    CanvasNoteHandleRow(
                        isActive: isActive, gutter: layout.gutter,
                        height: max(20, layout.body * layout.lineHeight),
                        showMenu: { actions.showMenu(row.block) },
                        drag: { dragged(row.block, to: $0) }, drop: { drop(row.block) })
                )
                .modifier(
                    CanvasNoteFreshRow(
                        isFresh: fresh.intersects(
                            integersIn: row.startLine..<(row.startLine + max(1, row.lineCount))),
                        isFading: isFading)
                )
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(Self.listSpace))
                } action: {
                    frames.rows[row.block] = $0
                }
                .onDisappear { frames.rows[row.block] = nil }
                .padding(.top, row.gap)
                .id(row.id)
            }
        }
        .scrollTargetLayout()
        .overlay(alignment: .topLeading) {
            if let drag {
                CanvasNoteDropLine().padding(.leading, layout.gutter).offset(y: drag.lineY - 1)
            }
            if let y = frames.dropLine {
                CanvasNoteDropLine().padding(.leading, layout.gutter).offset(y: y - 1)
            }
        }
        .background { CanvasNoteRowAnchor(frames: frames) }
        .coordinateSpace(.named(Self.listSpace))
        .padding(.leading, layout.leading - layout.gutter)
        .padding(.trailing, layout.trailing)
        .padding(.top, layout.top).padding(.bottom, layout.bottom)
        .frame(maxWidth: CanvasNoteLayout.maximumWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
        .textSelection(.enabled)
    }

    nonisolated fileprivate static let listSpace = "canvasNoteRows"

    private func dragged(_ block: Int, to y: CGFloat) {
        // Rows out of view have no frame; the block lands between those in view.
        let family = siblings(block)
        guard let from = family.firstIndex(of: block) else { return }
        let shown = family.indices.filter { frames.rows[family[$0]] != nil }
        let spans = shown.map { index -> ClosedRange<CGFloat> in
            let frame = frames.rows[family[index]] ?? .zero
            return frame.minY...max(frame.minY, frame.maxY)
        }
        guard let first = shown.first, let last = spans.last else { return }
        let gap = CanvasNoteDrop.gap(at: y, frames: spans)
        drag = Drag(
            block: block, lineY: gap < spans.count ? spans[gap].lowerBound : last.upperBound,
            place: CanvasNoteDrop.place(gap: gap + first, from: from))
    }

    private func drop(_ block: Int) {
        guard let drag, drag.block == block else { return }
        self.drag = nil
        actions.move(block, drag.place)
    }

    /// After Edit mode, brings the block with the caret back to where the caret was.
    private func scrollToAnchor(_ proxy: ScrollViewProxy) {
        guard let anchor, !rows.isEmpty else { return }
        let target = rows.last { $0.startLine <= anchor.line } ?? rows[0]
        let point = UnitPoint(x: 0, y: anchor.fraction)
        consumeAnchor()
        Task {
            await Task.yield()
            proxy.scrollTo(target.id, anchor: point)
        }
    }
}

/// Frames of the rows in view. Not observed: only a drag and a drop read them.
@Observable
final class CanvasNoteRowFrames {
    @ObservationIgnored var rows: [Int: CGRect] = [:]
    /// Behind the rows, with the same edges.
    @ObservationIgnored weak var anchor: NSView?
    /// Where a picture lands.
    var dropLine: CGFloat?
}

/// Gives a drop on the window its place between the rows.
private struct CanvasNoteRowAnchor: NSViewRepresentable {
    let frames: CanvasNoteRowFrames

    final class Anchor: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { frames.anchor = view }
}

// MARK: - The block handle

/// Six dots. Drag to move the block, click for its menu.
struct CanvasNoteGripDots: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 10
            for x in [3.0, 7.0] {
                for y in [3.0, 7.0, 11.0] {
                    context.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: (x - 1.1) * scale, y: (y - 1.1) * scale, width: 2.2 * scale,
                                height: 2.2 * scale)), with: .color(color))
                }
            }
        }
        .frame(width: 10, height: 14)
    }

    static let help =
        "Drag to move. Click for the block menu. Option-Up and Option-Down also move."
}

/// The line that shows where the block lands.
struct CanvasNoteDropLine: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [theme.palette.accent, theme.palette.violet], startPoint: .leading,
                    endPoint: .trailing)
            )
            .frame(height: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct CanvasNoteHandleRow: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    let isActive: Bool
    let gutter: CGFloat
    let height: CGFloat
    let showMenu: () -> Void
    let drag: (CGFloat) -> Void
    let drop: () -> Void
    @State private var isHovering = false
    @State private var isOnGrip = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if isActive {
                    CanvasNoteGripDots(
                        color: isOnGrip ? theme.palette.textPrimary : theme.palette.textMuted
                    )
                    .frame(width: 16, height: 20)
                    .background(
                        isOnGrip ? theme.palette.hover : .clear, in: .rect(cornerRadius: 4)
                    )
                    .frame(width: gutter, height: height, alignment: .trailing)
                    .contentShape(.rect)
                    .onHover { isOnGrip = $0 }
                    .onTapGesture(perform: showMenu)
                    .gesture(
                        DragGesture(
                            minimumDistance: 3,
                            coordinateSpace: .named(CanvasNoteReadView.listSpace)
                        )
                        .onChanged { drag($0.location.y) }
                        .onEnded { _ in drop() }
                    )
                    .help(CanvasNoteGripDots.help)
                    .opacity(isHovering ? 1 : 0)
                    .animation(reduceMotion ? nil : RafuMotion.hoverIn, value: isHovering)
                    .accessibilityElement()
                    .accessibilityLabel("Block menu")
                    .accessibilityHint(CanvasNoteGripDots.help)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, showMenu)
                }
            }
            .contentShape(.rect)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Rows

/// Equatable so a change draws only the rows that it touched.
private struct CanvasNoteRowView: View, Equatable {
    @Environment(\.rafuTheme) private var theme
    let row: CanvasNoteRow
    let layout: CanvasNoteLayout
    let collapsesCode: Bool
    let nodeIcons: [UUID: ConductorCLIID]
    let baseURL: URL?
    let imageRoot: URL?
    let isDragged: Bool
    let images: CanvasNotePictureImages
    let actions: CanvasNoteReadActions

    static func == (left: CanvasNoteRowView, right: CanvasNoteRowView) -> Bool {
        left.row == right.row && left.layout == right.layout
            && left.collapsesCode == right.collapsesCode && left.nodeIcons == right.nodeIcons
            && left.baseURL == right.baseURL && left.imageRoot == right.imageRoot
            && left.isDragged == right.isDragged
    }

    var body: some View {
        face
            .opacity(isDragged ? 0.35 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .simultaneousGesture(
                SpatialTapGesture(count: 2, coordinateSpace: .named(canvasNoteViewportSpace))
                    .onEnded { actions.edit(row.startLine, $0.location.y) })
    }

    @ViewBuilder private var face: some View {
        switch row.face {
        case .heading(let level, let isTitle):
            text(heading(level, isTitle)).accessibilityAddTraits(.isHeader)
        case .paragraph: text(plain)
        case .bullet: item { marker("•") }
        case .number(let number): item { marker("\(number).") }
        case .task(let isDone, let offset):
            HStack(alignment: .top, spacing: 0) {
                CanvasNoteCheckBox(isDone: isDone, layout: layout) { actions.toggleCheck(offset) }
                text(isDone ? done : plain)
            }
            .padding(.leading, indent)
        case .quote:
            HStack(spacing: 0) {
                Rectangle().fill(theme.palette.accent).frame(width: 2.5)
                text(quote).padding(.leading, 11)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 1)
        case .callout(let kind, let name):
            CanvasNoteCalloutView(kind: kind, name: name, layout: layout) {
                actions.nextCallout(row.block)
            } content: {
                text(plain)
            }
        case .code:
            markdown(row.markdown).padding(.vertical, 4).padding(.leading, -2)
        case .table: markdown(row.markdown).padding(.vertical, 6).padding(.leading, -2)
        case .rule:
            Rectangle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: theme.palette.borderStrong, location: 0.12),
                            .init(color: theme.palette.borderStrong, location: 0.88),
                            .init(color: .clear, location: 1),
                        ], startPoint: .leading, endPoint: .trailing)
                )
                .frame(height: 1).frame(height: 22)
                .accessibilityLabel("Divider")
        case .picture(let picture) where picture.path.isEmpty:
            CanvasNoteEmptyFrame(layout: layout) { actions.choosePicture(row.block) }
        case .picture(let picture):
            CanvasNoteFigure(picture: picture, images: images, layout: layout) {
                actions.changePicture(row.block, $0)
            }
        }
    }

    private var indent: CGFloat { CGFloat(row.depth) * layout.markerWidth }

    private func item(@ViewBuilder marker: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 0) {
            marker()
            text(plain)
        }
        .padding(.leading, indent)
    }

    private func marker(_ text: String) -> some View {
        let font = layout.font()
        let extra = CanvasNoteLayout.extraLine(font, height: layout.lineHeight)
        return Text(text)
            .font(Font(font)).monospacedDigit()
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
            .padding(.trailing, layout.body * 0.55)
            .frame(minWidth: layout.markerWidth, alignment: .trailing)
            .padding(.vertical, extra / 2 + 1)
            .accessibilityHidden(text == "•")
    }

    @ViewBuilder private func text(_ look: CanvasNoteTextLook) -> some View {
        if let inline = row.inline {
            CanvasNoteInlineText(inline: inline, look: look, nodeIcons: nodeIcons)
        } else {
            markdown(row.markdown)
        }
    }

    private func markdown(_ text: String) -> some View {
        CanvasNoteMarkdownView(
            text: text, row: row, layout: layout, collapsesCode: collapsesCode, baseURL: baseURL,
            imageRoot: imageRoot, toggleTask: actions.toggleTask)
    }

    // MARK: Looks

    private var plain: CanvasNoteTextLook {
        CanvasNoteTextLook(
            font: layout.font(), boldFont: layout.font(isBold: true),
            italicFont: layout.font(isItalic: true), codeFont: layout.mono(),
            lineHeight: layout.lineHeight, color: theme.palette.textPrimary)
    }

    private var done: CanvasNoteTextLook {
        var look = plain
        look.color = theme.palette.textMuted
        look.isStruck = true
        return look
    }

    private var quote: CanvasNoteTextLook {
        CanvasNoteTextLook(
            font: layout.font(isItalic: true, isSerif: true),
            boldFont: layout.font(isBold: true, isItalic: true, isSerif: true),
            italicFont: layout.font(isSerif: true), codeFont: layout.mono(),
            lineHeight: layout.lineHeight, color: theme.palette.textSecondary)
    }

    private func heading(_ level: Int, _ isTitle: Bool) -> CanvasNoteTextLook {
        let font = layout.headingFont(level, isTitle: isTitle)
        return CanvasNoteTextLook(
            font: font, boldFont: font, italicFont: CanvasNoteLayout.italic(font),
            codeFont: .rafuMonospaced(ofSize: font.pointSize * 0.9, weight: .medium),
            lineHeight: layout.headingLineHeight(level, isTitle: isTitle),
            color: theme.palette.textPrimary, kerning: isTitle ? -0.01 * font.pointSize : 0)
    }
}

/// The box of a task: accent with a check mark when it is done.
struct CanvasNoteCheckBox: View {
    @Environment(\.rafuTheme) private var theme
    let isDone: Bool
    let layout: CanvasNoteLayout
    let toggle: () -> Void

    var body: some View {
        let side = layout.body * 1.05
        Button(action: toggle) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(isDone ? theme.palette.accent : .clear)
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(
                        isDone ? theme.palette.accent : theme.palette.borderStrong, lineWidth: 1.5)
                if isDone {
                    CanvasNoteCheckMark()
                        .stroke(
                            theme.palette.onAccent,
                            style: .init(lineWidth: side / 9, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: layout.body * 0.8, height: layout.body * 0.8)
                }
            }
            .frame(width: side, height: side)
            .padding(.leading, layout.body * 0.15).padding(.trailing, layout.body * 0.5)
            .padding(.vertical, layout.body * 0.3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(isDone ? "Mark as not done" : "Mark as done")
        .accessibilityLabel(isDone ? "Completed task" : "Task")
    }
}

nonisolated private struct CanvasNoteCheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 12
        return Path { path in
            path.move(to: CGPoint(x: 2.6 * unit, y: 6.3 * unit))
            path.addLine(to: CGPoint(x: 4.9 * unit, y: 8.6 * unit))
            path.addLine(to: CGPoint(x: 9.4 * unit, y: 3.6 * unit))
        }
    }
}

/// The box of a callout. A click on its icon changes the kind.
private struct CanvasNoteCalloutView<Content: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let kind: CanvasNoteCallout
    let name: String
    let layout: CanvasNoteLayout
    let change: () -> Void
    @ViewBuilder let content: Content
    @State private var isHovering = false

    private var icon: CanvasNoteIcon {
        switch kind {
        case .note: .note
        case .tip: .tip
        case .warning: .warning
        }
    }

    var body: some View {
        let colors = CanvasNoteColors(palette: theme.palette)
        let color = colors.callout(kind)
        HStack(alignment: .top, spacing: 8) {
            Button(action: change) {
                CanvasNoteIconView(icon: icon, size: 15)
                    .foregroundStyle(color)
                    .frame(width: 20, height: 22)
                    .background(
                        isHovering ? color.opacity(0.18) : .clear, in: .rect(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help("Kind: \(name.lowercased()). Click to change.")
            .accessibilityLabel("Callout, \(name.lowercased())")
            .accessibilityHint("Changes the kind")
            content.padding(.leading, 2)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(colors.calloutFill(kind), in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: color, location: 0),
                            .init(
                                color: contrast == .increased ? color : color.opacity(0.18),
                                location: 0.55),
                        ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }
        .padding(.vertical, 4).padding(.leading, -2)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - MarkdownUI rows

/// Code, tables, and text with pictures or more than one block, through the
/// shared MarkdownUI boundary.
private struct CanvasNoteMarkdownView: View {
    let text: String
    let row: CanvasNoteRow
    let layout: CanvasNoteLayout
    let collapsesCode: Bool
    let baseURL: URL?
    let imageRoot: URL?
    let toggleTask: (Int) -> Void
    @State private var frames = CanvasNoteTaskFrames()

    var body: some View {
        rendered
            .markdownImageProvider(CanvasNoteImageProvider(root: imageRoot))
            .modifier(CanvasNoteMarkdownLook(layout: layout))
            .environment(
                \.canvasNoteTasks,
                row.taskCount > 0
                    ? CanvasNoteTaskContext(
                        frames: frames, firstTaskIndex: row.firstTaskIndex, toggle: toggleTask)
                    : nil
            )
            .canvasNoteBlockSpace()
    }

    @ViewBuilder private var rendered: some View {
        let shown =
            collapsesCode && row.face == .code
            ? CanvasNoteMarkdown.blocks(in: text).first.map {
                CanvasNoteMarkdown.text(
                    of: $0, collapsingCodeTo: CanvasNoteZoom.collapsedCodeLines)
            } ?? text : text
        if let baseURL {
            Markdown(shown, baseURL: baseURL, imageBaseURL: baseURL)
        } else {
            Markdown(shown)
        }
    }
}

private struct CanvasNoteMarkdownLook: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    let layout: CanvasNoteLayout

    func body(content: Content) -> some View {
        let palette = theme.palette
        content
            .markdownTextStyle {
                FontSize(layout.body)
                ForegroundColor(palette.textPrimary)
            }
            .markdownTextStyle(\.code) {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.9))
                BackgroundColor(palette.elevatedBackground)
            }
            .markdownTextStyle(\.strong) { FontWeight(.semibold) }
            .markdownTextStyle(\.link) {
                ForegroundColor(CanvasNoteColors(palette: palette).link)
                UnderlineStyle(.single)
            }
            .markdownBlockStyle(\.paragraph) { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(layout.lineHeight - 1.2))
                    .markdownMargin(top: 0, bottom: 6)
            }
            .markdownBlockStyle(\.listItem) { $0.label.markdownMargin(top: 2, bottom: 0) }
            .markdownBlockStyle(\.taskListMarker) { configuration in
                CanvasNoteTaskCheckbox(isCompleted: configuration.isCompleted)
            }
            .markdownBlockStyle(\.codeBlock) { configuration in
                CanvasNoteCodeBox(configuration: configuration, layout: layout)
            }
            .markdownBlockStyle(\.table) { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .markdownTableBorderStyle(
                            .init(.insideBorders, color: palette.borderSubtle, width: 1)
                        )
                        .markdownTableBackgroundStyle(
                            .alternatingRows(.clear, .clear, header: palette.elevatedBackground)
                        )
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(palette.borderSubtle, lineWidth: 1)
                        }
                }
                .markdownMargin(top: 0, bottom: 0)
            }
            .markdownBlockStyle(\.tableCell) { configuration in
                configuration.label
                    .markdownTextStyle {
                        FontWeight(configuration.row == 0 ? .semibold : .regular)
                        FontSize(.em(0.92))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .frame(minWidth: 64, alignment: .leading)
            }
            .tint(CanvasNoteColors(palette: palette).link)
            .markdownCodeSyntaxHighlighter(
                CanvasNoteCodeHighlighter(theme: theme, font: layout.mono(0.88))
            )
            // Last: a theme replaces the styles that come after it.
            .markdownTheme(.basic)
    }
}

/// The colours of the shared highlighter, at the size of the note.
private struct CanvasNoteCodeHighlighter: CodeSyntaxHighlighter {
    let theme: RafuTheme
    let font: NSFont

    nonisolated func highlightCode(_ code: String, language: String?) -> Text {
        MainActor.assumeIsolated {
            let text = NSMutableAttributedString(
                attributedString: TreeSitterCodeSyntaxHighlighter.attributedString(
                    code: code, language: language, theme: theme))
            text.addAttribute(
                .font, value: font, range: NSRange(location: 0, length: text.length))
            return Text(AttributedString(text))
        }
    }
}

/// A fenced block: its language at the right, and a copy button on hover.
private struct CanvasNoteCodeBox: View {
    let configuration: CodeBlockConfiguration
    let layout: CanvasNoteLayout
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false

    private var language: String {
        configuration.language.flatMap { $0.isEmpty ? nil : $0 } ?? "text"
    }

    var body: some View {
        ScrollView(.horizontal) {
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .relativeLineSpacing(.em(0.35))
                .markdownTextStyle {
                    FontFamilyVariant(.monospaced)
                    FontSize(layout.body * 0.88)
                }
                .padding(.horizontal, 12).padding(.vertical, 13)
        }
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
        }
        .overlay(alignment: .topTrailing) {
            if isHovering {
                RafuIconButton(
                    "Copy code block", icon: "doc.on.doc", tooltip: "Copy code", size: 22,
                    iconSize: 10, action: copy
                )
                .padding(2)
            } else {
                Text(language)
                    .font(.rafu(10.5, design: .monospaced))
                    .foregroundStyle(theme.palette.textMuted)
                    .padding(.trailing, 7).padding(.top, 5)
                    .allowsHitTesting(false)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu { Button("Copy Code", action: copy) }
        .markdownMargin(top: 0, bottom: 0)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(configuration.content, forType: .string)
    }
}

/// Images in a note come from workspace paths only. Remote and outside-workspace
/// images show a placeholder and nothing is fetched.
struct CanvasNoteImageProvider: MarkdownUI.ImageProvider {
    let root: URL?

    @ViewBuilder
    func makeImage(url: URL?) -> some View {
        if let url, case .workspaceFile = CanvasNoteLink.classify(url, root: root) {
            LocalFileImageProvider().makeImage(url: url)
        } else {
            Image(systemName: "photo")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Image not shown")
        }
    }
}
