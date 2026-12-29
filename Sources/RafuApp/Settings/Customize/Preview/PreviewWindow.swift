import SwiftUI

/// What the host gives the hosted views, and where the user moved the window.
@Observable
final class PreviewStageModel {
    var input: PreviewInput
    /// How far the user moved the window from the place of the camera.
    var pan = CGSize.zero
    /// The last change came from the pointer or a key, so it does not animate.
    var isDirect = true
    var showsFocus = false

    init(input: PreviewInput) { self.input = input }
}

/// Everything that the preview draws. It reads no stored setting by itself.
struct PreviewInput: Equatable {
    var theme: RafuTheme
    var look = CustomizePreviewLook()
    var scene = CustomizePreviewScene.editor
    var zoom = CustomizePreviewZoom.wholeWindow
    /// The row to go to and to mark.
    var target: CustomizeRow?
    /// Differs for each change of the page.
    var serial = 0

    static func == (left: Self, right: Self) -> Bool {
        left.theme.name == right.theme.name && left.look == right.look
            && left.scene == right.scene && left.zoom == right.zoom
            && left.target == right.target && left.serial == right.serial
    }
}

/// The sample window in its box: scaled, moved to one part, and the part marked.
struct PreviewStage: View {
    let model: PreviewStageModel
    let sample: PreviewSample

    var body: some View {
        let input = model.input
        let motion = input.look.values.motion
        GeometryReader { box in
            let part = input.target?.previewPart.flatMap { sample.place(of: $0) }
            let camera = PreviewCamera.showing(part, zoom: input.zoom, in: box.size)
                .moved(by: model.pan, in: box.size)
            ZStack(alignment: .topLeading) {
                PreviewWindow(input: input, sample: sample)
                    .frame(width: PreviewCamera.window.width, height: PreviewCamera.window.height)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
                    .background { PreviewWindowShadow() }
                    .coordinateSpace(.named(RafuPreviewPartFrames.space))
                if let part, let target = input.target {
                    PreviewRing(
                        serial: input.serial, isSoft: target.isMarkedShortly, motion: motion,
                        accent: input.theme.palette.accent, scale: camera.scale
                    )
                    .frame(width: part.width + 8, height: part.height + 8)
                    .offset(x: part.minX - 4, y: part.minY - 4)
                }
            }
            .frame(
                width: PreviewCamera.window.width, height: PreviewCamera.window.height,
                alignment: .topLeading
            )
            .animation(model.isDirect || motion != .full ? nil : Self.travel) {
                $0.scaleEffect(camera.scale, anchor: .topLeading).offset(camera.offset)
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
            .clipped()
            .overlay {
                if model.showsFocus {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(input.theme.palette.focusRing, lineWidth: 2)
                }
            }
        }
    }

    /// The camera goes to the part that changed.
    private static let travel = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.34)
}

/// The mark on the part that changed. It shows once for each change. On the
/// Ensemble it goes away again, so that it does not cover a card's own edge.
private struct PreviewRing: View {
    let serial: Int
    let isSoft: Bool
    let motion: RafuMotionLevel
    let accent: Color
    let scale: CGFloat
    @State private var opacity = 0.0
    @State private var growth = 1.0

    private static let rest = 0.75

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        shape.strokeBorder(accent, lineWidth: 1.5 / max(scale, 0.1))
            .background { shape.stroke(accent.opacity(0.22), lineWidth: 6) }
            .scaleEffect(growth)
            .opacity(opacity)
            .allowsHitTesting(false)
            .task(id: serial) { await show() }
    }

    private func show() async {
        opacity = 0
        growth = 1
        guard motion == .full else {
            if !isSoft {
                withAnimation(
                    motion.once(.linear(duration: 0.12), reduced: .linear(duration: 0.12))
                ) { opacity = Self.rest }
            }
            return
        }
        growth = 1.05
        withAnimation(.easeOut(duration: 0.27)) {
            opacity = 1
            growth = 1
        }
        guard (try? await Task.sleep(for: .seconds(isSoft ? 0.9 : 0.27))) != nil else { return }
        withAnimation(.easeOut(duration: isSoft ? 0.6 : 0.63)) {
            opacity = isSoft ? 0 : Self.rest
        }
    }
}

/// A 774 by 480 pt Rafu window from the app's own views.
struct PreviewWindow: View {
    let input: PreviewInput
    let sample: PreviewSample

    private var session: WorkspaceSession { sample.session }

