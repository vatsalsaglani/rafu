import SwiftUI

/// What the Add menu and the Add popover can make (review C19, 7.4).
enum CanvasAddKind: CaseIterable, Identifiable {
    case note, terminal, file, image, webApp

    var id: Self { self }

    /// The kinds whose title contains `query` (case-insensitive), in menu
    /// order. An empty query matches every kind.
    static func matches(_ query: String) -> [CanvasAddKind] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return allCases }
        return allCases.filter { $0.title.localizedCaseInsensitiveContains(text) }
    }

    var title: String {
        switch self {
        case .note: "Note"
        case .terminal: "Terminal"
        case .file: "File…"
        case .image: "Image…"
        case .webApp: "Web Page"
        }
    }

    /// The board letter (`CanvasBoardKeyMap.addKeys`), shown on the Add
    /// palette tile.
    var key: Character? { CanvasBoardKeyMap.addKeys[self] }

    var symbol: String {
        switch self {
        case .note: "note.text"
        case .terminal: "apple.terminal"
        case .file: "doc"
        case .image: "photo"
        case .webApp: "globe"
        }
    }

    /// Adds the card. With `center` (board units) it appears there; otherwise
    /// at the middle of the visible board. A terminal starts its shell (the
    /// add is the user's explicit action); a web page waits for its address.
    /// `animated` false is the keyboard path
    /// (N, T): the card appears at once, with no spring.
    @MainActor
    func perform(
        on board: CanvasBoardState, session: WorkspaceSession, center: CGPoint? = nil,
        animated: Bool = true
    ) {
        board.creationCenter = center
        guard animated else {
            board.withoutCreationMotion { perform(session: session, boardID: board.id) }
            return
        }
        perform(session: session, boardID: board.id)
    }

    @MainActor
    private func perform(session: WorkspaceSession, boardID: CanvasID) {
        switch self {
        case .note: session.addCanvasNote(boardID)
        case .terminal: session.addCanvasTerminal(boardID)
        case .file: session.chooseCanvasFile(boardID, imageOnly: false)
        case .image: session.chooseCanvasFile(boardID, imageOnly: true)
        case .webApp: session.addCanvasWebPage(boardID)
        }
    }
}

/// One row the Add menu or the Add popover can create: a fixed card kind, or
/// (on a machine with more than one shell) a specific shell's terminal
/// (terminal-manager.md T-C; review C19, 7.4).
enum CanvasAddItem: Equatable, Identifiable {
    case kind(CanvasAddKind)
    case terminalShell(TerminalShell)

    var id: String {
        switch self {
        case .kind(let kind): "kind.\(kind.rawID)"
        case .terminalShell(let shell): "shell:\(shell.path)"
        }
    }

    var symbol: String {
        switch self {
        case .kind(let kind): kind.symbol
        case .terminalShell: "apple.terminal"
        }
    }

    /// `shells` is the full catalog, needed only to de-duplicate a shell
    /// row's name against another shell of the same name
    /// (`TerminalNaming.shellMenuTitle`); a kind row ignores it.
    func title(amongShells shells: [TerminalShell]) -> String {
        switch self {
        case .kind(let kind): kind.title
        case .terminalShell(let shell):
            "Terminal — " + TerminalNaming.shellMenuTitle(for: shell, among: shells)
        }
    }

    /// Every row the Add popover offers: the fixed kinds, then one row per
    /// shell — but only when the machine has more than one shell. A single
    /// shell has nothing to choose between, so the plain "Terminal" kind
    /// stays the only terminal row.
    static func all(shells: [TerminalShell]) -> [CanvasAddItem] {
        CanvasAddKind.allCases.map(CanvasAddItem.kind)
            + (shells.count >= 2 ? shells.map(CanvasAddItem.terminalShell) : [])
    }

    /// The rows whose title contains `query` (case-insensitive), in
    /// `all(shells:)` order. An empty query matches every row.
    static func matches(_ query: String, shells: [TerminalShell]) -> [CanvasAddItem] {
        let items = all(shells: shells)
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return items }
        return items.filter { $0.title(amongShells: shells).localizedCaseInsensitiveContains(text) }
    }

    /// Adds the card, same placement rule as `CanvasAddKind.perform`.
    @MainActor
    func perform(on board: CanvasBoardState, session: WorkspaceSession, center: CGPoint? = nil) {
        switch self {
        case .kind(let kind): kind.perform(on: board, session: session, center: center)
        case .terminalShell(let shell):
            board.creationCenter = center
            session.addCanvasTerminal(board.id, shell: shell)
        }
    }
}

