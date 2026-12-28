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
    @Environment(\.canvasNoteCovers) private var hasCovers
    @Environment(\.canvasNoteLiveMarkdown) private var isLive
    @Environment(\.canvasNoteSamplePicture) private var samplePicture
    @Environment(\.canvasNoteSampleEditing) private var showsSampleEditing
    @Environment(\.rafuMotionLevel) private var motion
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
    /// The icon at the start of the title.
    @State private var icon: String?
    @FocusState private var readFocused: Bool

    private var model: CanvasNoteModel { buffer.model }
    private var isActive: Bool { board.contentIsActive && board.focusedCardID == card.id }

    private var layout: CanvasNoteLayout {
        CanvasNoteLayout(showsInlineChrome ? .panel : .card, reading: sizes.reading)
    }

    /// Edit mode, or the picture of it on the Customize page.
    private var showsEditor: Bool { model.isEditing || showsSampleEditing }

    /// A link to a card that is not here any more looks different. The links
    /// of the sample note go to no real card.
    private var boardNodes: Set<UUID>? {
        guard samplePicture == nil else { return nil }
        return Set(board.cards.map(\.id.rawValue))
    }

    private var header: CanvasNoteHeaderLook {
        guard hasCovers else { return .none }
        let cover = CanvasNoteCoverChoice(card: card)
        guard showsInlineChrome else { return CanvasNoteHeaderLook(cover: cover, isCard: true) }
        let shown = CanvasNoteHeaderIcon(emoji: icon, symbol: card.noteIcon)
        return .panel(
            cover: cover, icon: shown?.isAvailable == true ? shown : nil,
            isRawEdit: showsEditor && !isLive)
    }

    private var headerActions: CanvasNoteHeaderActions {
        CanvasNoteHeaderActions(
            removeCover: { session.setNoteCover(nil, of: card.id, on: board) },
            choose: { picker, anchor in
                buffer.tools.theme = theme
                session.showNotePicker(picker, for: card.id, on: board, anchor: anchor)
            })
    }

    var body: some View {
        VStack(spacing: 0) {
            if let proposal = buffer.agentChanges.waiting.first,
                let diff = buffer.agentChanges.diff
            {
                CanvasNoteAgentBanner(
                    proposal: proposal, diff: diff, changes: buffer.agentChanges
                )
            }
            note.overlay(alignment: .topTrailing) { corner }
        }
        .onHover { isHovering = $0 }
        .overlay {
            if showsInlineChrome, isActive {
                Rectangle().strokeBorder(theme.palette.focusRing, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .focusedSceneValue(\.canvasNoteEditing, model.isEditing ? model : nil)
        .modifier(
            CanvasNotePictureDrop(
                isOn: showsInlineChrome && samplePicture == nil, card: card.id, board: board,
                session: session, buffer: buffer)
        )
        .onAppear {
            bind()
            refreshRows()
            if isActive, !model.isEditing { readFocused = true }
        }
        .onChange(of: model.readRevision) { _, _ in refreshRows() }
        .onChange(of: model.titleIcon) { _, new in icon = new }
        .onChange(of: hasCovers) {
            buffer.tools.hasHeader = hasCovers
            refreshRows()
        }
        .environment(\.canvasNoteBoardNodes, boardNodes)
        .onChange(of: boardNodes) {
            nodeIcons = session.canvasNoteNodeIcons(board: board)
            buffer.live?.drawMentionsAgain()
        }
        .onChange(of: theme.name) { buffer.tools.theme = theme }
        .onChange(of: motion, initial: true) { buffer.agentChanges.motion = motion }
        .onChange(of: isActive) { _, active in
            if !active, model.isEditing { model.endEditing() }
            if active, !model.isEditing { readFocused = true }
        }
        .onDisappear {
            buffer.tools.closeAll()
            buffer.tools.closePicker()
            buffer.pictures.releaseAll()
        }
        .onChange(of: scale) { _, newScale in
            if model.isEditing, !CanvasNoteZoom.canEdit(atScale: newScale) { model.endEditing() }
        }
    }

    private var note: some View {
        VStack(spacing: 0) {
            if model.isEditing, showsInlineChrome, !showsBarOnSelection {
                CanvasNoteFormatBar(
                    model: model, availableWidth: card.rect.width, showsEditingLabel: true)
                Divider()
            }
            ZStack {
                if showsEditor {
                    CanvasNoteEditor(
                        card: card, board: board, session: session,
                        presentationID: presentationID,
                        isCurrentPresentation: isCurrentPresentation, layout: layout,
                        header: header, headerActions: headerActions
                    )
                    .overlay(alignment: .top) {
                        if model.isEmpty {
                            CanvasNoteEmptyView(layout: layout, start: start)
                                .padding(.top, header.space)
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
                titleOnly: face == .titleOnly,
                picture: firstPicture.flatMap { buffer.pictures.image(for: $0) }
            )
            .task(id: firstPicture) {
                if let firstPicture {
                    _ = buffer.pictures.image(for: firstPicture, isNeeded: true)
                }
            }
            .contentShape(.rect)
            .onTapGesture { if !Self.isSelectionClick { board.selection = [card.id] } }
        }
    }

    private var firstPicture: CanvasNotePicture? {
        rows?.lazy.compactMap {
            if case .picture(let picture) = $0.face, !picture.path.isEmpty { picture } else { nil }
        }.first
    }

    /// The change of an agent, the tools of a note with no header, and the
    /// pencil.
    @ViewBuilder private var corner: some View {
        let mark = buffer.agentChanges.mark
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 2) {
                if let mark {
                    CanvasNoteAgentChip(
                        mark: mark, changes: buffer.agentChanges, isCard: !showsInlineChrome
                    )
                    .transition(
                        motion == .full
                            ? .opacity.combined(with: .offset(y: -3)) : .opacity)
                } else if showsInlineChrome, hasCovers, header.space == 0, isHovering || isActive {
                    CanvasNoteAddButtons(look: header, actions: headerActions)
                        .opacity(isHovering ? 1 : 0)
                }
                if showsInlineChrome { modeButton }
            }
            if let mark, buffer.agentChanges.showsMarkDiff {
                CanvasNoteDiffView(diff: mark.diff)
                    .padding(8)
                    .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 9))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
                    }
                    .frame(maxWidth: 420)
                    .padding(.leading, 10).padding(.trailing, 4)
            }
        }
        .padding(.top, 6).padding(.trailing, 6)
        .animation(motion.once(.easeOut(duration: 0.18)), value: mark?.id)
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
                start: start, changePicture: changePicture, choosePicture: choosePicture,
                header: headerActions),
            header: header, hasCovers: hasCovers, images: buffer.pictures,
            frames: buffer.rowFrames, fresh: buffer.agentChanges.freshLines,
            isFading: buffer.agentChanges.isFading,
            siblings: { block in
                let outline = CanvasNoteOutline(buffer.markdown)
                return outline.blocks.indices.contains(block) ? outline.siblings(of: block) : []
            }
        )
        .focusable()
        .focused($readFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in handleReadKey(press) }
        .onPasteCommand(of: [.fileURL, .png, .tiff]) { _ in buffer.pastePicture(from: .general) }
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

    private func changePicture(_ block: Int, _ change: CanvasNotePictureEdits.Change) {
        if !isActive { board.focus(card.id) }
        let outline = CanvasNoteOutline(buffer.markdown)
        if buffer.apply(
            CanvasNotePictureEdits.change(
                change, of: block, in: buffer.markdown, outline: outline),
            actionName: change == .remove ? "Remove Image" : "Change Image")
        {
            model.invalidateReadView()
        }
    }

    private func choosePicture(_ block: Int) {
        let blocks = CanvasNoteOutline(buffer.markdown).blocks
        guard blocks.indices.contains(block) else { return }
        // The picture replaces the frame that has the caret.
        buffer.textView.setSelectedRange(
            NSRange(location: blocks[block].range.location, length: 0))
        buffer.tools.choosePicture()
    }

    private func start(_ kind: CanvasNoteBlockKind) {
        guard model.beginEditing() else { return }
        buffer.start(kind)
    }

    private func openLink(_ url: URL) {
        if let id = CanvasNoteMentionTarget.node(of: url) {
            Self.show(id, on: board, session: session)
            return
        }
        switch CanvasNoteLink.classify(url, root: session.rootURL) {
        case .workspaceFile(let path): session.openCanvasFile(path)
        case .external(let target): NSWorkspace.shared.open(target)
        case .ignored: NSSound.beep()
        }
    }

    /// Shows the card. It starts nothing and takes no keyboard focus.
    /// In Chat view the board is not visible, so the chat shows it.
    private static func show(
        _ node: UUID, on board: CanvasBoardState, session: WorkspaceSession
    ) {
        let target = CanvasCardID(rawValue: node)
        guard let card = board.cards.first(where: { $0.id == target }) else {
            NSSound.beep()
            return
        }
        if EnsembleViewSwitching.mode(for: board.id, in: .ensemble) == .chat {
            EnsembleChatViewStates.shared.state(for: board).show(card, on: board, session: session)
            return
        }
        board.revealCard(target)
        board.select([target])
    }

    private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(buffer.markdown, forType: .string)
    }

    private func refreshRows() {
        rows = CanvasNoteRow.rows(
            in: buffer.markdown, layout: layout,
            // The sample picture stands for a file of any workspace.
            baseURL: CanvasNoteLink.baseURL(
                for: session.rootURL
                    ?? (samplePicture == nil
                        ? nil : URL(filePath: "/", directoryHint: .isDirectory))),
            showsIcon: hasCovers && showsInlineChrome)
        buffer.pictures.count =
            rows?.count { if case .picture = $0.face { true } else { false } } ?? 1
        icon = model.titleIcon
        nodeIcons = session.canvasNoteNodeIcons(board: board)
    }

    /// Connects the model to this board so hooks work without the view.
    private func bind() {
        let id = card.id
        buffer.tools.theme = theme
        buffer.pictures.use(
            root: session.rootURL, pool: session.canvasImages, sample: samplePicture)
        let boardID = board.id
        let target = CanvasNotePictureTarget(card: id)
        buffer.tools.hasHeader = hasCovers
        buffer.tools.openPicker = { [weak session, weak board] picker, anchor in
            guard let session, let board else { return }
            session.showNotePicker(picker, for: id, on: board, anchor: anchor)
        }
        buffer.tools.choosePicture = { [weak session] in
            session?.chooseNotePicture(for: target, on: boardID)
        }
        buffer.textView.addPictures = { [weak session] content in
            guard let session else { return }
            Task {
                switch content {
                case .files(let urls):
                    await session.addNotePictures(files: urls, to: target, on: boardID)
                case .data(let data):
                    await session.addNotePictures([data], to: target, on: boardID)
                }
            }
        }
        buffer.tools.targets = { [weak session, weak board] in
            guard let session, let board else { return [] }
            return session.canvasNoteTargets(board: board, excluding: id)
        }
        let isSample = samplePicture != nil
        buffer.tools.node = { [weak session, weak board] node in
            guard let session, let board else { return .card }
            guard let card = board.cards.first(where: { $0.id.rawValue == node }) else {
                return isSample ? .card : .missing
            }
            return session.canvasNoteProgram(of: card).map(CanvasNoteNode.agent) ?? .card
        }
        buffer.tools.openNode = { [weak board, weak session] node in
            guard let board, let session else { return }
            Self.show(node, on: board, session: session)
        }
        buffer.live?.drawMentionsAgain()
        // The side panel stays where it is when the board moves.
        let isOnBoard = !showsInlineChrome
        buffer.tools.boardPlace = { [weak board] in
            guard isOnBoard, let board else { return nil }
            return CanvasNoteBoardPlace(
                viewport: board.viewport,
                rect: board.liveGeometry.rect(for: id)
                    ?? board.cards.first { $0.id == id }?.rect)
        }
        model.scale = { [weak board] in board?.viewportScale ?? 1 }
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
