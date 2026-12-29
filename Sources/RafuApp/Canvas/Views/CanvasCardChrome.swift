import AppKit
import RafuCore
import SwiftUI

/// The actions of one card, shared by the header buttons, the "…" menu, the
/// context menu and the VoiceOver actions so they cannot drift apart.
struct CanvasCardCommands {
    struct Action: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let perform: () -> Void
    }

    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    private var resources: CanvasBoardResources? { session.canvasResources[board.id] }

    /// The small observable model of a note card; nil for every other type.
    var noteModel: CanvasNoteModel? {
        guard case .note = card.content else { return nil }
        return session.canvasNoteModel(boardID: board.id, card: card)
    }

    /// The thing the card does: Edit Note, Open in Editor, Start Shell, Load, Open App.
    var primary: Action? {
        switch card.content {
        case .note:
            if noteModel?.isEditing == true {
                return Action(id: "edit", title: "Done Editing", symbol: "checkmark") {
                    noteModel?.endEditing()
                }
            }
            return Action(id: "edit", title: "Edit Note", symbol: "pencil") {
                if noteModel?.beginEditing() != true { board.focus(card.id) }
            }
        case .file(let path), .image(let path):
            return Action(
                id: "open", title: "Open in Editor", symbol: "arrow.up.forward.square"
            ) { session.openCanvasFile(path) }
        case .terminal(let groupID):
            guard let pane = session.terminal.terminalGroup(groupID)?.panes.first else {
                return nil
            }
            if pane.status == .stopped, pane.startAvailability == .available {
                return Action(id: "start", title: "Start Shell", symbol: "play.fill") {
                    board.terminalStartRequest = card.id
                }
            }
            if pane.status == .exited, pane.runtimeKind == .ordinaryShell {
                return Action(id: "restart", title: "Restart Shell", symbol: "arrow.clockwise") {
                    board.terminalStartRequest = card.id
                }
            }
            return nil
        case .web:
            guard let web = resources?.web(for: card) else { return nil }
            if web.destination.isBlank {
                return Action(
                    id: "address", title: "Enter Address", symbol: "character.cursor.ibeam"
                ) { session.focusCanvasWebAddress(card.id, on: board) }
            }
            if web.phase != .live {
                let title = web.phase == .sleeping ? "Wake Page" : "Load"
                return Action(id: "load", title: title, symbol: "play.fill") { load() }
            }
            return Action(id: "reload", title: "Reload", symbol: "arrow.clockwise") { web.reload() }
        case .mermaid, .shape, .text:  // X5 whiteboard
            return Action(
                id: "edit", title: CanvasWhiteboardEditing.editTitle(card.content),
                symbol: "pencil"
            ) { CanvasWhiteboardEditing.shared.request(card.id) }
        default:
            // Whiteboard and diagram kinds have no primary action.
            return nil
        }
    }

    /// The terminal controller of a terminal node, if it runs.
    var terminalControllerID: UUID? {
        guard case .terminal(let groupID) = card.content,
            let pane = session.terminal.terminalGroup(groupID)?.panes.first
        else { return nil }
        return session.terminal.terminalController(for: pane.id)?.id
    }

    /// The number of Ensemble messages that wait for the Antigravity or Grok
    /// Build agent of this node on a live link; `0` for every other node.
    var antigravityWaitingCount: Int {
        guard let id = terminalControllerID else { return 0 }
        return CanvasLiveBridge.shared.antigravityWaitingCount(for: id)
    }

    /// "Deliver Messages" while Ensemble messages wait for this node's
    /// Antigravity or Grok Build agent, also after a Deliver that failed a
    /// check. `nil` when no message waits.
    var deliverMessages: Action? {
        guard let id = terminalControllerID,
            CanvasLiveBridge.shared.antigravityWaitingCount(for: id) > 0
        else { return nil }
        return Action(
            id: "deliverMessages", title: "Deliver Messages", symbol: "tray.and.arrow.down"
        ) {
            AntigravityMessageNudge.current.deliver(id)
        }
    }

    /// "Open Terminal" beside "Deliver Messages" after a Deliver that typed
    /// nothing.
    private var openTerminalAfterRefusal: Action? {
        guard let id = terminalControllerID, AntigravityMessageNudge.current.deliverFails(id)
        else { return nil }
        return Action(id: "openTerminal", title: "Open Terminal", symbol: "terminal") {
            board.focus(card.id)
        }
    }

    /// Extra primary-group items that appear only in the menu.
    var secondary: [Action] {
        if let deliverMessages {
            return [deliverMessages, openTerminalAfterRefusal].compactMap(\.self)
        }
        switch card.content {
        case .web:
            guard let web = resources?.web(for: card) else { return [] }
            var items: [Action] = []
            if web.phase == .live {
                items.append(
                    Action(id: "unload", title: "Unload Page", symbol: "stop.fill") { web.stop() })
            }
            if let url = web.location {
                items.append(
                    Action(
                        id: "browser", title: "Open in Browser", symbol: "safari"
                    ) { NSWorkspace.shared.open(url) })
            }
            return items
        case .file(let path):
            guard CanvasMarkdownCard.isMarkdown(path: path), let resources else { return [] }
            let showsSource = resources.showsSource(for: card.id, path: path)
            return [
                Action(
                    id: "markdownSource",
                    title: showsSource ? "Show Preview" : "Show Source",
                    symbol: showsSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
                ) { resources.toggleSource(for: card.id, path: path) }
            ]
        default:
            return []
        }
    }

    /// "Running", "Not running", "Exited (1)", "Not loaded", or "3/5" for notes.
    var stateWord: String? {
        switch card.content {
        case .terminal(let groupID):
            guard let pane = session.terminal.terminalGroup(groupID)?.panes.first else {
                return agentCardStatus?.word ?? "No terminal yet"
            }
            if let status = agentCardStatus(pane: pane) { return status.word }
            let code = session.terminal.terminalController(for: pane.id)?.shellExitCode
            return CanvasCardPresentation.terminalState(status: pane.status, exitCode: code)
        case .web:
            return resources?.web(for: card)?.stateWord
        case .note(let text):
            if let model = noteModel {
                return model.isEditing ? "Editing" : model.progressText
            }
            return CanvasCardSummaryText.taskCount(in: String(text.prefix(8_192)))
        default:
            return nil
        }
    }

    /// The agent status for this card's terminal pane, or `nil` to keep the
    /// plain terminal-state text in `stateWord` — an ordinary shell no
    /// session has ever matched, every other card kind, or a pane whose
    /// live status maps to nothing here. A card that had an agent and has no
    /// process (after a restart of Rafu, for example) is "Stopped".
    var agentCardStatus: AgentCardStatus? {
        guard case .terminal(let groupID) = card.content else { return nil }
        guard let pane = session.terminal.terminalGroup(groupID)?.panes.first else {
            return isKnownAgent ? .stopped : nil
        }
        return agentCardStatus(pane: pane)
    }

    /// The card was added for an agent, or an agent ran in it.
    private var isKnownAgent: Bool {
        card.startedBy?.cli != nil
            || CanvasAgentResumes.current.lastProgram(board: board.id, card: card.id) != nil
    }

    /// The date `agentCardStatus`'s underlying session last changed, for the
    /// elapsed label and accessibility text. `nil` without a matched
    /// session — including `.stopped`, which is not time-relevant.
    var agentCardStatusDate: Date? {
        guard case .terminal(let groupID) = card.content,
            let pane = session.terminal.terminalGroup(groupID)?.panes.first,
            let controller = session.terminal.terminalController(for: pane.id)
        else { return nil }
        return AgentActivityStore.shared.trackedSession(for: controller)?.updatedAt
    }

    private func agentCardStatus(pane: TerminalPaneSnapshot) -> AgentCardStatus? {
        Self.agentCardStatus(pane: pane, in: session, isKnownAgent: isKnownAgent)
    }

    /// Resolves one pane's agent status from the live store. Shared by the
    /// card header, the Canvas List row, and the bar's agent summary so
    /// they can never disagree about one terminal. `isKnownAgent`: the caller
    /// knows that this terminal had an agent, so an ended one is "Stopped".
    static func agentCardStatus(
        pane: TerminalPaneSnapshot, in session: WorkspaceSession, isKnownAgent: Bool = false
    ) -> AgentCardStatus? {
        let store = AgentActivityStore.shared
        let controller = session.terminal.terminalController(for: pane.id)
        let tracked = controller.flatMap(store.trackedSession(for:))
        let ranAgent: Bool
        if case .directAgentTerminal = pane.runtimeKind {
            ranAgent = true
        } else {
            ranAgent = isKnownAgent
        }
        guard tracked != nil || ranAgent else { return nil }
        let terminalStatus = controller?.status ?? .exited(code: nil)
        let isAcknowledged = controller.map(store.isReplyAcknowledged(for:)) ?? true
        return AgentCardStatus.resolve(
            session: tracked, terminalStatus: terminalStatus, paneStatus: pane.status,
            ranAgent: ranAgent, isReplyAcknowledged: isAcknowledged,
            backgroundCount: controller.map { store.backgroundWork(for: $0).total } ?? 0,
            now: store.now)
    }

    func load() {
        board.focus(card.id)
        session.connectCanvasWeb(card.id, board: board.id)
    }

    func zoomToCard() {
        board.select([card.id])
        board.zoomToCard(card.id)
    }

    func connect(to targetID: CanvasCardID) {
        session.connectCanvasCards(boardID: board.id, from: card.id, to: targetID)
    }

    func move(dx: Double, dy: Double) {
        board.select([card.id])
        session.performCanvasEdit(board) { try board.moveSelection(dx: dx, dy: dy) }
    }

    func resize(dw: Double, dh: Double) {
        board.select([card.id])
        session.performCanvasEdit(board) { try board.resizeSelection(dw: dw, dh: dh) }
    }

    func reorder(toFront: Bool) {
        session.performCanvasEdit(board) { try board.reorder([card.id], toFront: toFront) }
    }

    func requestRemoval() {
        board.select([card.id])
        session.closeSelectedCanvasNodes()
    }
}