extension CanvasAddKind {
    /// A stable string for `CanvasAddItem.id`. `CanvasAddKind.id` is `Self`
    /// itself (no raw value), so this gives it one.
    fileprivate var rawID: String {
        switch self {
        case .note: "note"
        case .terminal: "terminal"
        case .file: "file"
        case .image: "image"
        case .webApp: "webApp"
        }
    }
}

/// The menu bar's Add list: the kinds of the side panel's + list with their
/// keys, then the terminals, the agents and the icons.
struct CanvasAddMenuItems: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    /// The view of the Ensemble that is in front.
    let view: CanvasViewMode

    var body: some View {
        ChatPanelAddMenuItems(board: board, session: session, view: view)
        Divider()
        Button(CanvasAddKind.terminal.title, systemImage: CanvasAddKind.terminal.symbol) {
            CanvasAddKind.terminal.perform(on: board, session: session)
        }
        Menu("Agent") { CanvasAgentAddMenuItems(board: board, session: session) }
        let shells = session.availableTerminalShells
        if shells.count >= 2 {
            Menu("Terminal with Shell") {
                ForEach(shells) { shell in
                    Button(TerminalNaming.shellMenuTitle(for: shell, among: shells)) {
                        session.addCanvasTerminal(board.id, shell: shell)
                    }
                }
            }
        }
        CanvasDiagramAddMenuItem(board: board, session: session)  // X9 diagrams
    }
}

/// The "+" in the Ensemble bar. It opens the same Add palette as a
/// double-click on the board; the card lands at the middle of the visible
/// board. The menu bar keeps the classic list (`CanvasAddMenuItems`).
struct CanvasAddCardMenu: View {
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        @Bindable var board = board
        Button {
            board.isAddListPresented = true
        } label: {
            Label("Add to Ensemble", systemImage: "plus")
        }
        .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 13))
        .disabled(board.cards.count >= CanvasLimits.cards)
        .help("Add to Ensemble (\(RafuKeyHint.text(for: CanvasNavigationShortcuts.addList)))")
        .accessibilityLabel("Add to Ensemble")
        .popover(isPresented: $board.isAddListPresented, arrowEdge: .bottom) {
            CanvasAddPopover(
                board: board, session: session, boardPoint: nil,
                dismiss: { board.isAddListPresented = false })
        }
    }
}

/// One cell of the Add palette: a card-type tile, the icon-library tile, an
/// agent row (an agent kind with an account), or a shell chip. Tiles come
/// first, then agent rows, then chips; that is also the keyboard order.
enum CanvasAddPaletteEntry: Equatable, Identifiable {
    case item(CanvasAddItem)
    case serviceIcon
    case agent(CanvasAgentStartCatalog.Entry)

    static let serviceIconTitle = "Service Icon…"

    var id: String {
        switch self {
        case .item(let item): item.id
        case .serviceIcon: "serviceIcon"
        case .agent(let entry): entry.id
        }
    }

    var isChip: Bool {
        if case .item(.terminalShell) = self { return true }
        return false
    }

    var isAgent: Bool {
        if case .agent = self { return true }
        return false
    }

    /// Tiles (every matching card kind, then the icon library), then the
    /// matching agent rows, then chips (the matching shells, only on a
    /// machine with two or more). Same type-ahead as `CanvasAddItem.matches`
    /// and `CanvasAgentStartCatalog.matches`.
    static func entries(
        matching query: String, shells: [TerminalShell],
        agents: [CanvasAgentStartCatalog.Entry] = []
    ) -> [Self] {
        let items = CanvasAddItem.matches(query, shells: shells)
        let text = query.trimmingCharacters(in: .whitespaces)
        let tiles = items.filter { if case .kind = $0 { true } else { false } }.map(Self.item)
        let library: [Self] =
            text.isEmpty || serviceIconTitle.localizedCaseInsensitiveContains(text)
            ? [.serviceIcon] : []
        let agentRows = CanvasAgentStartCatalog.matches(query, in: agents).map(Self.agent)
        let chips = items.filter { if case .terminalShell = $0 { true } else { false } }
            .map(Self.item)
        return tiles + library + agentRows + chips
    }
}