    var body: some View {
        let look = input.look
        let values = look.values
        var sidebar = WorkbenchSidebarAppearance(values)
        if input.target?.hidesRunningWork == true { sidebar.runningWork = .off }
        return VStack(spacing: 0) {
            WindowTitlebarRow(session: session, isFullScreen: false, workspaces: nil)
                .overlay(alignment: .leading) { PreviewWindowButtons() }
            HStack(spacing: 0) {
                if look.edge == .leading { navigator }
                deck
                    .padding(
                        WorkbenchDeckLane.padding(
                            isSidebarCollapsed: session.isSidebarCollapsed
                                && values.sidebarStyle == .dock,
                            railDeckSideInset: WorkspaceActivityRail.deckSideInset, edge: look.edge)
                    )
                if look.edge == .trailing { navigator }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rafuFrameSurface(.app)
            WorkspaceStatusBar(session: session, showsAppItems: false)
        }
        // Frosted: the wallpaper of the page is behind the window. It has no
        // detail, so it needs no blur.
        .background(input.theme.palette.appBackground.opacity(look.surface.tintOpacity))
        .environment(\.rafuWindowSurface, look.surface)
        .environment(\.rafuColouredFileIcons, look.colouredFileIcons)
        // No loop runs in the preview.
        .environment(\.rafuMotionAllowed, false)
        .environment(\.rafuMotionLevel, values.motion)
        .environment(\.rafuSidebar, sidebar)
        .environment(
            \.workbenchWidestSidebar,
            WorkbenchSidebarLayout.widestPinned(
                rowWidth: PreviewCamera.window.width, style: values.sidebarStyle)
        )
        .environment(\.canvasCardAppearance, CanvasCardAppearance(values))
        .environment(\.canvasNoteFormatBar, values.notesFormatBar)
        .environment(\.canvasNoteCovers, values.notesCovers)
        .environment(\.canvasNoteLiveMarkdown, values.notesLiveMarkdown)
        // No file is read here.
        .environment(\.canvasNoteSamplePicture, CanvasNoteSamplePicture.image)
        .environment(\.effortControlStyle, EffortControlStyle(values))
        .environment(\.rafuFunMode, values.funMode)
        .environment(\.rafuDensity, values.density)
        .environment(\.canvasPresentationID, sample.presentationID)
        .environment(\.ensembleViewModes, sample.boardModes)
        .environment(sample.interaction)
        .environment(sample.standIns)
        .environment(sample.parts)
        .defaultAppStorage(sample.defaults)
        .rafuTypeScope(values.interfaceTextSize.scale)
        .rafuTheme(input.theme)
        // Outside the theme, which takes the code and terminal sizes from here.
        .environment(\.rafuTextSizes, RafuTextSizes(values))
        .rafuStopsAnimations(values.motion == .off)
        .environment(\.colorScheme, input.theme.colorScheme)
    }

    private var navigator: some View {
        WorkbenchNavigatorColumn(session: session, edge: input.look.edge, showsShortcutHints: false)
    }

    /// The real deck puts a behind-window blur in its corners when the window is
    /// frosted. In the preview that shows the desktop, so a clip is used then.
    @ViewBuilder
    private var deck: some View {
        if input.look.surface.isFrosted {
            deckContent.clipShape(
                .rect(cornerRadius: RafuMetrics.radiusWorkbenchDeck, style: .continuous))
        } else {
            WorkbenchDeckSurface { deckContent }
        }
    }

    private var deckContent: some View {
        VStack(spacing: 0) {
            if let id = session.editorLayout.groupIDs.first,
                let group = session.editorLayout.group(id: id)
            {
                EditorGroupTabBar(group: group, terminalIdentities: [:], session: session)
                    .zIndex(1)
            }
            scene
                .frame(
                    minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                    alignment: .top)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }

    @ViewBuilder
    private var scene: some View {
        switch input.scene {
        case .editor:
            VStack(spacing: 0) {
                if let document = sample.document {
                    EditorBreadcrumbView(session: session, document: document)
                }
                PreviewEditorText().previewPart(.editor)
            }
        case .chat:
            VStack(spacing: 0) {
                EnsembleChatBar(board: sample.board, session: session, panel: sample.chatPanel)
                Divider()
                EnsembleChatScreen(
                    board: sample.board, session: session, panel: sample.chatPanel,
                    services: sample.services, keptModel: sample.chat,
                    keptReplies: sample.replyCache
                )
                .overlay(alignment: .topLeading) {
                    PreviewChatAgentsArea(place: input.look.values.sidebarChatAgents)
                }
            }
            .rafuDeckFill(input.theme.palette.editorBackground, .deck)
        case .ensemble:
            let board = input.target?.showsEmptyBoard == true ? sample.emptyBoard : sample.board
            PreviewBoard(
                sample: sample, board: board,
                showsPicker: input.target?.showsModelPicker == true,
                showsReplies: input.target?.showsReplies == true
            )
            // Each board gets its own size: a new identity reports it again.
            .id(board.id)
        case .note:
            if let note = sample.note {
                CanvasNoteCard(
                    card: note, board: sample.noteBoard, session: session,
                    presentationID: sample.presentationID, isCurrentPresentation: true,
                    showsInlineChrome: true
                )
                // The place where the format bar shows.
                .environment(\.canvasNoteSampleSelection, PreviewText.selected)
                .environment(
                    \.canvasNoteSampleEditing, input.target?.showsNoteEditing == true
                )
                .previewPart(.noteCard)
                .rafuDeckFill(input.theme.palette.editorBackground, .deck)
            }
        }
    }
}

/// The shadow and the edge of the window, only outside it: a frosted window
/// shows the wallpaper and not its own shadow.
private struct PreviewWindowShadow: View {
    private static let space: CGFloat = 60

    var body: some View {
        Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size)
                .insetBy(dx: Self.space, dy: Self.space)
            func shape(_ rect: CGRect, _ radius: CGFloat) -> Path {
                Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
            }
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 20))
                layer.fill(
                    shape(frame.offsetBy(dx: 0, dy: 14), 11), with: .color(.black.opacity(0.45)))
            }
            context.fill(
                shape(frame.insetBy(dx: -1, dy: -1), 12), with: .color(.black.opacity(0.35)))
            context.blendMode = .destinationOut
            context.fill(shape(frame, 11), with: .color(.black))
        }
        .padding(-Self.space)
    }
}