/// One menu for every card type, in one order (review C18). Used by the header
/// "…" button and by right-click on the header.
struct CanvasCardMenuContent: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let commands = CanvasCardCommands(card: card, board: board, session: session)
        if let primary = commands.primary {
            Button(primary.title, systemImage: primary.symbol, action: primary.perform)
        }
        CanvasAgentStartMenuItems(card: card, board: board, session: session)
        ForEach(commands.secondary) { item in
            Button(item.title, systemImage: item.symbol, action: item.perform)
        }
        Divider()
        Button("Zoom to Card", systemImage: "arrow.up.left.and.arrow.down.right") {
            commands.zoomToCard()
        }
        Menu("Connect To", systemImage: "point.3.connected.trianglepath.dotted") {
            ForEach(board.cards) { target in
                if target.id != card.id {
                    Button(target.title) { commands.connect(to: target.id) }
                }
            }
        }
        .disabled(board.cards.count < 2)
        if case .terminal = card.content {
            Button("Copy Mention", systemImage: "at") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(
                    CanvasBridgePeer.mention(for: card.title), forType: .string)
            }
            Menu("Agent Profile", systemImage: "person.crop.circle") {
                CanvasAgentProfileMenuItems(card: card, board: board, session: session)
            }
            CanvasShowUsageButton(card: card.id, systemImage: "chart.pie")
        }
        AgentHandoffCardMenuItems(card: card, board: board, session: session)
        CanvasDiagramCardMenuItems(card: card, board: board, session: session)  // X9 diagrams
        GeneratedViewCardMenuItems(card: card, board: board)
        Divider()
        Button("Rename…", systemImage: "pencil") { board.renamingCardID = card.id }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            session.duplicateCanvasCard(board.id, card.id)
        }
        Divider()
        Menu("Arrange", systemImage: "square.3.layers.3d") {
            Button("Bring to Front", systemImage: "square.3.layers.3d.top.filled") {
                commands.reorder(toFront: true)
            }
            Button("Send to Back", systemImage: "square.3.layers.3d.bottom.filled") {
                commands.reorder(toFront: false)
            }
            Menu("Move and Resize") {
                Button("Move Left  ←") { commands.move(dx: -8, dy: 0) }
                Button("Move Right  →") { commands.move(dx: 8, dy: 0) }
                Button("Move Up  ↑") { commands.move(dx: 0, dy: -8) }
                Button("Move Down  ↓") { commands.move(dx: 0, dy: 8) }
                // A frame fits its members; it has no size of its own.
                if !card.content.hasDerivedSize {
                    Divider()
                    Button("Make Narrower  ⌥⌘←") { commands.resize(dw: -8, dh: 0) }
                    Button("Make Wider  ⌥⌘→") { commands.resize(dw: 8, dh: 0) }
                    Button("Make Shorter  ⌥⌘↑") { commands.resize(dw: 0, dh: -8) }
                    Button("Make Taller  ⌥⌘↓") { commands.resize(dw: 0, dh: 8) }
                }
            }
        }
        Divider()
        Button("Remove from Ensemble…", systemImage: "minus.circle", role: .destructive) {
            commands.requestRemoval()
        }
    }
}