/// Arrow-key movement over the Add palette: a 3-column tile grid, then a
/// one-column list of agent rows, then a 2-column chip grid, row-major.
/// Pure, so it is unit-tested.
nonisolated enum CanvasAddPaletteNavigation {
    static let tileColumns = 3
    static let chipColumns = 2

    enum Direction { case left, right, up, down }

    static func move(
        _ index: Int, _ direction: Direction, tileCount: Int, agentCount: Int = 0,
        chipCount: Int
    ) -> Int {
        let total = tileCount + agentCount + chipCount
        guard total > 0 else { return 0 }
        let index = min(max(index, 0), total - 1)
        let chipStart = tileCount + agentCount
        let inAgents = index >= tileCount && index < chipStart
        let inChips = index >= chipStart
        let lastRowStart = tileCount > 0 ? ((tileCount - 1) / tileColumns) * tileColumns : 0
        switch direction {
        case .left:
            return max(index - 1, 0)
        case .right:
            return min(index + 1, total - 1)
        case .down:
            if inChips {
                let next = index + chipColumns
                return next < total ? next : index
            }
            if inAgents {
                if index + 1 < chipStart { return index + 1 }
                return chipCount > 0 ? chipStart : index
            }
            if index + tileColumns < tileCount { return index + tileColumns }
            // A short last row with no tile in this column: its last tile.
            let lastRow = (tileCount - 1) / tileColumns
            if index / tileColumns < lastRow { return tileCount - 1 }
            if agentCount > 0 { return tileCount }
            guard chipCount > 0 else { return index }
            return chipStart + min(index % tileColumns, chipColumns - 1, chipCount - 1)
        case .up:
            if inAgents {
                if index > tileCount { return index - 1 }
                return tileCount > 0 ? lastRowStart : index
            }
            if !inChips {
                return index - tileColumns >= 0 ? index - tileColumns : index
            }
            let chip = index - chipStart
            if chip - chipColumns >= 0 { return index - chipColumns }
            if agentCount > 0 { return chipStart - 1 }
            guard tileCount > 0 else { return index }
            return min(lastRowStart + chip % chipColumns, tileCount - 1)
        }
    }
}

