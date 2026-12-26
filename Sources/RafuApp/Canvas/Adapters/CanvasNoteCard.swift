import AppKit
import SwiftUI

/// The body of a note card (review 7.8): rendered Markdown in Read mode, the
/// TextKit editor in Edit mode, and smaller faces when the board is zoomed out.
///
/// Inputs match the old `CanvasNoteEditor` call plus the board scale. The buffer
/// is owned by `CanvasBoardResources`, exactly as before; this view only reads
/// it when entering Read mode and never keeps the live text in observable state.
///
/// `showsInlineChrome: false` is the board card: its header has the pencil and
/// the Format bar. True is the side panel, with larger text. Drive Edit mode with
/// `CanvasNoteModel` (see `WorkspaceSession.canvasNoteModel(boardID:card:)`) and
/// show `CanvasNoteFormatBar(model:availableWidth:)` in the header.
struct CanvasNoteCard: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let presentationID: UUID?
    let isCurrentPresentation: Bool
    /// The board scale. Below 50% Edit mode asks the board to zoom to the card.
    var scale: Double = 1
    var showsInlineChrome = true

    var body: some View {
        if let buffer = session.canvasResources[board.id]?.note(for: card) {
            CanvasNoteSurface(
                card: card, board: board, session: session, buffer: buffer,
                presentationID: presentationID, isCurrentPresentation: isCurrentPresentation,
                scale: scale, showsInlineChrome: showsInlineChrome)
        } else {
            Color.clear
        }
    }
}