/// The rules of the inline title field, kept apart from the view.
nonisolated enum CanvasInlineRename {
    /// The title to save for `draft`, or `nil` when nothing changes: the
    /// trimmed draft equals the current title, or it is not a valid title.
    static func committedTitle(draft: String, current: String) -> String? {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != current, CanvasDocument.validTitle(name) else { return nil }
        return name
    }

    /// Board shortcuts (Return, Space, Delete, arrows, Tab, N, T, ⌘A, ⌘Z)
    /// apply only when no card content is active, no title field is open, the
    /// Find in Ensemble field is closed, and no link label is being edited.
    /// Otherwise typing "n" in the find field would add a note. The link label
    /// popover is a child of the board view, so its key presses also reach the
    /// board's `onKeyPress` handlers: "t" added a terminal and Space was lost.
    static func boardTakesKeys(
        contentIsActive: Bool, renamingCardID: CanvasCardID?, isFindPresented: Bool,
        isEditingLinkLabel: Bool = false
    ) -> Bool {
        !contentIsActive && renamingCardID == nil && !isFindPresented && !isEditingLinkLabel
    }
}

/// Inline title editing (double-click the title, or Rename…). Return and
/// clicking away save; Esc cancels. The save is one undoable board edit, the
/// same as the Rename Card dialog, and the stored title wins over automatic
/// terminal titles (`CanvasCardShell.displayTitle`).
struct CanvasCardRenameField: View {
    @Environment(\.rafuTheme) private var theme
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let fontSize: Double
    /// The title the header shows, when it differs from the stored title (a
    /// terminal card with an automatic name shows its pane's name). The field
    /// starts with it, and saving it unchanged changes nothing.
    var shownTitle: String?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Card name", text: $text)
            .textFieldStyle(.plain)
            .font(.rafu(fontSize, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .focused($focused)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusWorkbenchField)
                    .fill(theme.palette.fieldBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusWorkbenchField)
                    .strokeBorder(theme.palette.focusRing, lineWidth: 1)
            )
            .onSubmit { commit() }
            .onKeyPress(.escape) {
                board.renamingCardID = nil
                return .handled
            }
            .onAppear {
                text = shownTitle ?? card.title
                focused = true
            }
            .onChange(of: focused) { _, isFocused in
                // Focus moved away (a click elsewhere): save, as Return does.
                // Esc closes the field first, so it never saves.
                if !isFocused, board.renamingCardID == card.id { commit() }
            }
            .accessibilityLabel("Card name")
    }

    private func commit() {
        board.renamingCardID = nil
        if let shownTitle,
            text.trimmingCharacters(in: .whitespacesAndNewlines) == shownTitle
        {
            return
        }
        guard let name = CanvasInlineRename.committedTitle(draft: text, current: card.title)
        else { return }
        session.performCanvasEdit(board) {
            try board.edit { value in
                if let index = value.cards.firstIndex(where: { $0.id == card.id }) {
                    value.cards[index].title = name
                }
            }
        }
    }
}