/// The Add palette: search on top, a grid of card-type tiles, then (with two
/// or more shells) one chip per shell. Opened by the bar's "+" (card at the
/// visible centre, `boardPoint == nil`) and by a double-click on the board
/// (card at the clicked point). Type to filter, arrows to move, Return to
/// add, Escape to close. Highlight changes are immediate, never animated.
struct CanvasAddPopover: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    /// Board-space centre for the new card, or `nil` for the middle of the
    /// visible board.
    let boardPoint: CGPoint?
    let dismiss: () -> Void
    @State private var query = ""
    @State private var highlighted = 0
    @State private var hovered: String?
    @FocusState private var queryFocused: Bool
    @RafuScaled(Self.tileSize.width) private var tileWidth

    private var shells: [TerminalShell] { session.availableTerminalShells }

    var body: some View {
        let entries = CanvasAddPaletteEntry.entries(
            matching: query, shells: shells, agents: CanvasAgentStartCatalog.live())
        let tiles = entries.filter { !$0.isChip && !$0.isAgent }
        let agents = entries.filter(\.isAgent)
        let chips = entries.filter(\.isChip)
        let current = entries.indices.contains(highlighted) ? entries[highlighted] : nil
        VStack(alignment: .leading, spacing: 10) {
            searchField(
                entries,
                counts: Counts(tiles: tiles.count, agents: agents.count, chips: chips.count))
            if !tiles.isEmpty {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(tileWidth), spacing: 8),
                        count: CanvasAddPaletteNavigation.tileColumns),
                    alignment: .leading, spacing: 8
                ) {
                    ForEach(tiles) { entry in
                        tile(entry, isHighlighted: entry == current)
                    }
                }
            }
            if !agents.isEmpty {
                agentSection(agents, current: current)
            }
            if !chips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Shells")
                        .font(.rafu(11, weight: .semibold))
                        .foregroundStyle(theme.palette.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 6),
                            count: CanvasAddPaletteNavigation.chipColumns),
                        alignment: .leading, spacing: 6
                    ) {
                        ForEach(chips) { entry in
                            chip(entry, isHighlighted: entry == current)
                        }
                    }
                }
            }
            if entries.isEmpty {
                Text("No matching card type")
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .rafuFrame(maxWidth: .infinity, minHeight: 64)
            }
        }
        .padding(10)
        .rafuFrame(width: 300, alignment: .topLeading)
        .onAppear { queryFocused = true }
        .task { await AgentAvailabilityStore.shared.refreshIfStale() }
        .onChange(of: query) { _, _ in highlighted = 0 }
        .onExitCommand { dismiss() }
    }

    static let tileSize = CGSize(width: 88, height: 64)
    /// The Agents section shows at most this many rows, then scrolls.
    static let visibleAgentRows = 6
    static let agentRowSpacing: CGFloat = 2

    private struct Counts {
        let tiles: Int
        let agents: Int
        let chips: Int
    }

    /// "Agents": one row per agent and account, in a list capped at
    /// `visibleAgentRows` rows that scrolls to the highlighted row at once.
    private func agentSection(
        _ agents: [CanvasAddPaletteEntry], current: CanvasAddPaletteEntry?
    ) -> some View {
        let shown = CGFloat(min(agents.count, Self.visibleAgentRows))
        let height =
            shown * CanvasAddPaletteAgentRow.height + max(shown - 1, 0) * Self.agentRowSpacing
        return VStack(alignment: .leading, spacing: 6) {
            Text("Agents")
                .font(.rafu(11, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: Self.agentRowSpacing) {
                        ForEach(agents) { entry in
                            if case .agent(let agent) = entry {
                                CanvasAddPaletteAgentRow(
                                    entry: agent, isHighlighted: entry == current,
                                    isHovered: hovered == entry.id,
                                    choose: { choose(entry) },
                                    hover: { hover(entry, inside: $0) }
                                )
                                .id(entry.id)
                            }
                        }
                    }
                }
                .scrollIndicators(agents.count > Self.visibleAgentRows ? .automatic : .never)
                .rafuFrame(height: height)
                .onChange(of: current?.id) { _, id in
                    // Immediate, never animated: a keyboard move.
                    if let id, current?.isAgent == true { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func searchField(_ entries: [CanvasAddPaletteEntry], counts: Counts) -> some View {
        RafuPopupSearchField(prompt: "Add a card", text: $query, hint: "↩", focus: $queryFocused)
            .onSubmit {
                if entries.indices.contains(highlighted) { choose(entries[highlighted]) }
            }
            .onKeyPress(.downArrow) {
                move(.down, counts)
            }
            .onKeyPress(.upArrow) {
                move(.up, counts)
            }
            // Left and Right move the highlight only while the field is
            // empty; once there is text they edit it as usual.
            .onKeyPress(.leftArrow) {
                guard query.isEmpty else { return .ignored }
                return move(.left, counts)
            }
            .onKeyPress(.rightArrow) {
                guard query.isEmpty else { return .ignored }
                return move(.right, counts)
            }
    }

    private func move(_ direction: CanvasAddPaletteNavigation.Direction, _ counts: Counts)
        -> KeyPress.Result
    {
        highlighted = CanvasAddPaletteNavigation.move(
            highlighted, direction, tileCount: counts.tiles, agentCount: counts.agents,
            chipCount: counts.chips)
        return .handled
    }

    /// A card-type tile: an 18 pt symbol over an 11 pt label. The
    /// highlighted tile (Return target) uses the selection fill and a strong
    /// hairline; hover uses the lighter hover fill.
    private func tile(_ entry: CanvasAddPaletteEntry, isHighlighted: Bool) -> some View {
        let title = title(of: entry)
        return Button {
            choose(entry)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol(of: entry))
                    .font(.rafu(18, weight: .regular))
                    .foregroundStyle(
                        isHighlighted ? theme.palette.textPrimary : theme.palette.textSecondary
                    )
                    .rafuFrame(height: 22)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.rafu(11, weight: .medium))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 4)
            .rafuFrame(width: Self.tileSize.width, height: Self.tileSize.height)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(fill(entry, isHighlighted: isHighlighted))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? theme.palette.borderStrong : Color.clear, lineWidth: 1)
            )
            .overlay(alignment: .topTrailing) {
                if let key = Self.key(of: entry) {
                    RafuKeyHint(CanvasBoardKeyMap.display(key)).padding(4)
                }
            }
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hover(entry, inside: $0) }
        .help(Self.helpText(of: entry, title: title))
        .accessibilityLabel(title)
        .accessibilityHint(
            Self.key(of: entry).map { "Shortcut \(CanvasBoardKeyMap.display($0))" } ?? ""
        )
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    /// The board letter of a tile: N, T, F, I, W, and S for Service Icon….
    static func key(of entry: CanvasAddPaletteEntry) -> Character? {
        switch entry {
        case .item(.kind(let kind)): kind.key
        case .item(.terminalShell), .agent: nil
        case .serviceIcon: CanvasBoardKeyMap.serviceIconKey
        }
    }

    /// "Add Note (N)", or "Open the icon library (S)".
    static func helpText(of entry: CanvasAddPaletteEntry, title: String) -> String {
        let text = entry == .serviceIcon ? "Open the icon library" : "Add \(title)"
        return CanvasBoardKeyMap.helpText(text, key: key(of: entry))
    }

    /// A shell chip: terminal glyph, shell name, and its ⌃⌥n shortcut for the
    /// first nine shells (`CanvasCommands.terminalShellShortcutItems`).
    private func chip(_ entry: CanvasAddPaletteEntry, isHighlighted: Bool) -> some View {
        let title = title(of: entry)
        return Button {
            choose(entry)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "apple.terminal")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .accessibilityHidden(true)
                Text(shellName(of: entry))
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
                if isDefaultShell(entry) {
                    // The marker is its own text, so a narrow chip never cuts
                    // the shell name in the middle to make room for it.
                    Text("default")
                        .font(.rafu(10))
                        .foregroundStyle(theme.palette.textMuted)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                if let hint = shortcutHint(of: entry) {
                    Text(hint)
                        .font(.rafu(10))
                        .foregroundStyle(theme.palette.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .rafuFrame(height: 26)
            .background(Capsule().fill(chipFill(entry, isHighlighted: isHighlighted)))
            .overlay(
                Capsule().strokeBorder(
                    isHighlighted ? theme.palette.borderStrong : Color.clear, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover(entry, inside: $0) }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .modifier(CanvasAddItemShellHint(entry: entry))
    }

    private func hover(_ entry: CanvasAddPaletteEntry, inside: Bool) {
        if inside {
            hovered = entry.id
        } else if hovered == entry.id {
            hovered = nil
        }
    }

    private func fill(_ entry: CanvasAddPaletteEntry, isHighlighted: Bool) -> Color {
        if isHighlighted { return theme.palette.selection }
        return hovered == entry.id ? theme.palette.hover : theme.palette.cardBackground
    }

    private func chipFill(_ entry: CanvasAddPaletteEntry, isHighlighted: Bool) -> Color {
        if isHighlighted { return theme.palette.selection }
        return hovered == entry.id ? theme.palette.hover : theme.palette.chipBackground
    }

    private func title(of entry: CanvasAddPaletteEntry) -> String {
        switch entry {
        case .item(let item): item.title(amongShells: shells)
        case .serviceIcon: CanvasAddPaletteEntry.serviceIconTitle
        case .agent(let agent): agent.title
        }
    }

    private func symbol(of entry: CanvasAddPaletteEntry) -> String {
        switch entry {
        case .item(let item): item.symbol
        case .serviceIcon: "square.grid.3x3"
        case .agent: "apple.terminal"
        }
    }

    private func shellName(of entry: CanvasAddPaletteEntry) -> String {
        guard case .item(.terminalShell(let shell)) = entry else { return title(of: entry) }
        return TerminalNaming.shellChipName(for: shell, among: shells)
    }

    private func isDefaultShell(_ entry: CanvasAddPaletteEntry) -> Bool {
        guard case .item(.terminalShell(let shell)) = entry else { return false }
        return shell.isDefault
    }

    /// "⌃⌥3" for the third shell in the catalog; nothing past the ninth.
    private func shortcutHint(of entry: CanvasAddPaletteEntry) -> String? {
        guard case .item(.terminalShell(let shell)) = entry,
            let position = shells.firstIndex(of: shell).map({ $0 + 1 }),
            CanvasNavigationShortcuts.shellShortcut(forPosition: position) != nil
        else { return nil }
        return "⌃⌥\(position)"
    }

    private func choose(_ entry: CanvasAddPaletteEntry) {
        // A row that cannot start (signed out) keeps the palette open.
        if case .agent(let agent) = entry, !agent.isEnabled { return }
        dismiss()
        switch entry {
        case .item(let item):
            item.perform(on: board, session: session, center: boardPoint)
        case .serviceIcon:
            CanvasDiagramPanels.showLibrary(board: board, session: session)
        case .agent(let agent):
            CanvasAgentProfiles.current.addAgentNode(
                agent, board: board, session: session, center: boardPoint)
        }
    }
}

/// A shell chip gets an accessibility hint explaining what makes it different
/// from the plain "Terminal" tile; every other entry is unchanged.
private struct CanvasAddItemShellHint: ViewModifier {
    let entry: CanvasAddPaletteEntry

    func body(content: Content) -> some View {
        if entry.isChip {
            content.accessibilityHint("Add a terminal that runs this shell")
        } else {
            content
        }
    }
}