/// AppKit draws the real ones.
private struct PreviewWindowButtons: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach(["#FF5F57", "#FEBC2E", "#28C840"], id: \.self) {
                Circle().fill(Color(rafuHex: $0)).frame(width: 12, height: 12)
            }
        }
        .padding(.leading, 12)
    }
}

/// Names the place of the agents in the chat, with the width of `ChatAgentRail`
/// or the height of `ChatAgentTopRow`. The chat screen has no part for them.
private struct PreviewChatAgentsArea: View {
    let place: AppearanceChatAgents

    var body: some View {
        Color.clear
            .frame(width: place == .ownRail ? 52 : nil)
            .rafuFrame(height: place == .topRow ? 38 : nil)
            .previewPart(.chatAgents)
            .allowsHitTesting(false)
    }
}

private struct PreviewBoard: View {
    let sample: PreviewSample
    let board: CanvasBoardState
    let showsPicker: Bool
    let showsReplies: Bool
    @Environment(\.rafuTheme) private var theme
    @Environment(\.canvasCardAppearance) private var appearance
    @Environment(\.effortControlStyle) private var effortStyle

    var body: some View {
        VStack(spacing: 0) {
            CanvasBar(board: board, session: sample.session, interaction: sample.interaction)
                // The chat store says "Chat" for the sample board.
                .environment(\.ensembleViewModes, sample.boardOnlyModes)
            Divider()
            ZStack(alignment: .topLeading) {
                CanvasDotGrid(board: board)
                if board.cards.isEmpty {
                    CanvasEmptyBoard(
                        board: board, session: sample.session, interaction: sample.interaction
                    ) {
                        CanvasSeedLayer(
                            board: board, session: sample.session, interaction: sample.interaction)
                    }
                }
                cards
                if appearance.showsMascot, !board.cards.isEmpty {
                    CanvasMascotLayer(
                        board: board, session: sample.session, field: field,
                        services: sample.services)
                }
            }
            .frame(
                minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                alignment: .topLeading
            )
            .overlay(alignment: .bottom) {
                if appearance.showsMessageField {
                    VStack(spacing: 0) {
                        if showsReplies, let mode = appearance.replies.mode {
                            CanvasReplyStack(
                                board: board, store: sample.replies(mode), mode: mode,
                                size: CGSize(width: 560, height: 420), showsField: true,
                                isSample: true)
                        }
                        CanvasMessageField(
                            board: board, session: sample.session, state: field,
                            services: sample.services, keptModel: sample.chat,
                            replies: appearance.replies.mode.map { sample.replies($0) }
                        )
                        .frame(maxWidth: 520)
                    }
                    // Also for Off, which shows the field with nothing above it.
                    .previewPart(.replies)
                    .padding(.horizontal, CanvasMessageField.margin)
                    .padding(.bottom, 10)
                }
            }
            .onChange(of: appearance.showsMessageField, initial: true) { _, isShown in
                // The cards stay above the field in this small window.
                var viewport = CanvasViewport()
                if isShown { viewport.scale = 0.78 }
                board.setViewport(viewport)
            }
            .overlay(alignment: .bottom) {
                if showsPicker {
                    RafuModelPickerPopover(content: PreviewSample.picker, takesFocus: false) { _ in
                    }
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .overlay {
                        // In Fun mode the picker draws its own edge.
                        if !effortStyle.isFun {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
                        }
                    }
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
                    .padding(.bottom, 12)
                }
            }
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                board.visibleSize = $0
            }
            .clipped()
        }
        .rafuDeckFill(theme.palette.editorBackground, .deck)
    }

    private var field: CanvasMessageFieldState { CanvasMessageFieldStates.shared.state(for: board) }

    private var cards: some View {
        ZStack(alignment: .topLeading) {
            CanvasEdgeLayer(board: board, session: sample.session)
            ForEach(board.cards) { card in
                CanvasCardShell(card: card, board: board, session: sample.session)
                    .modifier(
                        CanvasCardPlacement(id: card.id, rect: card.rect, board: board))
            }
        }
        // The zoom of a board scales its text, not the interface text size.
        .rafuTypeScope(1)
    }
}
