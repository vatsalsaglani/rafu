import SwiftUI

struct CanvasCommands: Commands {
    @FocusedValue(\.workspaceSession) private var session
    @AppStorage(CanvasOverviewPreference.pinnedKey) private var overviewPinned = false
    private var board: CanvasBoardState? { session?.selectedCanvas }
    private var viewMode: CanvasViewMode {
        board.map { EnsembleViewSwitching.mode(for: $0.id, in: .ensemble) } ?? .board
    }
    /// Nil while the tab shows Chat. An item that acts on what the board shows
    /// must not act on a board that the user cannot see.
    private var shownBoard: CanvasBoardState? { viewMode == .board ? board : nil }
    private var recentCanvases: [CanvasSummary] {
        CanvasRecentBoards.recents(session?.canvas.library ?? [], excluding: board?.id)
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Ensemble…") { session?.requestNewCanvas() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(session?.rootURL == nil)
            Button("Open Ensemble…") { session?.requestCanvasLibrary() }.disabled(
                session?.rootURL == nil)
            // The bar has no name menu (UX Round C, W1): recents, rename,
            // duplicate and close are here and in the tab's context menu.
            Menu("Open Recent Ensemble") {
                ForEach(recentCanvases) { item in
                    Button(item.title) { Task { await session?.openCanvas(item.id) } }
                }
            }
            .disabled(recentCanvases.isEmpty)
            Button("Rename Ensemble…") {
                if let board { session?.canvasDialog = .renameBoard(board.id) }
            }
            .disabled(board == nil)
            Button("Duplicate Ensemble") {
                if let board { session?.saveCanvasCopy(board.id) }
            }
            .disabled(board == nil || session?.rootURL == nil)
            Button("Close Ensemble") {
                if let board { session?.closeCanvas(board.id) }
            }
            .disabled(board == nil)
            CanvasEnsembleFileCommandItems(session: session, board: board)  // X5 ensemble file
        }
        CommandMenu("Ensemble") {
            Button(EnsembleViewSwitching.menuTitle(for: viewMode)) {
                if let board { EnsembleViewSwitching.toggle(board, in: .ensemble) }
            }
            .keyboardShortcut("b", modifiers: [.control, .command])
            .disabled(board == nil)
            Divider()
            ChatAgentCommandItems(board: board, viewMode: viewMode, session: session)
            Divider()
            if let board, let session {
                Menu("Add to Ensemble") {
                    CanvasAddMenuItems(board: board, session: session, view: viewMode)
                }
                terminalShellShortcutItems(board: board, session: session)
                Menu("Tools") { toolItems(board: board, session: session) }
                    .disabled(viewMode == .chat)
                // X9 diagrams
                CanvasDiagramMenuItems(board: board, session: session, showsShortcut: true)
                Divider()
                if viewMode == .board {
                    cardNavigationItems(board: board, session: session)
                    // Declared here, not beside Find in File…, so ⌘F exists
                    // only while an Ensemble board shows (the file-find item is
                    // disabled then: no document is selected).
                    Button("Find in Ensemble…") { board.isFindPresented = true }
                        .keyboardShortcut("f", modifiers: .command)
                    Button(
                        CanvasMessageFieldState.menuTitle(
                            isShown: AppearanceSettings.shared.effective.boardMessageField)
                    ) { CanvasMessageFieldState.toggle(on: board) }
                    .keyboardShortcut(CanvasNavigationShortcuts.messageField)
                    CanvasReplyMenu(board: board)
                }
            }
            Divider()
            Button("Zoom to Fit") { shownBoard?.fitAll() }
                .keyboardShortcut("9", modifiers: .command)
                .disabled(shownBoard == nil)
            Button("Zoom to Selection") { shownBoard?.zoomToSelection() }
                .keyboardShortcut("9", modifiers: [.command, .option])
                .disabled(shownBoard?.selection.isEmpty != false)
            Button("Actual Size") { shownBoard?.actualSize() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(shownBoard == nil)
            Button("Zoom In") { shownBoard?.zoom(1.2) }.disabled(shownBoard == nil)
            Button("Zoom Out") { shownBoard?.zoom(1 / 1.2) }
                .disabled(
                    shownBoard.map { CanvasZoomMetrics.isAtInteractiveFloor($0.viewportScale) }
                        ?? true)
            // ⌥⌘M is the system's Minimize All, and ⌃⌥M (no ⌘) would take a
            // key from a focused terminal card, so the overview uses ⌃⌘M.
            Toggle("Show Overview", isOn: $overviewPinned)
                .keyboardShortcut("m", modifiers: [.control, .command])
            Divider()
            Menu("Arrange") {
                Button("Tidy Up") {
                    if let board { session?.performCanvasEdit(board) { try board.arrange() } }
                }
                .disabled(shownBoard == nil)
                Divider()
                ForEach(CanvasAlignment.allCases, id: \.self) { alignment in
                    Button(alignment.title) {
                        if let board {
                            session?.performCanvasEdit(board) { try board.align(alignment) }
                        }
                    }
                    .disabled((shownBoard?.selection.count ?? 0) < 2)
                }
                Divider()
                ForEach(CanvasDistribution.allCases, id: \.self) { distribution in
                    Button(distribution.title) {
                        if let board {
                            session?.performCanvasEdit(board) { try board.distribute(distribution) }
                        }
                    }
                    .disabled((shownBoard?.selection.count ?? 0) < 3)
                }
                Divider()
                Button("Bring to Front") {
                    if let board {
                        session?.performCanvasEdit(board) { try board.bringSelectionToFront() }
                    }
                }
                .disabled(shownBoard?.selection.isEmpty != false)
                Button("Send to Back") {
                    if let board {
                        session?.performCanvasEdit(board) { try board.sendSelectionToBack() }
                    }
                }
                .disabled(shownBoard?.selection.isEmpty != false)
            }
            .disabled(shownBoard == nil)
            Menu("Show Links") {
                ForEach(CanvasLinkVisibility.allCases, id: \.self) { choice in
                    Button {
                        shownBoard?.linkVisibility = choice
                    } label: {
                        if shownBoard?.linkVisibility == choice {
                            Label(choice.title, systemImage: "checkmark")
                        } else {
                            Text(choice.title)
                        }
                    }
                }
            }
            .disabled(shownBoard == nil)
            Button("Pause All Links") {
                if let board { CanvasLiveBridge.shared.pauseAll(in: board) }
            }
            .disabled(board?.connections.contains { $0.behavior == .session } != true)
            Button("Resume All Links") {
                if let board { CanvasLiveBridge.shared.resumeAll(in: board) }
            }
            .disabled(board?.connections.contains { $0.behavior == .session } != true)
            CanvasResumeAllMenuItem(board: board, session: session)
            agentProfileItems
            // On only for a web card, so that a focused terminal keeps Command-L.
            Button("Go to Web Address") {
                if let board, let session,
                    let id = session.canvasWebAddressCard(on: board, viewMode: viewMode)
                {
                    session.focusCanvasWebAddress(id, on: board)
                }
            }
            .keyboardShortcut("l", modifiers: .command)
            .disabled(
                board.flatMap { session?.canvasWebAddressCard(on: $0, viewMode: viewMode) } == nil)
            Button("Connect Selected Cards…") {
                if let board { session?.requestCanvasConnection(board.id) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            .disabled(shownBoard?.selection.count != 2)
            // The menu path for deleting a selected link. Plain Backspace is
            // never a menu key: it would take the key from text input. The
            // item is off while card content has the keys, so Command-Delete
            // still deletes to the line start in a note or a terminal.
            Button("Delete Link") { board?.deleteSelectedConnectionIfAny() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(
                    shownBoard?.selectedConnection == nil
                        || shownBoard?.contentIsActive != false
                        || shownBoard?.renamingCardID != nil
                        || shownBoard?.isFindPresented == true
                        || shownBoard?.labelEditorConnectionID != nil)
            Divider()
            Button("Zoom to Card") {
                if let id = board?.selection.first { board?.zoomToCard(id) }
            }
            .disabled(shownBoard?.selection.count != 1)
            Button("Reset View") {
                if let board, let id = GeneratedViewActions.resetTarget(on: board) {
                    GeneratedViewActions.reset(id, on: board)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(shownBoard.flatMap(GeneratedViewActions.resetTarget(on:)) == nil)
            Button("Return to Board") {
                board?.backToBoard()
            }
            .keyboardShortcut(.tab, modifiers: .control)
            .disabled(board?.contentIsActive != true)
            Divider()
            Button("Undo Ensemble Layout") { board?.performUndo() }.disabled(
                shownBoard?.canUndo != true)
            Button("Redo Ensemble Layout") { board?.performRedo() }.disabled(
                shownBoard?.canRedo != true)
            Button("Select All Cards") {
                if let board { board.select(Set(board.cards.map(\.id))) }
            }
            .disabled(shownBoard?.cards.isEmpty != false)
            Button("Close Selected Cards") { session?.closeSelectedCanvasNodes() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(shownBoard == nil || session?.canCloseSelectedCanvasNodes != true)
            Button("Remove Selected Cards…") {
                if let board { session?.requestCanvasCardRemoval(board.id) }
            }.disabled(shownBoard?.selection.isEmpty != false)
        }
        CommandGroup(after: .help) {
            Button("Ensemble Shortcuts") { session?.canvasDialog = .shortcuts }
                .disabled(session == nil)
        }
    }

    /// Ensemble ▸ Agent Profile for the selected terminal node, and Default
    /// Agent Profile for the board and the workspace. The keyboard path to
    /// the node badge's choices.
    @ViewBuilder
    private var agentProfileItems: some View {
        Divider()
        if let board, let session,
            let card = CanvasAgentProfileCommandTarget.terminal(in: board)
        {
            Menu("Agent Profile") {
                CanvasAgentProfileMenuItems(card: card, board: board, session: session)
            }
            CanvasShowUsageButton(card: card.id)
        } else {
            Menu("Agent Profile") {}.disabled(true)
            Button("Show Usage") {}.disabled(true)
        }
        if let board, let session {
            Menu("Default Agent Profile") {
                Menu("For This Ensemble") {
                    CanvasAgentProfileDefaultMenuItems(
                        scope: .board, board: board, session: session)
                }
                Menu("For This Workspace") {
                    CanvasAgentProfileDefaultMenuItems(
                        scope: .workspace, board: board, session: session)
                }
                .disabled(session.canvas.workspace == nil)
                Divider()
                CanvasAgentProfileManageButton()
            }
        } else {
            Menu("Default Agent Profile") {}.disabled(true)
        }
    }

    /// The tool bar's tools plus Icon Library… and Convert Selection to
    /// Frame. Plain titles with no key equivalents: their letters are board
    /// keys (`CanvasBoardKeyMap`), and a modifier-free menu equivalent would
    /// take the letter from every text field.
    @ViewBuilder
    private func toolItems(board: CanvasBoardState, session: WorkspaceSession) -> some View {
        let tool = CanvasWhiteboardTool.forBoard(board.id)
        ForEach(CanvasWhiteboardToolKind.allCases) { kind in
            Button(kind.title, systemImage: kind.symbol) {
                CanvasToolPalette.choose(kind, tool: tool, board: board, session: session)
            }
        }
        Divider()
        Button("Icon Library…", systemImage: "square.grid.3x3") {
            CanvasDiagramPanels.showLibrary(board: board, session: session)
        }
        Button("Convert Selection to Frame", systemImage: "rectangle.dashed") {
            session.performCanvasEdit(board) { try board.convertSelectionToFrame() }
        }
        .disabled(board.selection.isEmpty)
    }

    /// ⌃⌥1…⌃⌥9: one shortcut per discovered-shell catalog position (1 = the
    /// default shell), so every shell has its own key without opening the
    /// nested "Terminal with Shell" menu. Exists only while an Ensemble
    /// board is the focused tab (this is inside the `if let board, session`
    /// block above), so the key is never a live app-wide equivalent
    /// otherwise. With exactly one shell there is nothing to choose between,
    /// so ⌃⌥1 instead adds a plain terminal.
    @ViewBuilder
    private func terminalShellShortcutItems(board: CanvasBoardState, session: WorkspaceSession)
        -> some View
    {
        let shells = session.availableTerminalShells
        if shells.count >= 2 {
            ForEach(Array(shells.prefix(9).enumerated()), id: \.element.id) { offset, shell in
                Button(
                    "Terminal — \(TerminalNaming.shellMenuTitle(for: shell, among: shells))"
                ) {
                    session.addCanvasTerminal(board.id, shell: shell)
                }
                .keyboardShortcut(CanvasNavigationShortcuts.shellShortcut(forPosition: offset + 1))
            }
        } else {
            Button("Add Terminal") { session.addCanvasTerminal(board.id) }
                .keyboardShortcut(CanvasNavigationShortcuts.shellShortcut(forPosition: 1))
        }
    }

    /// ⌃⌘←↑→↓ move focus to the spatially adjacent card; ⌃⌘] and ⌃⌘[ move to
    /// the next/previous card in reading order. All six live only while an
    /// Ensemble board is focused (the surrounding `if let board, session`),
    /// and the four directional ones additionally stay disabled whenever
    /// "Focus Terminal Pane" in that same direction is enabled — the two
    /// features share ⌃⌘←↑→↓ by design, but a canvas terminal card is always
    /// one pane (`moveTerminalGroupToEnsemble` only accepts a one-pane
    /// group), so pane-direction focus can never actually be enabled while
    /// an Ensemble board is the focused tab. The guard exists for safety if
    /// that invariant ever changes.
    @ViewBuilder
    private func cardNavigationItems(board: CanvasBoardState, session: WorkspaceSession)
        -> some View
    {
        let keys = CanvasNavigationShortcuts.cardNavigation
        Button("Focus Card Left") { session.focusCanvasCard(direction: .left) }
            .keyboardShortcut(keys[0])
            .disabled(directionalFocusUnavailable(.left, session: session))
        Button("Focus Card Right") { session.focusCanvasCard(direction: .right) }
            .keyboardShortcut(keys[1])
            .disabled(directionalFocusUnavailable(.right, session: session))
        Button("Focus Card Up") { session.focusCanvasCard(direction: .up) }
            .keyboardShortcut(keys[2])
            .disabled(directionalFocusUnavailable(.up, session: session))
        Button("Focus Card Down") { session.focusCanvasCard(direction: .down) }
            .keyboardShortcut(keys[3])
            .disabled(directionalFocusUnavailable(.down, session: session))
        Button("Focus Next Card") { session.focusNextCanvasCard(forward: true) }
            .keyboardShortcut(keys[4])
        Button("Focus Previous Card") { session.focusNextCanvasCard(forward: false) }
            .keyboardShortcut(keys[5])
    }

    private func directionalFocusUnavailable(
        _ direction: CanvasCardDirection, session: WorkspaceSession
    ) -> Bool {
        let paneDirection: TerminalPaneFocusDirection
        switch direction {
        case .left: paneDirection = .left
        case .right: paneDirection = .right
        case .up: paneDirection = .up
        case .down: paneDirection = .down
        }
        return session.terminalGroupPresentationAvailability(.focus(paneDirection)).isEnabled
    }
}

/// The saved Ensembles a "Recent" list offers: the library minus the board
/// already shown, at most `limit`.
nonisolated enum CanvasRecentBoards {
    static let limit = 8

    static func recents(_ library: [CanvasSummary], excluding id: CanvasID?) -> [CanvasSummary] {
        Array(library.filter { $0.id != id }.prefix(limit))
    }
}