/// Return to Board, shown only while this card's content has focus. An icon;
/// the tooltip has the name and the shortcut.
struct CanvasReturnToBoardButton: View {
    let action: () -> Void

    var body: some View {
        RafuIconButton(
            "Return to Board", icon: "rectangle.portrait.and.arrow.right",
            tooltip: "Return to Board",
            shortcut: "⌃⇥", size: 22, iconSize: 12, action: action
        )
        .accessibilityHint("Moves keyboard focus out of the card. The card stays selected.")
    }
}

/// Header chip: "3/5", "Full access", or the mark of an agent. Shape and word,
/// not colour alone.
struct CanvasHeaderBadge: View {
    @Environment(\.rafuTheme) private var theme
    /// Nil draws the mark alone; the caller then gives a tooltip.
    var text: String?
    var symbol: String?
    /// A vendor mark in place of the symbol.
    var icon: ConductorCLIID?

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                AgentIconView(cli: icon, size: 12).accessibilityHidden(true)
            } else if let symbol {
                Image(systemName: symbol).font(.rafu(9))
            }
            if let text { Text(text) }
        }
        .font(.rafu(11, weight: .medium))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.horizontal, text == nil ? 4 : 6).padding(.vertical, 1)
        .background(Capsule().fill(theme.palette.chipBackground))
        .fixedSize()
    }
}

/// Eight 8 pt hit zones around the card with the matching resize cursors. A
/// selected card has a small arc at each corner; the zone under the pointer
/// shows an arc (corner) or a short line (edge).
struct CanvasResizeZones: View {
    @Environment(\.rafuTheme) private var theme
    let size: CGSize
    let scale: Double
    let showsHandles: Bool
    let changed: (CanvasResizeEdges, DragGesture.Value) -> Void
    let ended: () -> Void
    @State private var hovered: CanvasResizeEdges?

