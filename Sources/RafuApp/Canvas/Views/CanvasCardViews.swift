import AppKit
import RafuCore
import SwiftUI

/// One card: a 30 pt header that moves it, a body that uses its content, no
/// footer and no line between them. The header drags; the body never does.
struct CanvasCardShell: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.canvasCardAppearance) private var appearance
    @Environment(\.canvasNoteCovers) private var showsNoteIcons
    @Environment(\.rafuMotionLevel) private var motionLevel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.canvasPresentationID) private var presentationID
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.rafuWindowSurface) private var windowSurface
    @Environment(CanvasInteractionState.self) private var interaction
    /// The window's voice companion tucks away while a card is dragged over it.
    @Environment(VoiceCompanionModel.self) private var voiceCompanion: VoiceCompanionModel?
    /// Only the live preview sets it: values in place of a live terminal.
    @Environment(CanvasCardStandIns.self) private var standIns: CanvasCardStandIns?
    /// The message field of the board gives its agent the focus look.
    @Environment(CanvasMessageFieldState.self) private var field: CanvasMessageFieldState?
    /// Only the board of a window has it: nothing moves in the live preview.
    @Environment(CanvasBoardMotion.self) private var motion: CanvasBoardMotion?
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    var focusBoard: () -> Void = {}
    var isConnectionTarget = false
    /// The owner of the board's notes and web pages. `canvasResources` is not
    /// observed, so a new owner must make the card unequal.
    var resources: ObjectIdentifier?
    var updateConnectionDrag: (CanvasCardID, CGPoint) -> Void = { _, _ in }
    var finishConnectionDrag: (CanvasCardID, CGPoint) -> Void = { _, _ in }
    var cancelConnectionDrag: (CanvasCardID) -> Void = { _ in }
    @State private var isHovering = false
    @State private var hideTask: Task<Void, Never>?
    @State private var isLifted = false
    @State private var isPressed = false
    @State private var moveOrigins: [CanvasCardID: CanvasRect] = [:]
    @State private var snappedX = false
    @State private var snappedY = false
    @State private var resizeStart: CanvasRect?
    @State private var frozenBodySize: CGSize?
    @State private var resizeHapticPlayed = false
    /// A plain box: the frame moves with each step of a pan, and only a click
    /// reads it.
    @State private var titleFrame = CanvasCardTitleFrame()
    @State private var isDraggingPort = false
    @State private var isPortHovered = false
    @FocusState private var focusedAction: HeaderAction?

    private enum HeaderAction: Hashable { case leave, primary, zoom, menu }

    private let bodyTop = CanvasCardMetrics.bodyTop
    /// Below this on-screen header width, the agent status pill drops its
    /// elapsed-time suffix first, before the title itself has to truncate.
    private static let minimumAgentElapsedWidth = CanvasHeaderMarkPlan.minimumElapsedWidth

    private var commands: CanvasCardCommands {
        CanvasCardCommands(card: card, board: board, session: session)
    }

    private var standIn: CanvasCardStandIn? { standIns?[card.id] }
    private var showsHover: Bool { isHovering || standIn?.isHovered == true }

    private var agentCardStatus: AgentCardStatus? {
        if let standIn { standIn.status } else { commands.agentCardStatus }
    }

    private var previewPart: RafuPreviewPart {
        switch card.content {
        case .note: .noteCard
        case .terminal where board.focusedCardID == card.id: .terminalCard
        default: .otherCard
        }
    }

    #if DEBUG
        /// How many times the cards of a board ran. Only tests read it.
        static var bodyRuns: [CanvasID: Int] = [:]

        private static func countRun(_ id: CanvasID) {
            bodyRuns[id, default: 0] += 1
        }
    #endif

    var body: some View {
        #if DEBUG
            let _ = Self.countRun(board.id)
        #endif
        Group {
            if isWhiteboardItem {
                whiteboardItem
            } else {
                standardCard
            }
        }
        .previewPart(previewPart)
    }

    private var standardCard: some View {
        let scale = board.viewportScale
        let face = CanvasZoomFace(scale: scale)
        let selected = board.selection.contains(card.id)
        let contentFocused = board.contentIsActive && board.focusedCardID == card.id
        let live = showsLiveFace(face, scale: scale, contentFocused: contentFocused)
        // The card with the keyboard, else the card that the message field
        // writes to. The keyboard then stays in the field.
        let focusLook =
            board.contentIsActive
            ? board.focusedCardID : appearance.showsMessageField ? field?.focusCard : nil
        let palette = CanvasCardPalette.of(theme)
        let status = agentCardStatus
        let hasStateFace = status != nil && !face.showsLiveContent && !live
        // The corners of a far card are ones that a person can see.
        let radius = CanvasCardMetrics.radius(
            scale: scale, isFar: hasStateFace && face == .silhouette)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        // Only then does the card read what the board does.
        let mayFrost = appearance.unfocused == .realFrost && isTerminal && live
        let look = CanvasCardLook.resolve(
            appearance,
            card: .init(
                isTerminal: isTerminal, isLive: live, status: status, usesStateFace: hasStateFace,
                isFocused: focusLook == card.id,
                isAnotherCardFocused: focusLook != nil && focusLook != card.id,
                isSelected: selected, isHovering: showsHover,
                liesOverACard: mayFrost && CanvasCardOverlap.liesOverACard(card, in: board.cards),
                movement: mayFrost ? motion?.movement ?? .none : .none),
            reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased)
        let size = shownRect
        let bow =
            look.glass == .bent
            ? CanvasCardMetrics.bow(width: size.width, height: size.height) : 0
        // Exactly the stored rect, whatever the body asks for: the surface,
        // border, ring and ports must sit where edges are computed.
        return faceContent(
            face, live: live, scale: scale, selected: selected, contentFocused: contentFocused,
            look: look, palette: palette, bow: bow
        )
        // The face resolves as Solid (ADR 0038): the card is opaque, so each
        // kind (note, file, view, Mermaid, image, web app, terminal) uses its
        // opaque path, and a terminal composites an opaque layer. The shell
        // keeps the window's own surface value.
        .environment(\.rafuWindowSurface, .solid)
        .environment(\.canvasTerminalOpacity, look.glass.isFrost ? palette.frost.opacity : 1)
        .canvasCardFill()
        .overlay {
            // Nothing that is below a click or the text: only light and shade.
            if isTerminal, live {
                CanvasCardGlass(
                    look: look, style: appearance.unfocused, palette: palette, bow: bow,
                    width: size.width, level: motionLevel)
            }
        }
        .overlay(alignment: .top) {
            if look.showsStateEdge, let status {
                CanvasCardStateEdge(status: status, cli: agentCLI, palette: palette, bow: bow)
            }
        }
        // Every node kind's one card fill (ADR 0038): opaque in Solid and in
        // Frosted, because a card lies over other cards and any alpha below
        // 1 lets the card below show through. The board stays frosted.
        // Two cards have it in another place: a bent one in its outline, and
        // one with Real frost in `CanvasCardFrost`, only where it lies over no
        // other card.
        .background {
            if look.glass != .bent, !look.glass.isFrost {
                // A terminal and its header are one surface.
                Color.clear
                    .background(isTerminal && live ? theme.palette.editorBackground : Color.clear)
                    .background(windowSurface.fill(theme.palette.elevatedBackground, .boardCard))
            }
        }
        .clipShape(CanvasCardClip(radius: radius, isBent: look.glass == .bent))
        .background {
            if look.glass.isFrost {
                CanvasCardFrost(isMoving: look.glass == .movingFrost, level: motionLevel)
            } else if look.glass == .bent {
                surface(CanvasBentOutline(bow: bow), theme.palette.editorBackground)
            } else {
                surface(shape, theme.palette.elevatedBackground)
            }
        }
        .background {
            if appearance.focus != .plain {
                CanvasCardFocusEffect(
                    effect: look.focusEffect, cli: agentCLI, palette: palette, level: motionLevel)
            }
        }
        .overlay {
            CanvasCardBorder(
                look: look, status: status, cli: agentCLI, palette: palette,
                increaseContrast: contrast == .increased, strongBorder: theme.palette.borderStrong,
                radius: radius, unit: hasStateFace ? 1 / max(scale, 0.05) : 1, bow: bow)
        }
        .overlay {
            if appearance.focus == .spotlight {
                CanvasCardDim(isDimmed: look.isDimmed, level: motionLevel, bow: bow)
            }
        }
        .overlay { selectionRing(isOn: isConnectionTarget, radius: radius, bow: bow) }
        .overlay { if look.showsRing { CanvasCompactRing(radius: radius, scale: scale) } }
        .overlay {
            // A bent card has no corners to mark; its border says "selected".
            // A corner still shows its mark under the pointer.
            resizeOverlay(
                live: live, scale: scale,
                selected: selected && !contentFocused, showsMarks: look.glass != .bent)
        }
        .overlay { portsOverlay(scale: scale) }
        .onHover { inside in hoverChanged(inside) }
        .onDisappear { disappeared() }
        .modifier(cardAccessibility(selected: selected))
        .onChange(of: commands.agentCardStatus) { _, newStatus in
            markReadIfAlreadyLookingAt(newStatus, contentFocused: contentFocused)
        }
    }

    /// A whiteboard item (shape, stroke, text) has no header or card surface:
    /// its face fills the frame and is itself the move handle. Selection,
    /// resize and ports stay the same as for every other card.
    private var whiteboardItem: some View {
        let scale = board.viewportScale
        let selected = board.selection.contains(card.id)
        return CanvasWhiteboardCardFace(card: card, board: board)
            .canvasCardFill(alignment: .center)
            .contentShape(.rect)
            .gesture(headerGesture)
            .contextMenu { CanvasCardMenuContent(card: card, board: board, session: session) }
            .overlay { selectionRing(isOn: selected || isConnectionTarget) }
            .overlay { resizeZones(scale: scale, selected: selected) }
            .overlay { portsOverlay(scale: scale) }
            .onHover { inside in hoverChanged(inside) }
            .onDisappear { disappeared() }
            .modifier(cardAccessibility(selected: selected))
    }

    /// A card culled or removed mid-gesture still commits what it showed, so
    /// no live rect is left behind and the gesture stays one undo step.
    private func disappeared() {
        hideTask?.cancel()
        if !moveOrigins.isEmpty {
            isPressed = false
            finishMove()
        }
        if resizeStart != nil { resizeEnded() }
    }

    private func cardAccessibility(selected: Bool) -> CanvasCardAccessibility {
        CanvasCardAccessibility(
            card: card, board: board, session: session, label: accessibilityTitle,
            value: accessibilityValue, isSelected: selected)
    }

    /// An agent card speaks its full status sentence ("Done, unread, 4
    /// minutes ago"); every other card keeps its plain state word.
    private var accessibilityValue: String {
        let provenance = CanvasAgentProvenanceStore.shared.record(for: card.id, now: Date())?
            .byline
        guard let status = agentCardStatus else {
            return [headerState, provenance].compactMap(\.self).filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        let elapsed = commands.agentCardStatusDate.map {
            AgentActivityStore.shared.now.timeIntervalSince($0)
        }
        return [status.accessibilityValue(elapsed: elapsed ?? 0), provenance].compactMap(\.self)
            .joined(separator: ", ")
    }

    /// The card kinds this shell draws itself. Every other kind (the
    /// whiteboard items) draws through `CanvasWhiteboardCardFace`; a Mermaid
    /// diagram keeps the standard header and uses the face as its body.
    private var isWhiteboardItem: Bool {
        // One rule, owned by the whiteboard face, for which kinds skip chrome.
        !CanvasWhiteboardCardFace.usesCardChrome(card.content)
    }

    /// A terminal the user works in stays live down to 25 %
    /// (`CanvasTerminalLiveRule`); every other card follows its zoom face.
    private func showsLiveFace(_ face: CanvasZoomFace, scale: Double, contentFocused: Bool)
        -> Bool
    {
        if case .terminal = card.content {
            return CanvasTerminalLiveRule.isLive(scale: scale, isContentActive: contentFocused)
        }
        return face.showsLiveContent
    }

    @ViewBuilder
    private func faceContent(
        _ face: CanvasZoomFace, live: Bool, scale: Double, selected: Bool, contentFocused: Bool,
        look: CanvasCardLook, palette: CanvasCardPalette, bow: CGFloat
    ) -> some View {
        if live {
            liveFace(
                scale: scale, selected: selected, contentFocused: contentFocused, look: look,
                palette: palette, bow: bow)
        } else {
            compactFace(face, scale: scale)
        }
    }

    private var isTerminal: Bool {
        if case .terminal = card.content { true } else { false }
    }

    /// The gold ring for a valid connection target, and for a selected
    /// whiteboard item, which has no border of its own.
    private func selectionRing(
        isOn: Bool, radius: CGFloat = CanvasCardMetrics.radius, bow: CGFloat = 0
    ) -> some View {
        let width: CGFloat = contrast == .increased ? 2.5 : 1.5
        return Group {
            if bow > 0 {
                CanvasBentOutline(bow: bow).strokeBorder(theme.palette.accent, lineWidth: width)
            } else {
                RoundedRectangle(cornerRadius: radius + 2, style: .continuous)
                    .strokeBorder(theme.palette.accent, lineWidth: width)
            }
        }
        .padding(-2)
        .opacity(isOn ? 1 : 0)
        .animation(RafuMotion.selection, value: isOn)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func resizeOverlay(live: Bool, scale: Double, selected: Bool, showsMarks: Bool)
        -> some View
    {
        if live {
            resizeZones(scale: scale, selected: selected, showsMarks: showsMarks)
        }
    }

    /// No zones on a frame: its size is derived from its members. The eight
    /// zones exist only on the hovered, selected or resizing card, so the
    /// pointer does not hit-test them on every other card of the board.
    @ViewBuilder
    private func resizeZones(scale: Double, selected: Bool, showsMarks: Bool = true) -> some View {
        if !card.content.hasDerivedSize, isHovering || selected || resizeStart != nil {
            let rect = shownRect
            CanvasResizeZones(
                size: CGSize(width: rect.width, height: rect.height),
                scale: scale, showsHandles: selected && showsMarks,
                changed: { edges, value in resizeChanged(edges, value) },
                ended: { resizeEnded() })
        }
    }

    /// Ports appear only while the pointer is over the card (and stay while a
    /// port is dragged). Keyboard and VoiceOver users connect through the
    /// Connect action and the "Connect To" menu instead. They are mounted
    /// only then (or while a port itself is hovered, since a port reaches
    /// past the card's edge), so a board of cards does not hit-test four port
    /// dots per card on every pointer move.
    @ViewBuilder
    private func portsOverlay(scale: Double) -> some View {
        if isHovering || isDraggingPort || isPortHovered {
            CanvasConnectionPorts(
                title: card.title,
                isVisible: isHovering,
                connect: { session.canvasDialog = .connection(board.id, card.id, nil) },
                changed: {
                    if !isDraggingPort { isDraggingPort = true }
                    updateConnectionDrag(card.id, $0)
                },
                ended: {
                    isDraggingPort = false
                    finishConnectionDrag(card.id, $0)
                },
                cancelled: {
                    isDraggingPort = false
                    cancelConnectionDrag(card.id)
                },
                viewportScale: scale,
                portHoverChanged: { inside in
                    if isPortHovered != inside { isPortHovered = inside }
                }
            )
        }
    }

    /// The rect this card shows: the live rect while this card resizes (only
    /// then does its body read the live geometry), otherwise the stored rect.
    private var shownRect: CanvasRect {
        guard resizeStart != nil else { return card.rect }
        return board.liveGeometry.rect(for: card.id) ?? card.rect
    }

    // MARK: Faces

    private func liveFace(
        scale: Double, selected: Bool, contentFocused: Bool, look: CanvasCardLook,
        palette: CanvasCardPalette, bow: CGFloat
    ) -> some View {
        VStack(spacing: 0) {
            header(
                scale: scale, selected: selected, contentFocused: contentFocused, look: look,
                palette: palette, bow: bow)
            sizedBody
        }
    }

    /// While a terminal or web card is being resized its content keeps the
    /// start size and scales, so the PTY sees one size change on mouse-up.
    @ViewBuilder private var sizedBody: some View {
        if let frozen = frozenBodySize {
            let rect = shownRect
            let width = CGFloat(rect.width)
            let height = max(1, CGFloat(rect.height) - bodyTop)
            cardBody
                .frame(width: frozen.width, height: frozen.height)
                .scaleEffect(
                    x: width / max(1, frozen.width), y: height / max(1, frozen.height),
                    anchor: .topLeading
                )
                .frame(width: width, height: height, alignment: .topLeading)
                .clipped()
        } else {
            // Content taller than the body (a centred block in a short card)
            // overflows downward, where the face's clip shape cuts it at the
            // card's bottom edge; it never pushes the header up.
            cardBody
                .canvasCardFill()
        }
    }

    /// The summary and silhouette faces. Glyph, status dot and status pill
    /// keep constant screen sizes (`CanvasCompactFaceMetrics`), so a zoomed-out
    /// board stays readable; the title keeps its 11-screen-point floor.
    private func compactFace(_ face: CanvasZoomFace, scale: Double) -> some View {
        let metrics = CanvasCompactFaceMetrics(face: face, scale: scale)
        return Group {
            if face == .silhouette {
                silhouetteFace(metrics, scale: scale)
            } else {
                summaryFace(metrics, scale: scale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if let status = agentCardStatus {
                CanvasCardPalette.of(theme).state(status).opacity(CanvasCardMetrics.stateFill)
            }
        }
        .contentShape(.rect)
        .gesture(headerGesture)
        .contextMenu { CanvasCardMenuContent(card: card, board: board, session: session) }
    }

    private func summaryFace(_ metrics: CanvasCompactFaceMetrics, scale: Double) -> some View {
        let status = agentCardStatus
        return VStack(alignment: .leading, spacing: metrics.rowGap) {
            HStack(spacing: metrics.iconGap) {
                summaryGlyph(metrics, isAgent: status != nil)
                Text(compactTitle)
                    .font(.rafu(metrics.titleFont, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
            }
            if let status {
                let tint = CanvasCardPalette.of(theme).state(status)
                AgentStatusPill(
                    status: status, elapsed: nil, fontSize: metrics.pillFont, tint: tint,
                    fill: CanvasCompactFaceMetrics.pillFill(status, appearance.cards)
                        .map(tint.opacity) ?? theme.palette.hover)
            }
            let line =
                commands.noteModel?.excerpt
                ?? CanvasCardPresentation.summaryLine(
                    for: card.content, terminalTitle: terminalReportedTitle)
            Group {
                if let line = standIn?.line {
                    Text(line)
                } else if status == .stopped {
                    CanvasStoppedAgentLine(board: board.id, card: card)
                } else {
                    let text = CanvasCardPresentation.compactLine(
                        line, title: compactTitle, kind: card.content.kindName,
                        // The line of a note already has its tasks.
                        state: status == nil && isTerminal ? headerState : nil,
                        isAgent: status != nil)
                    if !text.isEmpty { Text(text) }
                }
            }
            .font(.rafu(metrics.lineFont))
            .foregroundStyle(status == nil ? theme.palette.textMuted : theme.palette.textSecondary)
            .lineLimit(1)
        }
        .padding(metrics.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottomLeading) {
            let size = CGSize(width: card.rect.width * scale, height: card.rect.height * scale)
            if status == .stopped, CanvasCompactFaceMetrics.showsStartButtons(size) {
                CanvasCompactStartButtons(
                    card: card, board: board, session: session, width: size.width, scale: scale
                )
                .padding(metrics.padding)
            }
        }
    }

    private func summaryGlyph(_ metrics: CanvasCompactFaceMetrics, isAgent: Bool) -> some View {
        let palette = CanvasCardPalette.of(theme)
        // A symbol is larger than its point size; a vendor mark is 2 larger.
        return kindGlyph(
            size: agentCLI == nil ? metrics.glyph * 0.84 : metrics.glyph - 2,
            tint: palette.agent(agentCLI)
        )
        .rafuFrame(width: metrics.glyph, height: metrics.glyph)
        .background {
            if isAgent, appearance.cards == .stateEdge, agentCLI != nil {
                RoundedRectangle(cornerRadius: metrics.glyph / 6, style: .continuous)
                    .fill(palette.agent(agentCLI).opacity(0.16))
            }
        }
    }

    /// A centred glyph, and the title under it when the card is wide enough on
    /// screen. An agent has its state in place of the title.
    @ViewBuilder
    private func silhouetteFace(_ metrics: CanvasCompactFaceMetrics, scale: Double) -> some View {
        if let status = agentCardStatus {
            CanvasFarAgentFace(
                cli: agentCLI, status: status, palette: .of(theme), title: compactTitle,
                size: CGSize(width: card.rect.width, height: card.rect.height), scale: scale)
        } else {
            VStack(spacing: metrics.padding / 2) {
                kindGlyph(
                    size: CanvasCompactFaceMetrics.fittedGlyph(
                        metrics.glyph, cardWidth: card.rect.width, cardHeight: card.rect.height))
                if CanvasCompactFaceMetrics.showsTitle(
                    face: .silhouette, onScreenWidth: card.rect.width * scale,
                    onScreenHeight: card.rect.height * scale)
                {
                    Text(compactTitle)
                        .font(.rafu(metrics.titleFont, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Header

    /// The vendor mark of the agent CLI a terminal runs, or the card type's
    /// symbol. Vendor SVGs render through `AgentIconView` (SwiftUI only).
    @ViewBuilder
    private func kindGlyph(size: Double, tint: Color? = nil) -> some View {
        if let cli = agentCLI {
            AgentIconView(cli: cli, size: CGFloat(size) + 2, tint: tint)
                .help(cli.displayName)
                .accessibilityHidden(true)
        } else {
            Image(systemName: noteSymbol ?? card.content.symbol)
                .font(.rafu(size, weight: .medium))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
        }
    }

    /// The symbol that the user chose for this note. An emoji in the title of
    /// the note wins, and shows there.
    private var noteSymbol: String? {
        guard showsNoteIcons, card.noteIcon != nil, case .note = card.content,
            let icon = CanvasNoteHeaderIcon(
                emoji: session.canvasNoteModel(boardID: board.id, card: card)?.titleIcon,
                symbol: card.noteIcon), icon.isAvailable, case .symbol(let name) = icon
        else { return nil }
        return name
    }

    private func header(
        scale: Double, selected: Bool, contentFocused: Bool, look: CanvasCardLook,
        palette: CanvasCardPalette, bow: CGFloat
    ) -> some View {
        let isBent = look.glass == .bent
        let isInUse = showsHover || selected || contentFocused
        let showsActions =
            isInUse || board.focusedCardID == card.id || focusedAction != nil
        // 12.5 pt semibold, never below 11 screen points while zoomed out.
        let titleSize = max(
            12.5,
            CanvasZoomMetrics.minimumTitleScreenPoints / max(scale, CanvasZoomMetrics.minimumScale))
        let agentStatus = agentCardStatus
        let isBold = agentStatus?.readsTitleBold == true || agentStatus?.needsUser == true
        return HStack(spacing: 8) {
            kindGlyph(size: 13, tint: palette.agent(agentCLI))
                .rafuFrame(width: 15, height: 15)
                .background {
                    if look.showsStateEdge, agentCLI != nil {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(palette.agent(agentCLI).opacity(0.16))
                            .padding(-2.5)
                    }
                }
            if board.renamingCardID == card.id {
                CanvasCardRenameField(
                    card: card, board: board, session: session, fontSize: titleSize,
                    shownTitle: terminalPane == nil ? nil : displayTitle)
            } else {
                Text(displayTitle)
                    .font(.rafu(titleSize, weight: isBold ? .bold : .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .global)
                    } action: {
                        titleFrame.value = $0
                    }
            }
            if isDirtyFile { CanvasModifiedDot().padding(.leading, -5) }
            modelText(scale: scale, isInUse: isInUse)
            if let provenance = CanvasAgentProvenanceStore.shared.record(
                for: card.id, now: Date())
            {
                CanvasAgentProvenanceBadge(record: provenance)
            }
            if let model = commands.noteModel, model.isEditing {
                CanvasNoteFormatBar(
                    model: model, availableWidth: CGFloat(card.rect.width), showsEditingLabel: false
                )
            } else {
                Spacer(minLength: 2)
            }
            if let fullAccess = CanvasFullAccessBadge.badge(for: card) {
                // Words: it is a safety notice.
                CanvasHeaderBadge(text: fullAccess.text, symbol: fullAccess.symbol)
                    .help(fullAccess.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(fullAccess.accessibilityLabel)
            }
            if standIn == nil, isTerminal {
                agentProfileBadge(scale: scale)
                CanvasHeaderUsageMark(
                    card: card, session: session, board: board, showsReturnToBoard: contentFocused)
                CanvasWaitingMessagesButton(commands: commands)
            }
            if let agentStatus {
                CanvasCardStatePill(
                    status: agentStatus, elapsed: agentElapsedLabel(for: agentStatus, scale: scale),
                    look: look, palette: palette
                )
                .layoutPriority(1)
            } else {
                stateMark
            }
            actionCluster(visible: showsActions, contentFocused: contentFocused)
        }
        // A bent header is 3 pt lower and narrower, so that its curve cuts
        // nothing. The body stays where it is.
        .padding(.leading, isBent ? CanvasCardMetrics.bentHeaderLeading : 12)
        .padding(.trailing, isBent ? 12 : 6)
        .frame(height: CanvasCardMetrics.headerHeight)
        .frame(height: bodyTop, alignment: isBent ? .bottom : .top)
        .background {
            if isTerminal {
                CanvasCardHeaderFill(
                    look: look, status: agentStatus, palette: palette, level: motionLevel,
                    bow: bow, width: card.rect.width)
            }
        }
        .contentShape(.rect)
        .gesture(headerGesture)
        .contextMenu { CanvasCardMenuContent(card: card, board: board, session: session) }
    }

    /// The model and the effort of the agent. It gives way before the title.
    @ViewBuilder
    private func modelText(scale: Double, isInUse: Bool) -> some View {
        let text = CanvasCardMetrics.modelText(
            width: card.rect.width, scale: scale, isActive: isInUse)
        if isTerminal, text != .absent, agentCLI != nil {
            CanvasCardModelText(
                card: card, board: board,
                controller: standIn == nil
                    ? terminalPane.flatMap { session.terminal.terminalController(for: $0.id) }
                    : nil,
                session: session, standIn: standIn?.settings, isShown: text == .shown
            )
            .layoutPriority(-1)
        }
    }

    /// The state of a card with no agent: a glyph for a shell, else the word.
    @ViewBuilder private var stateMark: some View {
        if let pane = terminalPane {
            let code = session.terminal.terminalController(for: pane.id)?.shellExitCode
            if let mark = CanvasShellStateMark.Mark.resolve(status: pane.status, exitCode: code) {
                CanvasShellStateMark(word: headerState ?? "", mark: mark)
            }
        } else if !isTerminal, let state = headerState {
            if case .note = card.content, state != "Editing" {
                CanvasHeaderBadge(text: state)
            } else {
                Text(state)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .monospacedDigit()
                    .layoutPriority(-1)
            }
        }
    }

    /// The agent profile badge, when the node uses a profile or a change
    /// waits. It shows its mark only, then nothing, as the header narrows.
    @ViewBuilder
    private func agentProfileBadge(scale: Double) -> some View {
        let fit = CanvasHeaderMarkPlan.resolve(
            cardWidth: card.rect.width, scale: scale, showsReturnToBoard: false,
            ringsOn: TerminalTitleRingsPreference.isOn()
        ).badge
        let profiles = CanvasAgentProfiles.current
        if fit != .hidden,
            let badge = profiles.badge(
                at: CanvasAgentProfilePlace(board: board, card: card.id, session: session),
                runningKind: profiles.runningKind(of: card, in: session))
        {
            CanvasAgentProfileBadgeButton(
                badge: badge, fit: .markOnly, card: card, board: board, session: session)
        }
    }

    /// The actions show with the pointer, the selection or the keyboard. Their
    /// place stays, so that nothing moves; a narrow card gives it to the title.
    @ViewBuilder
    private func actionCluster(visible: Bool, contentFocused: Bool) -> some View {
        if visible || card.rect.width >= 300 {
            HStack(spacing: 0) {
                if contentFocused {
                    CanvasReturnToBoardButton { returnToBoard() }
                        .focused($focusedAction, equals: .leave)
                }
                if !isTerminal, let primary = commands.primary {
                    headerButton(
                        title: primary.title, symbol: primary.symbol, action: primary.perform
                    )
                    .focused($focusedAction, equals: .primary)
                }
                headerButton(
                    title: "Zoom to Card", symbol: "arrow.up.left.and.arrow.down.right"
                ) { commands.zoomToCard() }
                .focused($focusedAction, equals: .zoom)
                Menu {
                    CanvasCardMenuContent(card: card, board: board, session: session)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.rafu(12, weight: .medium), scale: typeScale)
                        .foregroundStyle(theme.palette.textSecondary)
                        .rafuFrame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .tint(theme.palette.textSecondary)
                .menuIndicator(.hidden)
                .fixedSize()
                .focused($focusedAction, equals: .menu)
                .help("More actions")
                .accessibilityLabel("\(card.title) actions")
            }
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
        }
    }

    private func headerButton(title: String, symbol: String, action: @escaping () -> Void)
        -> some View
    {
        RafuIconButton(
            title, icon: .system(symbol), tooltip: title, size: 22, iconSize: 12, action: action)
    }

    // MARK: Surface

    private func surface(_ shape: some Shape, _ color: Color) -> some View {
        let dark = theme.isDark
        // Two quiet layers: a contact hairline and a soft ambient shadow.
        let rest: [(Double, CGFloat, CGFloat)] =
            dark ? [(0.24, 1, 0.5), (0.22, 8, 6)] : [(0.07, 1, 0.5), (0.08, 8, 6)]
        // While lifted, one blurred shadow: the contact hairline drops to a
        // clear, unblurred no-op, so a drag pays for one blur pass, not two.
        let dragged: [(Double, CGFloat, CGFloat)] =
            dark ? [(0, 0, 0), (0.30, 14, 10)] : [(0, 0, 0), (0.14, 14, 10)]
        let values = isLifted ? dragged : rest
        return shape.fill(color)
            .shadow(color: Color.black.opacity(values[0].0), radius: values[0].1, y: values[0].2)
            .shadow(color: Color.black.opacity(values[1].0), radius: values[1].1, y: values[1].2)
            .animation(
                reduceMotion ? nil : (isLifted ? RafuMotion.lift : RafuMotion.setDown),
                value: isLifted)
    }

    // MARK: Card body

    /// The space is the same with and without the keyboard. It has the size of
    /// the stored rect, thus a resize changes the text grid one time, at its end.
    private var cardBody: some View {
        cardContent
            .padding(
                .bottom,
                isTerminal && appearance.unfocused == .bentScreen
                    ? CanvasCardMetrics.bentBodyInset(
                        width: card.rect.width, height: card.rect.height) : 0)
    }

    @ViewBuilder private var cardContent: some View {
        if let standIn {
            standIn.content
        } else if case .terminal = card.content {
            CanvasTerminalCard(card: card, board: board, session: session)
        } else if case .web = card.content {
            CanvasWebCard(card: card, board: board, session: session)
        } else if case .file(let path) = card.content {
            CanvasFileCard(
                card: card, path: path, board: board, session: session, activate: activateCard)
        } else if case .note = card.content {
            CanvasNoteCard(
                card: card, board: board, session: session,
                presentationID: presentationID,
                isCurrentPresentation: session.canvasResources[board.id]?.canPresent(
                    owner: presentationID) == true,
                scale: board.viewportScale, showsInlineChrome: false)
        } else if case .generatedView(let view) = card.content {
            GeneratedViewCard(card: card, content: view, board: board, session: session)
        } else if case .image(let path) = card.content {
            Button(action: activateCard) {
                CanvasImageContent(path: path, session: session, pixels: 256).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }.buttonStyle(.plain)
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded { session.openCanvasFile(path) })
        } else {
            // Kinds this shell does not draw itself (a Mermaid diagram).
            CanvasWhiteboardCardFace(card: card, board: board)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Header state

    /// The card title. A terminal node that still has its automatic title
    /// ("Terminal", "Terminal Group 1") shows the name the user gave its pane;
    /// with no pane name and an agent running, the agent's task title, or its
    /// name ("Claude Code"), beside the agent's mark. A renamed node keeps
    /// its name (`TerminalNaming.resolvedGroupTitle`).
    private var displayTitle: String {
        if case .terminal = card.content, TerminalNaming.isAutomaticGroupName(card.title) {
            var agentTitle: String?
            if let cli = agentCLI {
                let controller = terminalPane.flatMap {
                    session.terminal.terminalController(for: $0.id)
                }
                agentTitle = TerminalSessionPresentation.agentTitle(
                    reportedTitle: controller?.reportedTitle ?? terminalReportedTitle,
                    provider: cli, shellName: controller?.shellDisplayName)
            }
            return TerminalNaming.resolvedGroupTitle(
                storedName: card.title, paneUserName: terminalPane?.explicitUserName?.rawValue,
                agentTitle: agentTitle)
        }
        if case .web(let destination) = card.content {
            return CanvasCardPresentation.webTitle(
                cardTitle: card.title, destination: destination,
                pageTitle: session.canvasResources[board.id]?.web(for: card)?.pageTitle)
        }
        return CanvasCardPresentation.displayTitle(title: card.title, content: card.content)
    }

    /// The title when the card is zoomed out. The name of a program alone says
    /// little there, so the title of the conversation takes its place.
    private var compactTitle: String {
        guard agentCLI != nil, terminalPane?.explicitUserName == nil,
            !ChatAgentText.isOwnName(card.title),
            let title = ChatConversationTitles.shared.titles[card.id]
        else { return displayTitle }
        return title
    }

    private var accessibilityTitle: String {
        if let cli = agentCLI {
            return "\(displayTitle), \(cli.displayName) \(card.content.kindName)"
        }
        return "\(displayTitle), \(card.content.kindName)"
    }

    private var terminalPane: TerminalPaneSnapshot? {
        guard case .terminal(let id) = card.content else { return nil }
        return session.terminal.terminalGroup(id)?.panes.first
    }

    /// The agent CLI this terminal runs: a direct agent terminal names its
    /// provider; a live shell asks its controller (the Rafu-launched provider,
    /// else detection from the terminal title).
    /// A stopped card keeps the mark of the agent that its start button names.
    private var agentCLI: ConductorCLIID? {
        if let standIn { return standIn.cli }
        guard isTerminal else { return nil }
        if case .directAgentTerminal(let provider)? = terminalPane?.runtimeKind { return provider }
        guard let pane = terminalPane, pane.status != .stopped else {
            return card.startedBy?.cli
                ?? CanvasAgentResumes.current.lastProgram(board: board.id, card: card.id)?
                .hookProvider.cli
        }
        guard pane.status == .live,
            let controller = session.terminal.terminalController(for: pane.id)
        else { return nil }
        return controller.resolvedAgentProvider
    }

    private var terminalReportedTitle: String? { terminalPane?.reportedTitle?.rawValue }

    private var headerState: String? { commands.stateWord }

    /// A card already focused and open (its content has keyboard focus)
    /// counts as "looked at" the moment its reply turns `doneUnread` —
    /// there is no separate focus event to clear it, unlike a card that
    /// gets focused afterward (`WorkspaceTerminalController.clearAttention`
    /// covers that path).
    private func markReadIfAlreadyLookingAt(_ status: AgentCardStatus?, contentFocused: Bool) {
        guard status == .doneUnread, contentFocused,
            case .terminal(let groupID) = card.content,
            let pane = session.terminal.terminalGroup(groupID)?.panes.first,
            let controller = session.terminal.terminalController(for: pane.id)
        else { return }
        AgentActivityStore.shared.markReplyRead(for: controller)
    }

    /// The header pill's relative-time suffix, or `nil` to hide it: no
    /// underlying session date (`.stopped`, or every non-agent state), or
    /// the card's on-screen header width is under
    /// `minimumAgentElapsedWidth` — the suffix collapses before the title
    /// has to truncate.
    private func agentElapsedLabel(for status: AgentCardStatus, scale: Double) -> String? {
        guard card.rect.width * scale >= Self.minimumAgentElapsedWidth else { return nil }
        if let standIn { return standIn.elapsed }
        // The time of the last event says nothing about the work that goes on.
        if case .background = status { return nil }
        guard let date = commands.agentCardStatusDate else { return nil }
        return AgentCardElapsed.label(since: date, now: AgentActivityStore.shared.now)
    }

    private var isDirtyFile: Bool {
        guard case .file(let path) = card.content else { return false }
        return session.openDocuments.contains {
            $0.isDirty && session.relativePath(for: $0.url) == path
        }
    }

    // MARK: Hover

    private func hoverChanged(_ inside: Bool) {
        hideTask?.cancel()
        if inside {
            withAnimation(RafuMotion.hoverIn) { isHovering = true }
        } else {
            hideTask = Task {
                try? await Task.sleep(for: .seconds(RafuMotion.contextualHideDelay))
                guard !Task.isCancelled else { return }
                withAnimation(RafuMotion.hoverOut) { isHovering = false }
            }
        }
    }

    // MARK: Selection

    private func returnToBoard() {
        board.backToBoard()
        focusBoard()
    }

    private func raiseIfNeeded() {
        guard board.frontmostCardID != card.id else { return }
        let ids = board.cardIDsMovingTogether(with: [card.id])  // X9 diagrams: members stay above
        session.performCanvasEdit(board) { try board.reorder(ids, toFront: true) }
    }

    private func toggleMembership() {
        var next = board.selection
        if next.contains(card.id) { next.remove(card.id) } else { next.insert(card.id) }
        board.select(next)
    }

    /// A click in a non-native body. The board's body-click monitor
    /// (`CanvasBodyClick`) already selected and focused the card on
    /// mouse-down, and it owns ⌘- and ⇧-click; toggling here again on
    /// mouse-up would undo that selection change.
    private func activateCard() {
        let flags = NSEvent.modifierFlags
        guard !flags.contains(.command), !flags.contains(.shift) else { return }
        raiseIfNeeded()
        board.focus(card.id)
        board.select([card.id])
    }

    // MARK: Header gesture: click, double-click, move

    private var headerGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if !isPressed {
                    isPressed = true
                    pressBegan()
                }
                if moveOrigins.isEmpty,
                    hypot(value.translation.width, value.translation.height) >= 3
                {
                    startMove()
                }
                if !moveOrigins.isEmpty {
                    updateMove(value.translation)
                    voiceCompanion?.noteBoardDrag(at: value.location)
                }
            }
            .onEnded { value in
                isPressed = false
                if moveOrigins.isEmpty {
                    finishClick(at: value.startLocation)
                } else {
                    finishMove()
                    voiceCompanion?.boardDragEnded()
                }
            }
    }

    private func pressBegan() {
        let flags = NSEvent.modifierFlags
        guard !flags.contains(.command), !flags.contains(.shift) else { return }
        focusBoard()
        if !board.selection.contains(card.id) { board.select([card.id]) }
    }

    private func finishClick(at location: CGPoint) {
        let flags = NSEvent.modifierFlags
        // A tap on a touch screen ends this gesture inside a direct-touch
        // event, which has no click count: reading it raised and froze the
        // window (`EventClickCount`). A tap counts as one click.
        let clicks = EventClickCount.current()
        focusBoard()
        if flags.contains(.command) || flags.contains(.shift) {
            toggleMembership()
            return
        }
        board.backToBoard()
        board.select([card.id])
        raiseIfNeeded()
        guard clicks >= 2 else { return }
        if CanvasWhiteboardEditing.shared.requestEditing(card) { return }  // X5 whiteboard
        if titleFrame.value.contains(location) {
            board.renamingCardID = card.id
        } else {
            commands.zoomToCard()
        }
    }

    private func startMove() {
        let picked = board.selection.contains(card.id) ? board.selection : [card.id]
        let ids = board.cardIDsMovingTogether(with: picked)  // X9 diagrams: frames carry members
        if !board.selection.contains(card.id) { board.select([card.id]) }
        board.backToBoard()
        focusBoard()
        board.raiseDuringGesture(ids)
        board.beginGesture()
        moveOrigins = Dictionary(
            uniqueKeysWithValues: board.cards.filter { ids.contains($0.id) }.map {
                ($0.id, $0.rect)
            }
        )
        CanvasMotion.animate(RafuMotion.lift) { isLifted = true }
    }

    private func updateMove(_ translation: CGSize) {
        let scale = board.viewportScale
        var dx = Double(translation.width) / scale
        var dy = Double(translation.height) / scale
        let ids = Set(moveOrigins.keys)
        let frames = moveOrigins.values.map(\.cgRect)
        var nextSnappedX = false
        var nextSnappedY = false
        if let first = frames.first, !NSEvent.modifierFlags.contains(.command) {
            let union = frames.dropFirst().reduce(first) { $0.union($1) }
            // Frame edges follow their members, so they are no snap targets.
            let others = board.cards.filter {
                !ids.contains($0.id) && !$0.content.hasDerivedSize
            }.map(\.rect.cgRect)
            let snap = CanvasSnapper.snap(
                moving: union.offsetBy(dx: CGFloat(dx), dy: CGFloat(dy)), others: others,
                scale: scale)
            dx += snap.dx
            dy += snap.dy
            nextSnappedX = snap.snappedX
            nextSnappedY = snap.snappedY
            interaction.show(guides: snap.guides)
        } else {
            interaction.show(guides: [])
        }
        // Written only on a change: a state write per frame is work too.
        if snappedX != nextSnappedX { snappedX = nextSnappedX }
        if snappedY != nextSnappedY { snappedY = nextSnappedY }
        // One batch, so the frame refit sees the whole group moved at once.
        // Live only: nothing is stored, saved or undoable until release.
        var rects: [CanvasCardID: CanvasRect] = [:]
        for (id, origin) in moveOrigins {
            var rect = origin
            rect.x = min(50_000, max(-50_000, origin.x + dx))
            rect.y = min(50_000, max(-50_000, origin.y + dy))
            rects[id] = rect
        }
        board.showLiveRects(rects)
    }

    private func finishMove() {
        // Off a guide the card lands on the 8 pt grid; on a guide it stays exact.
        // One commit for the whole drag: one undo step, one save.
        var rects: [CanvasCardID: CanvasRect] = [:]
        for card in board.cards where moveOrigins[card.id] != nil {
            var rect = board.liveGeometry.rect(for: card.id) ?? card.rect
            if !snappedX { rect.x = (rect.x / 8).rounded() * 8 }
            if !snappedY { rect.y = (rect.y / 8).rounded() * 8 }
            rects[card.id] = rect
        }
        board.commitLiveRects(rects)
        board.endGesture()
        interaction.clearGuides(fade: true)
        CanvasMotion.animate(RafuMotion.setDown) { isLifted = false }
        moveOrigins = [:]
        snappedX = false
        snappedY = false
    }

    // MARK: Resize

    private func resizeChanged(_ edges: CanvasResizeEdges, _ value: DragGesture.Value) {
        if resizeStart == nil {
            board.backToBoard()
            focusBoard()
            board.select([card.id])
            resizeStart = card.rect
            resizeHapticPlayed = false
            board.beginGesture()
            switch card.content {
            case .terminal, .web:
                frozenBodySize = CGSize(
                    width: CGFloat(card.rect.width),
                    height: CGFloat(card.rect.height) - bodyTop)
            default: break
            }
        }
        guard let start = resizeStart else { return }
        let scale = board.viewportScale
        let outcome = CanvasLayoutMath.resize(
            start, edges: edges,
            dx: Double(value.translation.width) / scale,
            dy: Double(value.translation.height) / scale,
            minimum: card.content.minimumSize,
            aspect: card.content.keepsAspect ? start.width / start.height : nil,
            allowsResistance: !reduceMotion)
        board.showLiveRects([card.id: outcome.rect])
        if outcome.reachedMinimum, !resizeHapticPlayed {
            resizeHapticPlayed = true
            RafuHaptics.alignment(channel: "resize")
        }
    }

    private func resizeEnded() {
        if let rect = board.shownRect(of: card.id) {
            board.commitLiveRects([card.id: rect])
            let clamped = CanvasLayoutMath.clampedToMinimum(
                rect, minimum: card.content.minimumSize)
            if clamped != rect {
                CanvasMotion.animate(RafuMotion.resizeReturn) {
                    board.setRect(clamped, for: card.id)
                }
            }
        }
        board.endGesture()
        resizeStart = nil
        frozenBodySize = nil
    }
}

/// A card that is equal keeps its body when the view around it runs, as it does
/// for each step of a pan. Everything else that a card shows comes from the
/// environment or from an observed model, which run the body themselves. The
/// closures are not compared: they may hold only the board, the session,
/// reference models and state boxes, and never a value of the parent.
extension CanvasCardShell: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card == rhs.card && lhs.board === rhs.board && lhs.session === rhs.session
            && lhs.isConnectionTarget == rhs.isConnectionTarget && lhs.resources == rhs.resources
    }
}

/// Where the title of a card is in the window. Not observed.
final class CanvasCardTitleFrame {
    var value = CGRect.zero
}

extension View {
    /// Takes exactly the size the parent proposes, whatever the content asks
    /// for. `.frame(maxWidth: .infinity, maxHeight: .infinity)` alone is not
    /// enough: with no minimum, a flexible frame reports the larger of the
    /// proposal and its child, so an inflexible child (40 fixed-height
    /// excerpt lines, a centred button block) makes the frame taller than
    /// the card. The board's placement frame then centred that taller card
    /// on its rect, so its top border drew above the stored rect while edges
    /// and handles stayed on it. `minWidth: 0, minHeight: 0` caps the frame
    /// at the proposal; the content overflows from `alignment` instead.
    func canvasCardFill(alignment: Alignment = .topLeading) -> some View {
        frame(
            minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
            alignment: alignment)
    }
}

/// The card's VoiceOver element: its name, state, selection, and actions for
/// the commands that otherwise need a pointer or a menu.
private struct CanvasCardAccessibility: ViewModifier {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let label: String
    let value: String
    let isSelected: Bool

    func body(content: Content) -> some View {
        let commands = CanvasCardCommands(card: card, board: board, session: session)
        content
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "Zoom to Card") { commands.zoomToCard() }
            .accessibilityAction(named: "Connect") {
                session.canvasDialog = .connection(board.id, card.id, nil)
            }
            .accessibilityAction(named: "Move Left") { commands.move(dx: -8, dy: 0) }
            .accessibilityAction(named: "Move Right") { commands.move(dx: 8, dy: 0) }
            .accessibilityAction(named: "Move Up") { commands.move(dx: 0, dy: -8) }
            .accessibilityAction(named: "Move Down") { commands.move(dx: 0, dy: 8) }
            .accessibilityActions {
                if let deliver = commands.deliverMessages {
                    Button(deliver.title, action: deliver.perform)
                }
                // A frame fits its members; it has no size of its own.
                if !card.content.hasDerivedSize {
                    Button("Make Larger") { commands.resize(dw: 8, dh: 8) }
                    Button("Make Smaller") { commands.resize(dw: -8, dh: -8) }
                }
            }
            .accessibilityAction(named: "Remove from Ensemble") { commands.requestRemoval() }
    }
}