private struct CanvasNoteSurface: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.canvasNoteFormatBar) private var showsBarOnSelection
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let buffer: CanvasNoteBuffer
    let presentationID: UUID?
    let isCurrentPresentation: Bool
    let scale: Double
    let showsInlineChrome: Bool
    /// Parsed once when Read mode appears or the text changes; not per keystroke.
    @State private var rows: [CanvasNoteRow]?
    @State private var nodeIcons: [UUID: ConductorCLIID] = [:]
    @State private var isHovering = false
    @FocusState private var readFocused: Bool

    private var model: CanvasNoteModel { buffer.model }
    private var isActive: Bool { board.contentIsActive && board.focusedCardID == card.id }

    private var layout: CanvasNoteLayout {
        CanvasNoteLayout(showsInlineChrome ? .panel : .card, reading: sizes.reading)
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.isEditing, showsInlineChrome, !showsBarOnSelection {
                CanvasNoteFormatBar(
                    model: model, availableWidth: card.rect.width, showsEditingLabel: true)
                Divider()
            }
            ZStack {
                if model.isEditing {
                    CanvasNoteEditor(
                        card: card, board: board, session: session,
                        presentationID: presentationID,
                        isCurrentPresentation: isCurrentPresentation, layout: layout
                    )
                    .overlay(alignment: .top) {
                        if model.isEmpty {
                            CanvasNoteEmptyView(layout: layout, start: start)
                        }
                    }
                    .transition(.opacity)
                } else {
                    readContent
                        .rafuDeckFill(theme.palette.editorBackground, .underlay)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : RafuMotion.noteModeSwap, value: model.mode)
        }
        .overlay(alignment: .topTrailing) {
            if showsInlineChrome { modeButton }
        }
        .onHover { isHovering = $0 }
        .overlay {
            if showsInlineChrome, isActive {
                Rectangle().strokeBorder(theme.palette.focusRing, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .focusedSceneValue(\.canvasNoteEditing, model.isEditing ? model : nil)
        .onAppear {
            bind()
            refreshRows()
            if isActive, !model.isEditing { readFocused = true }
        }
        .onChange(of: model.readRevision) { _, _ in refreshRows() }
        .onChange(of: isActive) { _, active in
            if !active, model.isEditing { model.endEditing() }
            if active, !model.isEditing { readFocused = true }
        }
        .onDisappear { buffer.tools.closeAll() }
        .onChange(of: scale) { _, newScale in
            if model.isEditing, !CanvasNoteZoom.canEdit(atScale: newScale) { model.endEditing() }
        }
    }

    // MARK: Read mode

    @ViewBuilder
    private var readContent: some View {
        let face = CanvasNoteZoom.face(forScale: scale)
        switch face {
        case .full, .collapsedCode:
            if let rows {
                readView(rows, collapsesCode: face == .collapsedCode)
            } else {
                Color.clear
            }
        case .summary, .titleOnly:
            CanvasNoteSummaryFace(
                title: model.derivedTitle ?? card.title, excerpt: model.excerpt,
                progress: model.progressText, scale: scale, cardWidth: card.rect.width,
                titleOnly: face == .titleOnly
            )
            .contentShape(.rect)
            .onTapGesture { if !Self.isSelectionClick { board.selection = [card.id] } }
        }
    }

    /// The pencil, and the check mark that ends Edit mode.
    private var modeButton: some View {
        RafuIconButton(
            model.isEditing ? "Done editing" : "Edit note",
            icon: .system(model.isEditing ? "checkmark" : "pencil"),
            tooltip: model.isEditing ? "Done Editing" : "Edit Note",
            shortcut: model.isEditing ? "⌘↩" : "↩", size: 24, iconSize: 12
        ) {
            model.toggleEditing()
        }
        .opacity(isHovering || isActive ? 1 : 0)
        .animation(reduceMotion ? nil : RafuMotion.hoverIn, value: isHovering)
        .padding(6)
    }

    private func readView(_ rows: [CanvasNoteRow], collapsesCode: Bool) -> some View {
        CanvasNoteReadView(
            rows: rows, layout: layout, collapsesCode: collapsesCode, nodeIcons: nodeIcons,
            baseURL: CanvasNoteLink.baseURL(for: session.rootURL), imageRoot: session.rootURL,
            isActive: isActive, anchor: model.exitAnchor,
            consumeAnchor: { model.consumeExitAnchor() },
            actions: CanvasNoteReadActions(
                edit: { line, offset in model.beginEditing(atLine: line, anchorOffset: offset) },
                activate: { if !isActive, !Self.isSelectionClick { board.focus(card.id) } },
                toggleTask: toggleTask, toggleCheck: toggleCheck, nextCallout: nextCallout,
                move: { block, place in
                    if buffer.tools.move(block, to: place) { model.invalidateReadView() }
                }, showMenu: showBlockMenu, openLink: openLink, copyMarkdown: copyMarkdown,
                start: start),
            siblings: { block in
                let outline = CanvasNoteOutline(buffer.markdown)
                return outline.blocks.indices.contains(block) ? outline.siblings(of: block) : []
            }
        )
        .focusable()
        .focused($readFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in handleReadKey(press) }
    }

    private func handleReadKey(_ press: KeyPress) -> KeyPress.Result {
        let blocked: EventModifiers = [.command, .control, .option]
        if press.key == .return, press.modifiers.isDisjoint(with: blocked) {
            return model.beginEditing() ? .handled : .ignored
        }
        if press.key == "z", press.modifiers.contains(.command),
            !press.modifiers.contains(.option)
        {
            let redo = press.modifiers.contains(.shift)
            guard redo ? buffer.canRedo : buffer.canUndo else { return .ignored }
            if redo { buffer.redo() } else { buffer.undo() }
            model.invalidateReadView()
            return .handled
        }
        if buffer.isEmpty, press.modifiers.isDisjoint(with: blocked),
            Self.isTypedText(press.characters)
        {
            if model.beginEditing() { buffer.insertInitialText(press.characters) }
            return .handled
        }
        return .ignored
    }

    /// A ⌘- or ⇧-click changes the board selection through the board's
    /// body-click monitor (`CanvasBodyClick`); the note's own tap must not
    /// replace that selection on mouse-up.
    private static var isSelectionClick: Bool {
        let flags = NSEvent.modifierFlags
        return flags.contains(.command) || flags.contains(.shift)
    }

    private static func isTypedText(_ characters: String) -> Bool {
        !characters.isEmpty
            && characters.unicodeScalars.allSatisfy {
                $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value)
            }
    }

    private func toggleTask(_ index: Int) {
        if !isActive { board.focus(card.id) }
        guard buffer.toggleTask(at: index) else { return }
        model.invalidateReadView()
    }

    private func toggleCheck(_ offset: Int) {
        if !isActive { board.focus(card.id) }
        if buffer.toggleCheck(at: offset) { model.invalidateReadView() }
    }

    private func nextCallout(_ block: Int) {
        if !isActive { board.focus(card.id) }
        let blocks = CanvasNoteOutline(buffer.markdown).blocks
        guard blocks.indices.contains(block),
            buffer.apply(
                CanvasNoteBlockEdits.nextCallout(blocks[block], in: buffer.markdown),
                actionName: "Change Callout")
        else { return }
        model.invalidateReadView()
    }

    private func showBlockMenu(_ block: Int) {
        buffer.tools.theme = theme
        buffer.tools.showBlockMenu(
            block, anchor: CGRect(origin: NSEvent.mouseLocation, size: .zero))
    }

    private func start(_ kind: CanvasNoteBlockKind) {
        guard model.beginEditing() else { return }
        buffer.start(kind)
    }

    private func openLink(_ url: URL) {
        if let id = CanvasNoteMentionTarget.node(of: url) {
            let target = CanvasCardID(rawValue: id)
            guard board.cards.contains(where: { $0.id == target }) else {
                NSSound.beep()
                return
            }
            // Shows the card. It starts nothing and takes no keyboard focus.
            board.revealCard(target)
            board.select([target])
            return
        }
        switch CanvasNoteLink.classify(url, root: session.rootURL) {
        case .workspaceFile(let path): session.openCanvasFile(path)
        case .external(let target): NSWorkspace.shared.open(target)
        case .ignored: NSSound.beep()
        }
    }

    private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(buffer.markdown, forType: .string)
    }

    private func refreshRows() {
        rows = CanvasNoteRow.rows(
            in: buffer.markdown, layout: layout,
            baseURL: CanvasNoteLink.baseURL(for: session.rootURL))
        nodeIcons = session.canvasNoteNodeIcons(board: board)
    }

    /// Connects the model to this board so hooks work without the view.
    private func bind() {
        let id = card.id
        buffer.tools.theme = theme
        buffer.tools.targets = { [weak session, weak board] in
            guard let session, let board else { return [] }
            return session.canvasNoteTargets(board: board, excluding: id)
        }
        buffer.tools.watchBoard = { [weak board] changed in
            withObservationTracking {
                _ = board?.viewport
            } onChange: {
                Task { @MainActor in changed() }
            }
        }
        model.scale = { [weak board] in board?.viewport.scale ?? 1 }
        model.focusCard = { [weak board] in board?.focus(id) }
        model.zoomToCard = { [weak board] in
            guard let board, board.visibleSize.width > 0, board.visibleSize.height > 0,
                let target = board.cards.first(where: { $0.id == id })
            else { return }
            board.setViewport(
                CanvasNoteZoom.viewport(centering: target.rect, in: board.visibleSize))
        }
    }
}