    /// 8 screen points, never smaller than 8 board units.
    private var zone: CGFloat { CGFloat(min(40, max(8, 8 / max(scale, 0.01)))) }

    var body: some View {
        ZStack {
            ForEach(CanvasResizeEdges.all, id: \.rawValue) { edges in
                zoneView(edges)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay { marks }
    }

    private var marks: some View {
        ZStack {
            ForEach(CanvasResizeEdges.all, id: \.rawValue) { edges in
                if Self.isCorner(edges) {
                    if showsHandles || hovered == edges {
                        CanvasCornerMark(edges: edges)
                            .stroke(
                                theme.palette.accent.opacity(0.9),
                                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                            )
                            .padding(-CanvasCornerMark.gap)
                    }
                } else if hovered == edges {
                    let isUpright = edges == .left || edges == .right
                    Capsule().fill(theme.palette.accent.opacity(0.9))
                        .frame(width: isUpright ? 3 : 28, height: isUpright ? 28 : 3)
                        .frame(
                            maxWidth: .infinity, maxHeight: .infinity,
                            alignment: Self.alignment(for: edges)
                        )
                        .padding(-1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func isCorner(_ edges: CanvasResizeEdges) -> Bool {
        edges.rawValue.nonzeroBitCount == 2
    }

    private func zoneView(_ edges: CanvasResizeEdges) -> some View {
        let isCorner = Self.isCorner(edges)
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        let width: CGFloat =
            isCorner ? zone * 1.5 : (horizontal ? zone : max(0, size.width - zone * 3))
        let height: CGFloat =
            isCorner ? zone * 1.5 : (vertical ? zone : max(0, size.height - zone * 3))
        return Color.clear
            .frame(width: width, height: height)
            .contentShape(.rect)
            .pointerStyle(Self.pointer(for: edges))
            .onHover { inside in
                if inside {
                    hovered = edges
                } else if hovered == edges {
                    hovered = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { changed(edges, $0) }
                    .onEnded { _ in ended() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: edges))
            .accessibilityHidden(true)
    }

    private static func alignment(for edges: CanvasResizeEdges) -> Alignment {
        let left = edges.contains(.left)
        let right = edges.contains(.right)
        let top = edges.contains(.top)
        let bottom = edges.contains(.bottom)
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .topLeading
        case (_, true, true, _): return .topTrailing
        case (true, _, _, true): return .bottomLeading
        case (_, true, _, true): return .bottomTrailing
        case (true, _, _, _): return .leading
        case (_, true, _, _): return .trailing
        case (_, _, true, _): return .top
        default: return .bottom
        }
    }

    private static func pointer(for edges: CanvasResizeEdges) -> PointerStyle {
        let left = edges.contains(.left)
        let right = edges.contains(.right)
        let top = edges.contains(.top)
        let bottom = edges.contains(.bottom)
        switch (left, right, top, bottom) {
        case (true, _, true, _): return .frameResize(position: .topLeading)
        case (_, true, true, _): return .frameResize(position: .topTrailing)
        case (true, _, _, true): return .frameResize(position: .bottomLeading)
        case (_, true, _, true): return .frameResize(position: .bottomTrailing)
        case (true, _, _, _): return .frameResize(position: .leading)
        case (_, true, _, _): return .frameResize(position: .trailing)
        case (_, _, true, _): return .frameResize(position: .top)
        default: return .frameResize(position: .bottom)
        }
    }
}

/// Round B (B9): the agent badge a card header shows for
/// `CanvasAgentProvenanceRecord.lifetime` after an agent added, moved,
/// resized or wrote it. Not interactive; the record's own task prunes it.
struct CanvasAgentProvenanceBadge: View {
    let record: CanvasAgentProvenanceRecord

    var body: some View {
        CanvasHeaderBadge(symbol: record.symbol, icon: record.cli)
            .help(
                "\(record.byline) · \(record.date.formatted(date: .omitted, time: .shortened))"
            )
            .accessibilityHidden(true)
            .task(id: record.date) {
                let remaining =
                    CanvasAgentProvenanceRecord.lifetime
                    - Date().timeIntervalSince(record.date)
                if remaining > 0 {
                    do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
                }
                CanvasAgentProvenanceStore.shared.prune(now: Date())
            }
    }
}
