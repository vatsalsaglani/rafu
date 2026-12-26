import AppKit
import Foundation
import RafuCore
import SwiftUI

struct CommandPaletteView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(400) private var height
    @RafuRowHeight(.commandPalette) private var rowHeight
    @AppStorage("themeChoice") private var themeChoice: String = RafuThemeChoice.system.rawValue
    @Bindable var session: WorkspaceSession
    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var fileMatches: [WorkspaceFileMatch] = []
    @State private var symbolScan = SymbolScanState.idle
    @State private var workspaceSymbolMatches: [WorkspaceSymbolMatch] = []
    @FocusState private var searchFocused: Bool

    private static let maximumFileRows = 100
    /// Coalesces a fast typing burst into one index rank pass (file and
    /// workspace-symbol modes); the `.task(id:)` cancellation does the rest.
    private static let queryDebounce = Duration.milliseconds(110)

    private enum SymbolScanState: Equatable {
        case idle
        case scanning
        case unavailable(String)
        case ready([BufferSymbol])
    }

    /// Keys the file-mode query task off both the search term and the
    /// index-build generation: a build that completes while the palette is
    /// open (or was already open when it started) must re-run the query, or
    /// results stay empty forever until the next keystroke.
    private struct FileQueryKey: Equatable {
        let term: String
        let generation: Int
    }

    /// Keys the workspace-symbol query task off the search term, the symbol
    /// index generation, and whether `#` mode is active — the last so that
    /// switching INTO `#` mode with an already-typed term still fires the
    /// query, and switching out stops re-querying.
    private struct WorkspaceSymbolQueryKey: Equatable {
        let isActive: Bool
        let term: String
        let generation: Int
    }

    var body: some View {
        let parsed = PaletteQueryParser.parse(query)
        let rows = rows(for: parsed)
        VStack(spacing: 0) {
            paletteHeader(parsed: parsed)
            if let caption = fileIndexCaption(for: parsed) {
                Text(caption)
                    .font(.rafu(.caption2))
                    .foregroundStyle(theme.palette.textMuted)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            Divider().overlay(theme.palette.borderSubtle)
            if rows.isEmpty {
                emptyState(for: parsed)
            } else {
                resultsList(rows: rows)
            }
            paletteFooterHints
        }
        .rafuFrame(width: 580)
        .frame(height: min(height, 480))
        // The shared Rafu popup container (ADR 0033).
        .rafuPopupSurface(.floating)
        .onKeyPress(.downArrow) {
            moveSelection(1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(-1)
            return .handled
        }
        .background(CommandPaletteKeyMonitor(perform: runSecondarySelection))
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onChange(of: parsed.mode) { _, newMode in
            if newMode == .symbols { prepareSymbolsIfNeeded() }
        }
        .task(
            id: FileQueryKey(
                term: PaletteQueryParser.parse(query).term,
                generation: session.fileIndexGeneration
            )
        ) {
            await runFileQuery(term: PaletteQueryParser.parse(query).term)
        }
        .task(
            id: WorkspaceSymbolQueryKey(
                isActive: PaletteQueryParser.parse(query).mode == .workspaceSymbols,
                term: PaletteQueryParser.parse(query).term,
                generation: session.symbolIndexGeneration
            )
        ) {
            await runWorkspaceSymbolQuery(parsed: PaletteQueryParser.parse(query))
        }
        // The shared check: it runs only when the last result is missing
        // or older than 10 minutes, and the Agents pane reads the same one.
        .task { await AgentAvailabilityStore.shared.refreshIfStale() }
        // Reset on EVERY appearance, not once per view identity: the palette
        // sheet's content view is reused across open/close, so a `.task`
        // (which runs once per identity) left the previous session's typed
        // text in place — reopening showed stale results, and typing appended
        // to it. `.onAppear` fires on each presentation, so the field always
        // starts at its seed ("" for ⌘P file mode, ">" for ⌘⇧P, etc.).
        .onAppear {
            query = session.commandPaletteSeed
            selectedIndex = 0
            if PaletteQueryParser.parse(session.commandPaletteSeed).mode == .symbols {
                prepareSymbolsIfNeeded()
            }
            searchFocused = true
        }
    }

    private func paletteHeader(parsed: PaletteQueryParser.ParsedQuery) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: headerSymbolName(for: parsed.mode))
                    .rafuFrame(width: 18)
                    .foregroundStyle(theme.palette.textSecondary)
                TextField(
                    "Go to file… > commands, @ file symbols, # workspace symbols, : go to line",
                    text: $query
                )
                .textFieldStyle(.plain)
                .font(.rafu(15))
                .focused($searchFocused)
                .onSubmit {
                    // ⌘↩ belongs to `CommandPaletteKeyMonitor`. If it lets the
                    // key pass (no Ensemble, or a row without that action),
                    // the field editor may still submit; ⌘↩ never means Open.
                    guard NSApp.currentEvent?.modifierFlags.contains(.command) != true else {
                        return
                    }
                    runSelection()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                    .fill(theme.palette.fieldBackground)
            )
            RafuChip(text: "⌘P")
        }
        .padding(.horizontal, 16)
        .rafuFrame(height: 46)
    }

    private func headerSymbolName(for mode: PaletteQueryParser.Mode) -> String {
        switch mode {
        case .files: "doc.text.magnifyingglass"
        case .commands: "command"
        case .symbols: "at"
        case .workspaceSymbols: "number.square"
        case .gotoLine: "arrow.turn.down.right"
        }
    }

    private func emptyState(for parsed: PaletteQueryParser.ParsedQuery) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "questionmark.circle")
                .font(.rafu(22))
                .foregroundStyle(theme.palette.textMuted)
            Text(emptyStateMessage(for: parsed))
                .foregroundStyle(theme.palette.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyStateMessage(for parsed: PaletteQueryParser.ParsedQuery) -> String {
        switch parsed.mode {
        case .commands:
            return "No matching commands"
        case .files:
            switch session.fileIndexState {
            case .idle:
                return "Open a folder to search its files"
            case .building where fileMatches.isEmpty:
                return "Indexing files…"
            case .building, .ready:
                return "No matching files"
            }
        case .symbols:
            switch symbolScan {
            case .idle, .scanning:
                return "Scanning symbols…"
            case .unavailable(let message):
                return message
            case .ready(let symbols):
                return symbols.isEmpty ? "No symbols found in this file" : "No matching symbols"
            }
        case .workspaceSymbols:
            return Self.workspaceSymbolEmptyMessage(
                state: session.symbolIndexState,
                hasWorkspace: session.rootURL != nil,
                hasMatches: !workspaceSymbolMatches.isEmpty)
        case .gotoLine:
            guard session.selectedDocument != nil else { return "Open a file to go to a line" }
            return "Type a line number, e.g. :20"
        }
    }

    /// Empty-state text for `#` mode. The symbol index is built lazily on the
    /// first `#` query (memory D1), so an open workspace with an idle index
    /// reads "Indexing symbols…" too: the query task starts the build in the
    /// same frame, and "Open a folder" would flash for an open folder.
    static func workspaceSymbolEmptyMessage(
        state: WorkspaceSymbolIndex.State, hasWorkspace: Bool, hasMatches: Bool
    ) -> String {
        switch state {
        case .idle:
            return hasWorkspace ? "Indexing symbols…" : "Open a folder to search its symbols"
        case .building where !hasMatches:
            return "Indexing symbols…"
        case .building, .ready:
            return "No matching symbols"
        }
    }

    private func resultsList(rows: [PaletteRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        // Scroll target keyed to the row's STABLE id — the same
                        // identity `ForEach` diffs by. Using `.id(index)` here
                        // gave each view a second, positional identity that
                        // conflicted with the element id, so when the result
                        // set changed but kept a count, SwiftUI reused the old
                        // row views (stale/wrong titles). One identity only.
                        paletteRowView(row, isSelected: index == selectedIndex)
                            .id(row.id)
                            .onHover { hovering in
                                if hovering { selectedIndex = index }
                            }
                    }
                }
                .padding(6)
            }
            .onChange(of: selectedIndex) { _, newValue in
                guard rows.indices.contains(newValue) else { return }
                proxy.scrollTo(rows[newValue].id, anchor: nil)
            }
        }
    }

    /// A trailing capsule chip for a genuine keyboard-shortcut hint (e.g.
    /// "⌃`"); longer descriptive detail (paths, hunk headers, summaries)
    /// keeps reading as a plain secondary line under the title.
    private func isShortcutHint(_ detail: String) -> Bool {
        !detail.isEmpty && detail.allSatisfy { "⌘⌃⇧⌥⌫⏎`".contains($0) }
    }

    private func paletteRowView(_ row: PaletteRow, isSelected: Bool) -> some View {
        Button {
            row.action()
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let agent = row.agent {
                        AgentIconView(cli: agent, size: 16)
                    } else if let fileIcon = row.fileIcon {
                        FileIconView(icon: fileIcon, size: 16)
                    } else {
                        RafuGlyphImage(row.symbolName)
                            .font(.rafu(13))
                            .foregroundStyle(iconColor(for: row, isSelected: isSelected))
                    }
                }
                .rafuFrame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title)
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                    if let detail = row.detail, !isShortcutHint(detail) {
                        Text(detail).font(.rafu(.caption))
                            .foregroundStyle(theme.palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                if let shortcut = row.shortcut {
                    RafuChip(text: shortcut)
                        .accessibilityLabel("Shortcut \(shortcut)")
                } else if let detail = row.detail, isShortcutHint(detail) {
                    RafuChip(text: detail)
                }
                if isSelected {
                    Image(systemName: "return")
                        .font(.rafu(.caption))
                        .foregroundStyle(theme.palette.textMuted)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: rowHeight)
            .contentShape(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
            )
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                    .fill(isSelected ? theme.palette.selection : .clear)
            )
        }
        .buttonStyle(.plain)
        .disabled(!row.isEnabled)
        .accessibilityActions {
            if let secondaryAction = row.secondaryAction {
                Button("Add to Ensemble") { secondaryAction() }
            }
        }
    }

    private var paletteFooterHints: some View {
        HStack(spacing: 0) {
            Text(PaletteFooterHints.text(boardActive: session.selectedCanvasID != nil))
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textSecondary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 16)
        .rafuFrame(height: RafuMetrics.statusBarHeight)
        .background(theme.palette.cardBackground)
        .overlay(alignment: .top) { Divider().overlay(theme.palette.borderSubtle) }
        .accessibilityHidden(true)
    }

    private func iconColor(for row: PaletteRow, isSelected: Bool) -> Color {
        if let tint = row.iconTint { return theme.palette.color(for: tint) }
        return isSelected ? theme.palette.textPrimary : theme.palette.textSecondary
    }

    /// The rows for the query as it stands RIGHT NOW.
    ///
    /// Keyboard handlers must never close over the `rows` array `body`
    /// computed: that copy is fixed at body-evaluation time, while
    /// `selectedIndex` (being `@State`) always reads live. When the two
    /// disagree — the file-index query is asynchronous, so the row set is
    /// replaced under a stable selection — Return ran
    /// `staleRows[currentIndex]` and opened a file that was not even in the
    /// visible results, while the highlight (drawn from the current rows)
    /// looked correct. Clicking a row never had the bug because the button
    /// invokes the row it renders. Recomputing here keeps the index and the
    /// list from the same snapshot.
    private var currentRows: [PaletteRow] {
        rows(for: PaletteQueryParser.parse(query))
    }

    private func moveSelection(_ delta: Int) {
        selectedIndex = PaletteSelection.moved(
            from: selectedIndex, by: delta, count: currentRows.count)
    }

    private func runSelection() {
        let rows = currentRows
        guard rows.indices.contains(selectedIndex) else { return }
        rows[selectedIndex].action()
    }

    /// ⌘↩ on the selected row. False when the row has no secondary action, so
    /// the key monitor lets the key pass.
    private func runSecondarySelection() -> Bool {
        let rows = currentRows
        guard rows.indices.contains(selectedIndex),
            let secondaryAction = rows[selectedIndex].secondaryAction
        else { return false }
        secondaryAction()
        return true
    }

    // MARK: - Rows per mode

    private func rows(for parsed: PaletteQueryParser.ParsedQuery) -> [PaletteRow] {
        switch parsed.mode {
        case .files: fileRows(matching: parsed.term)
        case .commands: commandRows(matching: parsed.term)
        case .symbols: symbolRows(matching: parsed.term)
        case .workspaceSymbols: workspaceSymbolRows(matching: parsed.term)
        case .gotoLine: gotoRows(matching: parsed.term)
        }
    }

    /// The go-to-line row for a valid ":<line>" query (issue #14's ⌃G),
    /// while a document is open to jump within. Empty otherwise, matching
    /// every other mode's "no query yet" empty state.
    private func gotoRows(matching term: String) -> [PaletteRow] {
        guard let document = session.selectedDocument, let line = GotoLineQuery.parse(term) else {
            return []
        }
        return [
            PaletteRow(
                id: "goto:\(line)",
                symbolName: "arrow.turn.down.right",
                iconTint: nil,
                title: "Go to Line \(line)",
                detail: document.displayName
            ) {
                dismiss()
                session.goToLine(line)
            }
        ]
    }

    /// `fileMatches` is already ranked and top-N limited by the background
    /// index query (`runFileQuery`); this only turns the paths it found into
    /// rows. In a multi-folder workspace the detail names the folder.
    private func fileRows(matching term: String) -> [PaletteRow] {
        // ⌘↩ "Add to Ensemble" exists only while an Ensemble is the focused
        // tab behind the palette.
        let boardActive = session.selectedCanvasID != nil
        return fileMatches.map { match in
            let name = (match.relativePath as NSString).lastPathComponent
            let icon = FileIconProvider.fileIcon(named: name)
            var row = PaletteRow(
                id: "file:\(match.id)",
                symbolName: .system(icon.symbol),
                iconTint: icon.tint,
                fileIcon: icon,
                title: name,
                detail: match.displayPath == name ? nil : match.displayPath
            ) {
                dismiss()
                session.openFile(match)
            }
            if boardActive {
                row.secondaryAction = {
                    dismiss()
                    session.addFileToSelectedCanvas(match)
                }
            }
            return row
        }
    }

    /// Queries the background file-name index off-main; superseded by the
    /// next keystroke or index rebuild via `.task(id:)` cancellation.
    /// `ensureFileIndexReady()` transparently rebuilds an index a
    /// memory-pressure shed emptied — a no-op the rest of the time.
    private func runFileQuery(term: String) async {
        session.ensureFileIndexReady()
        // Debounce keystrokes: each keypress cancels the prior `.task(id:)`,
        // so a short sleep here coalesces a fast typing burst into one rank
        // pass over the (possibly large) path list instead of one per key.
        // An empty term (initial open) skips the wait for instant results.
        if !term.isEmpty {
            try? await Task.sleep(for: Self.queryDebounce)
            if Task.isCancelled { return }
        }
        do {
            let results = try await session.queryWorkspaceFiles(
                term: term, limit: Self.maximumFileRows)
            fileMatches = results
        } catch is CancellationError {
        } catch {
            fileMatches = []
        }
    }

    private func fileIndexCaption(for parsed: PaletteQueryParser.ParsedQuery) -> String? {
        switch parsed.mode {
        case .files:
            guard case .ready(_, true) = session.fileIndexState else { return nil }
            return
                "Showing top \(Self.maximumFileRows) matches — file index truncated at "
                + "\(WorkspaceFileNameIndex.maximumEntries) files"
        case .workspaceSymbols:
            guard case .ready(_, true) = session.symbolIndexState else { return nil }
            return
                "Showing top \(Self.maximumFileRows) matches — symbol index truncated at "
                + "\(WorkspaceSymbolIndex.maximumSymbols) symbols"
        case .commands, .symbols, .gotoLine:
            return nil
        }
    }

    /// `workspaceSymbolMatches` is already ranked and top-N limited by the
    /// background index query (`runWorkspaceSymbolQuery`); this only turns the
    /// matches into rows. Selection jumps directly to the declaration (no peek
    /// UI this increment — that is 10b).
    private func workspaceSymbolRows(matching term: String) -> [PaletteRow] {
        workspaceSymbolMatches.map { match in
            PaletteRow(
                id: "wsymbol:\(match.relativePath):\(match.range.location):\(match.name)",
                symbolName: .system(Self.symbolIcon(for: match.kind)),
                iconTint: nil,
                title: match.name,
                detail: "\(match.relativePath) · \(match.kind)"
            ) {
                dismiss()
                session.openWorkspaceSymbol(relativePath: match.relativePath, range: match.range)
            }
        }
    }

    /// Queries the background workspace-symbol index off-main; superseded by
    /// the next keystroke or index rebuild via `.task(id:)` cancellation. Only
    /// runs while `#` mode is active. `ensureSymbolIndexReady()` builds the
    /// index on the first `#` query (memory D1) and rebuilds one a
    /// memory-pressure shed emptied; the generation bump at the end of the
    /// build re-runs this query with results.
    private func runWorkspaceSymbolQuery(parsed: PaletteQueryParser.ParsedQuery) async {
        guard parsed.mode == .workspaceSymbols else { return }
        session.ensureSymbolIndexReady()
        if !parsed.term.isEmpty {
            try? await Task.sleep(for: Self.queryDebounce)
            if Task.isCancelled { return }
        }
        do {
            workspaceSymbolMatches = try await session.queryWorkspaceSymbols(
                term: parsed.term, limit: Self.maximumFileRows)
        } catch is CancellationError {
        } catch {
            workspaceSymbolMatches = []
        }
    }

    private static func symbolIcon(for kind: String) -> String {
        switch kind {
        case "function", "method": "function"
        case "class", "interface": "cube"
        case "property": "circle"
        case "constant": "number"
        case "module": "shippingbox"
        default: "curlybraces"
        }
    }

    private func commandRows(matching term: String) -> [PaletteRow] {
        let commands = makeCommands()
        let indices = CommandPaletteMatcher.rank(
            query: term,
            candidates: commands.map(\.searchText)
        )
        return indices.map { index in
            let command = commands[index]
            return PaletteRow(
                id: command.id ?? "command:\(command.title)",
                symbolName: command.symbolName,
                iconTint: nil,
                agent: command.agent,
                title: command.title,
                detail: command.detail,
                shortcut: command.shortcut,
                isEnabled: command.isEnabled,
                action: command.action
            )
        }
    }

    private func symbolRows(matching term: String) -> [PaletteRow] {
        guard case .ready(let symbols) = symbolScan,
            let document = session.selectedDocument
        else { return [] }
        let indices = CommandPaletteMatcher.rank(
            query: term,
            candidates: symbols.map(\.name)
        )
        return indices.map { index in
            let symbol = symbols[index]
            return PaletteRow(
                id: "symbol:\(symbol.range.location):\(symbol.name)",
                symbolName: .system(symbol.kind.symbolName),
                iconTint: nil,
                title: symbol.name,
                detail: symbol.detail
            ) {
                dismiss()
                session.findState(for: document).select(symbol.range)
            }
        }
    }

    // MARK: - Symbol scanning

    private func prepareSymbolsIfNeeded() {
        guard case .idle = symbolScan else { return }
        guard let document = session.selectedDocument else {
            symbolScan = .unavailable("Open a file to browse its symbols")
            return
        }
        guard let provider = document.textSnapshotProvider else {
            symbolScan = .unavailable("Symbols are unavailable for this view")
            return
        }
        guard !document.suppressesSyntax else {
            symbolScan = .unavailable("Symbols are off for this large file")
            return
        }
        let text = provider()
        let fileExtension = document.url.pathExtension.lowercased()
        symbolScan = .scanning
        Task {
            symbolScan = .ready(await Self.scanSymbols(text: text, fileExtension: fileExtension))
        }
    }

    /// Grammar-backed extraction (increment 9) wins when the file maps to a
    /// packaged grammar with a vendored `tags.scm` and one-shot parsing
    /// succeeds; `nil` from `scanUsingGrammar` (no grammar, no `tags.scm`,
    /// parser rejection) falls back to the regex `BufferSymbolScanner` —
    /// e.g. any language without a packaged grammar. Markdown is routed to
    /// the regex path unconditionally (symbol-coverage lane increment C):
    /// its `tags.scm` captures headings as a flat `section` kind for the
    /// workspace symbol index, while `@`-mode display wants the regex
    /// scanner's `.heading(level:)` so palette rows keep showing H1–H6.
    @concurrent
    private static func scanSymbols(text: String, fileExtension: String) async -> [BufferSymbol] {
        if let grammarID = GrammarLanguageID.languageID(forExtension: fileExtension, fileName: ""),
            grammarID != .markdown,
            let symbols = await BufferSymbolScanner.scanUsingGrammar(
                text: text, grammarID: grammarID)
        {
            return symbols
        }
        return BufferSymbolScanner.scan(text: text, fileExtension: fileExtension)
    }

    // MARK: - Commands

    private func makeCommands() -> [PaletteCommand] {
        var commands: [PaletteCommand] = [
            .init(
                title: "New Ensemble…", symbolName: CanvasBoardState.ensembleSymbol,
                keywords: ["board", "spatial"]
            ) {
                dismiss()
                session.requestNewCanvas()
            },
            .init(
                title: "Open Ensemble…", symbolName: CanvasBoardState.ensembleSymbol,
                keywords: ["board", "saved"]
            ) {
                dismiss()
                session.requestCanvasLibrary()
            },
            .init(
                title: "Ensemble: Zoom to Fit", symbolName: "arrow.up.left.and.arrow.down.right",
                keywords: ["board", "zoom"]
            ) {
                dismiss()
                session.selectedCanvas?.fitAll()
            },
            .init(
                title: "Ensemble: Find…", symbolName: "magnifyingglass",
                keywords: ["search", "card", "terminal", "claude", "codex", "link", "board"]
            ) {
                dismiss()
                session.selectedCanvas?.isFindPresented = true
            },
            .init(
                title: "Ensemble: Tidy Up", symbolName: "square.grid.2x2",
                keywords: ["board", "layout"]
            ) {
                dismiss()
                if let board = session.selectedCanvas {
                    session.performCanvasEdit(board) { try board.arrange() }
                }
            },
            .init(
                title: "Ensemble: Return to Board", symbolName: "arrow.uturn.backward",
                keywords: ["focus", "board"]
            ) {
                dismiss()
                session.selectedCanvas?.leaveContent()
            },
            .init(
                title: "Open Folder…", symbolName: "folder.badge.plus", keywords: ["workspace"],
                shortcut: "⌘O"
            ) {
                dismiss()
                session.requestOpenFolder()
            },
            .init(
                title: "New Workspace Window", symbolName: "macwindow.badge.plus",
                keywords: ["window"], shortcut: "⌘⇧N"
            ) {
                dismiss()
                openWindow(id: "workspace")
            },
            .init(
                title: "Search Workspace", symbolName: "magnifyingglass",
                keywords: ["find", "replace"], shortcut: "⌘⇧F"
            ) {
                dismiss()
                session.showNavigator(.search)
            },
            .init(
                title: "Find in File", symbolName: "doc.text.magnifyingglass",
                keywords: ["find", "replace"], shortcut: "⌘F"
            ) {
                dismiss()
                session.showDocumentFind()
            },
            .init(
                title: "Show Source Control", symbolName: "arrow.triangle.branch",
                keywords: ["git", "changes"], shortcut: "⌘⇧G"
            ) {
                dismiss()
                session.showNavigator(.sourceControl)
            },
            .init(
                title: "Show Ensembles", symbolName: WorkspaceNavigatorMode.ensemble.glyph,
                keywords: ["board", "nodes", "panel"], shortcut: "⌘⇧E",
                isEnabled: session.rootURL != nil
            ) {
                guard session.rootURL != nil else { return }
                dismiss()
                session.showEnsembles()
            },
            .init(
                title: "Show Agents", symbolName: WorkspaceNavigatorMode.agents.glyph,
                keywords: [
                    "agent", "claude", "codex", "antigravity", "profile", "setup", "connect",
                ],
                shortcut: WorkspaceNavigatorMode.agents.shortcutLabel
            ) {
                dismiss()
                session.showNavigator(.agents)
            },
            .init(
                title: "Show Agent History", symbolName: "clock.arrow.circlepath",
                keywords: ["claude", "codex", "chat", "sessions", "transcripts"],
                shortcut: "⌘⇧H"
            ) {
                dismiss()
                session.showAgentHistory()
            },
            .init(
                title: "Search Agent History…", symbolName: "clock.arrow.circlepath",
                keywords: ["claude", "codex", "chat", "find", "transcripts"]
            ) {
                dismiss()
                session.showAgentHistory(focusSearch: true)
            },
            .init(
                title: "Toggle Sidebar", symbolName: "sidebar.left",
                keywords: ["close", "hide", "panel", "files"], shortcut: "⌘B"
            ) {
                dismiss()
                session.toggleSidebar()
            },
            .init(
                title: WorkbenchLayoutPreferences.sidebarEdge().moveCommandTitle,
                symbolName: "sidebar.right",
                keywords: ["left", "right", "swap", "edge", "side", "rail", "panel"],
                shortcut: WorkbenchLayoutShortcuts.moveSidebarLabel
            ) {
                dismiss()
                WorkbenchLayoutPreferences.toggleSidebarEdge()
            },
            .init(
                title: WorkbenchLayoutShortcuts.zenCommandTitle(isOn: session.isZenMode),
                symbolName: "rectangle.center.inset.filled",
                keywords: ["focus", "distraction", "hide", "sidebar", "rail", "full"],
                shortcut: WorkbenchLayoutShortcuts.zenModeLabel,
                isEnabled: session.descriptor != nil || session.isZenMode
            ) {
                dismiss()
                session.toggleZenMode()
            },
            .init(title: "New File", symbolName: "doc.badge.plus", keywords: ["create"]) {
                dismiss()
                session.requestFileCreation(isDirectory: false)
            },
            .init(title: "New Folder", symbolName: "folder.badge.plus", keywords: ["create"]) {
                dismiss()
                session.requestFileCreation(isDirectory: true)
            },
            .init(
                title: "Toggle Terminal", detail: "⌃`",
                symbolName: "terminal", keywords: ["shell", "console", "panel"]
            ) {
                dismiss()
                session.toggleTerminal()
            },
            .init(
                title: "New Terminal Tab", detail: "⌃⇧`",
                symbolName: "plus.rectangle.on.rectangle",
                keywords: ["shell", "console", "terminal", "tab"]
            ) {
                dismiss()
                session.newTerminalTab()
            },
            .init(
                title: "Show Terminals", symbolName: "terminal",
                keywords: ["shell", "sessions", "manager", "panel"]
            ) {
                dismiss()
                session.showNavigator(.terminals)
            },
            .init(
                title: "Install rafu CLI", detail: "Installs to ~/.local/bin",
                symbolName: "terminal", keywords: ["command line"]
            ) {
                dismiss()
                session.installCLI()
            },
            .init(
                id: NavigationCommandID.showResources,
                title: "Show Resources", symbolName: "memorychip",
                keywords: ["memory", "process", "resources"]
            ) {
                dismiss()
                session.showResources()
            },
        ]

        let terminalGroupID = session.selectedTerminalGroupID
        func availability(_ action: WorkspaceSession.TerminalGroupPresentationAction)
            -> WorkspaceSession.TerminalGroupPresentationAvailability
        { session.terminalGroupPresentationAvailability(action) }
        let contextualAction: WorkspaceSession.TerminalGroupPresentationAction =
            terminalGroupID == nil ? .newGroup : .splitRight
        commands += [
            .init(
                id: "terminal-group.toggle", title: "Toggle Terminal Group",
                detail: availability(.toggle).reason ?? "⌃`", symbolName: "terminal",
                keywords: ["terminal", "group", "toggle"],
                isEnabled: availability(.toggle).isEnabled
            ) {
                guard availability(.toggle).isEnabled else { return }
                dismiss()
                session.toggleTerminal()
            },
            .init(
                id: "terminal-group.focus-left", title: "Focus Terminal Pane Left",
                detail: availability(.focus(.left)).reason ?? "⌃⌘←", symbolName: "arrow.left",
                keywords: ["terminal", "pane", "focus", "left"],
                isEnabled: availability(.focus(.left)).isEnabled
            ) {
                guard availability(.focus(.left)).isEnabled else { return }
                dismiss()
                session.focusTerminalPane(.left)
            },
            .init(
                id: "terminal-group.focus-right", title: "Focus Terminal Pane Right",
                detail: availability(.focus(.right)).reason ?? "⌃⌘→", symbolName: "arrow.right",
                keywords: ["terminal", "pane", "focus", "right"],
                isEnabled: availability(.focus(.right)).isEnabled
            ) {
                guard availability(.focus(.right)).isEnabled else { return }
                dismiss()
                session.focusTerminalPane(.right)
            },
            .init(
                id: "terminal-group.focus-up", title: "Focus Terminal Pane Up",
                detail: availability(.focus(.up)).reason ?? "⌃⌘↑", symbolName: "arrow.up",
                keywords: ["terminal", "pane", "focus", "up"],
                isEnabled: availability(.focus(.up)).isEnabled
            ) {
                guard availability(.focus(.up)).isEnabled else { return }
                dismiss()
                session.focusTerminalPane(.up)
            },
            .init(
                id: "terminal-group.focus-down", title: "Focus Terminal Pane Down",
                detail: availability(.focus(.down)).reason ?? "⌃⌘↓", symbolName: "arrow.down",
                keywords: ["terminal", "pane", "focus", "down"],
                isEnabled: availability(.focus(.down)).isEnabled
            ) {
                guard availability(.focus(.down)).isEnabled else { return }
                dismiss()
                session.focusTerminalPane(.down)
            },
            .init(
                id: "terminal-group.contextual-new",
                title: terminalGroupID == nil ? "New Terminal Group" : "Split Terminal Right",
                detail: availability(contextualAction).reason ?? "⌘T", symbolName: "terminal",
                keywords: ["terminal", "group", "split"],
                isEnabled: availability(contextualAction).isEnabled
            ) {
                guard availability(contextualAction).isEnabled else { return }
                dismiss()
                if terminalGroupID == nil {
                    session.newTerminalGroup()
                } else {
                    session.splitFocusedTerminalPane(.right)
                }
            },
            .init(
                id: "terminal-group.new", title: "New Terminal Group",
                detail: availability(.newGroup).reason ?? "⌃⇧`",
                symbolName: "plus.rectangle.on.rectangle", keywords: ["terminal", "group", "new"],
                isEnabled: availability(.newGroup).isEnabled
            ) {
                guard availability(.newGroup).isEnabled else { return }
                dismiss()
                session.newTerminalGroup()
            },
            .init(
                id: "terminal-group.split-down", title: "Split Terminal Down",
                detail: availability(.splitDown).reason ?? "⌘⇧T",
                symbolName: "rectangle.split.2x1", keywords: ["terminal", "group", "split"],
                isEnabled: availability(.splitDown).isEnabled
            ) {
                guard availability(.splitDown).isEnabled else { return }
                dismiss()
                session.splitFocusedTerminalPane(.down)
            },
            .init(
                id: "terminal-group.rename", title: "Rename Terminal Group…",
                detail: availability(.rename).reason,
                symbolName: "pencil", keywords: ["terminal", "group", "rename"],
                isEnabled: availability(.rename).isEnabled
            ) {
                guard let terminalGroupID, availability(.rename).isEnabled else { return }
                dismiss()
                session.requestTerminalGroupRename(terminalGroupID)
            },
            .init(
                id: "terminal-group.save", title: "Save Terminal Group",
                detail: availability(.save).reason ?? "⌘S",
                symbolName: "square.and.arrow.down", keywords: ["terminal", "group", "save"],
                isEnabled: availability(.save).isEnabled
            ) {
                guard let terminalGroupID, availability(.save).isEnabled else { return }
                dismiss()
                session.requestTerminalGroupSave(terminalGroupID)
            },
            .init(
                id: "terminal-group.save-as", title: "Save Terminal Group As…",
                detail: availability(.saveAs).reason ?? "⌘⇧S",
                symbolName: "square.and.pencil", keywords: ["terminal", "group", "save", "layout"],
                isEnabled: availability(.saveAs).isEnabled
            ) {
                guard let terminalGroupID, availability(.saveAs).isEnabled else { return }
                dismiss()
                session.requestTerminalGroupSaveAs(terminalGroupID)
            },
            .init(
                id: "terminal-group.starting-folder", title: "Set Pane Starting Folder…",
                detail: availability(.setFolder).reason,
                symbolName: "folder", keywords: ["terminal", "pane", "folder", "directory"],
                isEnabled: availability(.setFolder).isEnabled
            ) {
                guard let paneID = session.focusedTerminalPaneID, availability(.setFolder).isEnabled
                else { return }
                dismiss()
                session.requestTerminalPaneStartingFolder(paneID)
            },
            .init(
                id: "terminal-group.start-pane", title: "Start Terminal Pane",
                detail: availability(.startPane).reason,
                symbolName: "play.fill", keywords: ["terminal", "pane", "start"],
                isEnabled: availability(.startPane).isEnabled
            ) {
                guard let paneID = session.focusedTerminalPaneID, availability(.startPane).isEnabled
                else { return }
                dismiss()
                session.startTerminalPane(paneID)
            },
            .init(
                id: "terminal-group.start-all", title: "Start All Panes",
                detail: availability(.startAll).reason,
                symbolName: "play.circle", keywords: ["terminal", "pane", "start", "all"],
                isEnabled: availability(.startAll).isEnabled
            ) {
                guard let terminalGroupID, availability(.startAll).isEnabled else { return }
                dismiss()
                session.startAllRestartableTerminalPanes(in: terminalGroupID)
            },
            .init(
                id: "terminal-group.close-pane", title: "Close Terminal Pane",
                detail: availability(.closePane).reason,
                symbolName: "xmark", keywords: ["terminal", "pane", "close"],
                isEnabled: availability(.closePane).isEnabled
            ) {
                guard let paneID = session.focusedTerminalPaneID, availability(.closePane).isEnabled
                else { return }
                dismiss()
                session.closeTerminalPane(paneID)
            },
            .init(
                id: "terminal-group.hide", title: "Hide Terminal Group",
                detail: availability(.hide).reason,
                symbolName: "eye.slash", keywords: ["terminal", "group", "hide"],
                isEnabled: availability(.hide).isEnabled
            ) {
                guard let terminalGroupID, availability(.hide).isEnabled else { return }
                dismiss()
                session.hideTerminalGroup(terminalGroupID)
            },
            .init(
                id: "terminal-group.close", title: "Close Terminal Group",
                detail: availability(.closeGroup).reason,
                symbolName: "xmark.rectangle", keywords: ["terminal", "group", "close"],
                isEnabled: availability(.closeGroup).isEnabled
            ) {
                guard let terminalGroupID, availability(.closeGroup).isEnabled else { return }
                dismiss()
                session.requestTerminalGroupClose(terminalGroupID)
            },
        ]

        // Agent handoff: only while an Agent Session tab is on screen.
        if session.rootURL != nil, session.agentHistory.visibleSession != nil {
            for target in AgentHistoryProvider.handoffTargets {
                commands.append(
                    .init(
                        id: "agent-handoff.\(target.rawValue)",
                        title: "Continue Session in \(target.displayName)…",
                        symbolName: "arrow.turn.up.right",
                        keywords: [
                            "handoff", "continue", "switch", "agent", "claude", "codex",
                            "antigravity", "agy",
                        ]
                    ) {
                        dismiss()
                        session.presentVisibleAgentSessionHandoff(target: target)
                    }
                )
            }
        }

        if session.rootURL != nil {
            commands.append(
                .init(
                    id: "terminal.new-agent",
                    title: "New Agent Terminal…",
                    symbolName: AgentSymbols.agentTerminal,
                    keywords: ["agent", "terminal", "claude", "codex", "antigravity", "agy"],
                    shortcut: "⌘⇧A"
                ) {
                    dismiss()
                    session.presentAgentTerminalSheet()
                }
            )
        }

        let agentTerminalOptions =
            session.rootURL == nil ? [] : (AgentAvailabilityStore.shared.options ?? [])
        for option in agentTerminalOptions where option.isReady {
            commands.append(
                .init(
                    id: "terminal.agent.\(option.id.rawValue)",
                    title: "Agent Terminal: \(option.displayName)",
                    detail: option.launchVerificationNote,
                    symbolName: "terminal",
                    keywords: ["agent", "terminal", option.displayName],
                    agent: option.id
                ) {
                    dismiss()
                    launchAgentTerminal(option)
                }
            )
            commands.append(contentsOf: agentProfileTerminalCommands(option))
        }

        // "Connect <Agent> to Rafu…" while an installed agent has an open
        // setup need (cached state, no file read): the same combined Connect
        // as the Agents pane, with its review.
        let installedAgents = (AgentAvailabilityStore.shared.options ?? [])
            .filter { $0.installedExecutableURL != nil }.map(\.id)
        for cli in AgentIntegrationStatusStore.shared.openNeeds(installed: installedAgents) {
            commands.append(
                .init(
                    id: "agent-setup.connect.\(cli.rawValue)",
                    title: "Connect \(cli.displayName) to Rafu…",
                    symbolName: "circle.dashed",
                    keywords: ["agent", "setup", "connect", "hooks", "skills", cli.displayName],
                    agent: cli
                ) {
                    dismiss()
                    AgentConnectNoticeStore.shared.requestConnect(cli, session: session)
                }
            )
        }

        // Agents and their profiles live in the Agents pane; these show it.
        commands.append(contentsOf: [
            .init(
                id: "agent-profile.new", title: "New Agent Profile…",
                symbolName: "person.crop.circle.badge.plus",
                keywords: ["profile", "account", "claude", "codex", "new", "add"]
            ) {
                dismiss()
                showAgents()
                AgentProfilesModel.shared.pendingCreateRequest = true
            },
            .init(
                id: "agent-profile.check-all", title: "Check Agent Profiles",
                symbolName: "checkmark.circle",
                keywords: ["profile", "account", "claude", "codex", "check", "status", "sign in"]
            ) {
                dismiss()
                AgentProfilesModel.shared.checkAll()
                showAgents()
            },
            .init(
                id: "agent-profile.manage", title: "Manage Agent Profiles…",
                symbolName: "person.crop.circle",
                keywords: ["profile", "account", "claude", "codex", "settings", "manage"]
            ) {
                dismiss()
                showAgents()
            },
        ])

        if let openDiff = session.gitOpenDiff,
            !session.isGitBusy,
            !session.isGitHunkActionBusy,
            session.gitSnapshot?.changes.first(where: { $0.path == openDiff.diff.path })?.kind
                == .modified
        {
            let action: (verb: String, symbol: String, perform: (GitDiffHunk) async -> Void)? =
                switch openDiff.scope {
                case .workingTree:
                    ("Stage", "plus.circle", { await session.stageHunk($0) })
                case .staged:
                    ("Unstage", "minus.circle", { await session.unstageHunk($0) })
                case .commit, .between:
                    nil
                }
            if let action {
                for (offset, hunk) in openDiff.diff.hunks.enumerated() {
                    let title =
                        openDiff.diff.hunks.count == 1
                        ? "\(action.verb) Hunk"
                        : "\(action.verb) Hunk \(offset + 1)"
                    commands.append(
                        .init(
                            id: "git.\(action.verb.lowercased())-hunk.\(hunk.id)",
                            title: title,
                            detail: hunk.header,
                            symbolName: .system(action.symbol),
                            keywords: ["git", "index", "patch"]
                        ) {
                            dismiss()
                            Task { await action.perform(hunk) }
                        }
                    )
                }
            }
        }

        if session.gitSnapshot?.changes.contains(where: { $0.kind != .untracked }) == true,
            !session.isGitBusy,
            !session.isGitHunkActionBusy
        {
            commands.append(
                .init(
                    id: "git.stash-changes",
                    title: "Stash Changes",
                    detail: "Tracked files; Source Control has message and untracked options",
                    symbolName: "archivebox",
                    keywords: ["git", "save", "worktree"]
                ) {
                    dismiss()
                    Task { await session.stashChanges(message: "", includeUntracked: false) }
                }
            )
        }

        if let document = session.selectedDocument,
            !document.isDirty,
            session.gitSnapshot != nil,
            !session.isGitBusy
        {
            commands.append(
                .init(
                    id: "git.blame-file",
                    title: "Blame File",
                    detail: "Read-only line attribution",
                    symbolName: "person.text.rectangle",
                    keywords: ["git", "author", "history", "ownership"]
                ) {
                    dismiss()
                    Task { await session.openBlameForSelectedFile() }
                }
            )
        }

        commands.append(
            .init(
                id: "git.toggle-inline-blame",
                title: "Toggle Inline Blame",
                detail: session.isInlineBlameEnabled ? "On" : "Off",
                symbolName: "text.append",
                keywords: ["git", "blame", "annotation", "ghost", "author"]
            ) {
                dismiss()
                session.toggleInlineBlame()
            }
        )

        commands.append(
            .init(
                id: "git.toggle-file-blame",
                title: "Toggle File Blame",
                detail: session.isFileBlameAnnotationsEnabled
                    ? "On — every line" : "Off",
                symbolName: "person.text.rectangle",
                keywords: ["git", "blame", "annotation", "author", "every line", "committed"]
            ) {
                dismiss()
                session.toggleFileBlameAnnotations()
            }
        )

        commands.append(
            .init(
                id: "usage.toggle-terminal-title-rings",
                title: "Usage: Show Rings in Terminal Title Bars",
                detail: TerminalTitleRingsPreference.isOn() ? "On" : "Off",
                symbolName: "chart.pie",
                keywords: ["usage", "rings", "terminal", "title", "header", "limit", "tokens"]
            ) {
                dismiss()
                UserDefaults.standard.set(
                    !TerminalTitleRingsPreference.isOn(), forKey: TerminalTitleRingsPreference.key)
            }
        )

        // AI tab-completion is feature-flagged off until it is ready; hide
        // its palette entry so it cannot be toggled from anywhere.
        if WorkspaceSession.isAICompletionFeatureAvailable {
            commands.append(
                .init(
                    id: "ai.toggle-completion",
                    title: "Toggle AI Completion",
                    detail: session.isAICompletionEnabled
                        ? "On — Tab accepts suggestions" : "Off",
                    symbolName: "sparkles",
                    keywords: ["ai", "complete", "autocomplete", "suggest", "tab", "copilot"]
                ) {
                    dismiss()
                    session.toggleAICompletion()
                }
            )
        }

        if session.selectedDocument != nil, session.gitSnapshot != nil {
            commands.append(
                .init(
                    id: "git.peek-change-at-line",
                    title: "Peek Change at Line",
                    detail: "Stage or view the hunk at the caret",
                    symbolName: "text.line.first.and.arrowtriangle.forward",
                    keywords: ["git", "hunk", "diff", "peek", "stage"]
                ) {
                    dismiss()
                    session.peekChangeAtCaret()
                }
            )
        }

        if session.canPublishToGitHub {
            commands.append(
                .init(
                    id: "github.publish",
                    title: "Publish to GitHub…",
                    detail: "Creates an origin remote and pushes",
                    symbolName: "arrow.up.doc.on.clipboard",
                    keywords: ["github", "gh", "remote", "publish", "push"]
                ) {
                    dismiss()
                    session.isGitHubPublishPresented = true
                }
            )
        }

        if session.rootURL != nil {
            commands.append(
                .init(
                    id: "ignore.suggest-gitignore",
                    title: "Suggest .gitignore…",
                    detail: "AI-proposed ignore patterns from the file tree",
                    symbolName: "eye.slash",
                    keywords: ["gitignore", "ignore", "ai"]
                ) {
                    dismiss()
                    session.startIgnoreSuggestion(kind: .gitignore)
                }
            )
            commands.append(
                .init(
                    id: "ignore.suggest-dockerignore",
                    title: "Suggest .dockerignore…",
                    detail: "AI-proposed ignore patterns from the file tree",
                    symbolName: "eye.slash",
                    keywords: ["dockerignore", "docker", "ignore", "ai"]
                ) {
                    dismiss()
                    session.startIgnoreSuggestion(kind: .dockerignore)
                }
            )
        }

        for choice in RafuThemeChoice.allCases {
            commands.append(
                .init(
                    title: "Theme: \(choice.title)",
                    detail: themeChoice == choice.rawValue ? "Active" : nil,
                    symbolName: "paintpalette",
                    keywords: ["theme", "appearance", "color"]
                ) {
                    themeChoice = choice.rawValue
                    dismiss()
                }
            )
        }
        if let board = session.selectedCanvas {
            // One row per ready agent and account: "Ensemble: Add Claude Code
            // · personal-test", "Ensemble: Add Antigravity". A signed-out
            // account shows, disabled.
            for entry in CanvasAgentStartCatalog.live() {
                commands.append(
                    .init(
                        id: "ensemble.add.\(entry.id)",
                        title: "Ensemble: Add \(entry.title)",
                        detail: entry.disabledReason,
                        symbolName: "terminal",
                        keywords: ["agent", "profile", "card", entry.agentName],
                        isEnabled: entry.isEnabled,
                        agent: entry.cli
                    ) {
                        guard entry.isEnabled else { return }
                        dismiss()
                        CanvasAgentProfiles.current.addAgentNode(
                            entry, board: board, session: session)
                    }
                )
            }
        }
        if let board = session.selectedCanvas {
            commands.append(contentsOf: [
                .init(
                    title: "Ensemble: Add File…", symbolName: "doc.badge.plus", keywords: ["card"]
                ) {
                    dismiss()
                    session.chooseCanvasFile(board.id, imageOnly: false)
                },
                .init(title: "Ensemble: Add Image…", symbolName: "photo", keywords: ["card"]) {
                    dismiss()
                    session.chooseCanvasFile(board.id, imageOnly: true)
                },
                .init(title: "Ensemble: Add Note", symbolName: "note.text", keywords: ["card"]) {
                    dismiss()
                    session.addCanvasNote(board.id)
                },
                .init(
                    title: "Ensemble: Add Terminal", symbolName: "terminal",
                    keywords: ["card"]
                ) {
                    dismiss()
                    session.addCanvasTerminal(board.id)
                },
                .init(
                    title: "Ensemble: Add Web Page", symbolName: "globe",
                    keywords: ["card", "browser", "url", "app"]
                ) {
                    dismiss()
                    session.addCanvasWebPage(board.id)
                },
                .init(title: "Ensemble: Actual Size", symbolName: "1.square", keywords: ["zoom"]) {
                    dismiss()
                    board.zoom(1 / board.viewport.scale)
                },
                .init(
                    title: "Ensemble: Zoom In", symbolName: "plus.magnifyingglass",
                    keywords: ["zoom"]
                ) {
                    dismiss()
                    board.zoom(1.2)
                },
                .init(
                    title: "Ensemble: Zoom Out", symbolName: "minus.magnifyingglass",
                    keywords: ["zoom"]
                ) {
                    dismiss()
                    board.zoom(1 / 1.2)
                },
                .init(
                    title: "Ensemble: Connect Selected Cards…",
                    symbolName: "point.3.connected.trianglepath.dotted", keywords: ["relationship"]
                ) {
                    dismiss()
                    session.requestCanvasConnection(board.id)
                },
                .init(
                    title: "Ensemble: Focus Card Left", symbolName: "arrow.left",
                    keywords: ["card", "navigate", "focus"]
                ) {
                    dismiss()
                    session.focusCanvasCard(direction: .left)
                },
                .init(
                    title: "Ensemble: Focus Card Right", symbolName: "arrow.right",
                    keywords: ["card", "navigate", "focus"]
                ) {
                    dismiss()
                    session.focusCanvasCard(direction: .right)
                },
                .init(
                    title: "Ensemble: Focus Card Up", symbolName: "arrow.up",
                    keywords: ["card", "navigate", "focus"]
                ) {
                    dismiss()
                    session.focusCanvasCard(direction: .up)
                },
                .init(
                    title: "Ensemble: Focus Card Down", symbolName: "arrow.down",
                    keywords: ["card", "navigate", "focus"]
                ) {
                    dismiss()
                    session.focusCanvasCard(direction: .down)
                },
                .init(
                    title: "Ensemble: Focus Next Card", symbolName: "arrow.forward.to.line",
                    keywords: ["card", "navigate", "focus", "tab"]
                ) {
                    dismiss()
                    session.focusNextCanvasCard(forward: true)
                },
                .init(
                    title: "Ensemble: Focus Previous Card", symbolName: "arrow.backward.to.line",
                    keywords: ["card", "navigate", "focus", "tab"]
                ) {
                    dismiss()
                    session.focusNextCanvasCard(forward: false)
                },
            ])
            let shells = session.availableTerminalShells
            if shells.count >= 2 {
                commands.append(
                    contentsOf: shells.map { shell in
                        .init(
                            title:
                                "Ensemble: Add Terminal — \(TerminalNaming.shellMenuTitle(for: shell, among: shells))",
                            symbolName: "terminal",
                            keywords: ["card", "shell", "terminal"]
                        ) {
                            dismiss()
                            session.addCanvasTerminal(board.id, shell: shell)
                        }
                    })
            }
        }
        if let summary = session.visibleAgentSessionSummary {
            commands.append(contentsOf: agentSessionResumeCommands(summary))
        }
        return commands
    }

    /// Resume actions for the Agent Session tab on screen.
    private func agentSessionResumeCommands(_ summary: AgentHistorySessionSummary)
        -> [PaletteCommand]
    {
        [
            .init(
                title: "Agent Session: Resume in Terminal", symbolName: "terminal",
                keywords: ["claude", "codex", "antigravity", "agy", "history", "continue"]
            ) {
                dismiss()
                session.resumeAgentSession(summary)
            },
            .init(
                title: "Agent Session: Resume in Ensemble",
                symbolName: CanvasBoardState.ensembleSymbol,
                keywords: [
                    "claude", "codex", "antigravity", "agy", "history", "continue", "board",
                ]
            ) {
                dismiss()
                session.resumeAgentSessionInEnsemble(summary)
            },
        ]
    }

    /// The Agents pane of this window, where agents and profiles live.
    private func showAgents() {
        session.showNavigator(.agents)
    }

    private func launchAgentTerminal(_ option: AgentTerminalOption, profile: AgentProfile? = nil) {
        // The current default model: the shared check can be up to 10
        // minutes older than a change in the Agents pane.
        session.startAgentTerminal(option, profile: profile)
    }

    /// "Agent Terminal: Claude Code · Personal" for each profile of a ready
    /// Claude Code or Codex whose last check says it is signed in.
    private func agentProfileTerminalCommands(_ option: AgentTerminalOption) -> [PaletteCommand] {
        guard let kind = AgentsPanelModel.profileKind(for: option.id) else { return [] }
        let model = AgentProfilesModel.shared
        return model.store.profiles(of: kind).compactMap { profile in
            let row = AgentProfilesModel.Row(target: .profile(profile))
            guard model.state(of: row).status?.state == .signedIn else { return nil }
            let title = AgentTerminalLaunchService.title(
                displayName: option.displayName, profileName: profile.name)
            return PaletteCommand(
                id: "terminal.agent.\(option.id.rawValue).profile.\(profile.id.uuidString)",
                title: "Agent Terminal: \(title)",
                detail: AgentsPanelModel.profileActivityLimit,
                symbolName: "terminal",
                keywords: [
                    "agent", "terminal", "profile", "account", option.displayName, profile.name,
                ],
                agent: option.id
            ) {
                dismiss()
                launchAgentTerminal(option, profile: profile)
            }
        }
    }
}

/// One palette result row, regardless of mode. IDs are prefixed per mode so
/// files, commands, and symbols never collide.
private struct PaletteRow: Identifiable {
    let id: String
    let symbolName: RafuGlyph
    let iconTint: FileIconProvider.Tint?
    var fileIcon: FileIconProvider.Icon? = nil
    /// Set for rows that start or name an agent CLI; drawn with the shared
    /// vendor mark instead of `symbolName`.
    var agent: ConductorCLIID? = nil
    let title: String
    let detail: String?
    /// Keyboard shortcut glyphs shown right-aligned on the row, when the
    /// command has one (for example "⌘⇧F").
    var shortcut: String? = nil
    var isEnabled = true
    let action: @MainActor () -> Void
    /// ⌘↩ on the selected row (and a VoiceOver action). Only file rows set
    /// it, and only while an Ensemble is the focused tab: "Add to Ensemble".
    /// Declared after `action` so every call site's trailing closure still
    /// binds `action`.
    var secondaryAction: (@MainActor () -> Void)? = nil
}

private struct PaletteCommand {
    /// Stable identifier for commands that also have a menu/status-item
    /// counterpart (e.g. `NavigationCommandID.showResources`). `nil` for
    /// commands only reachable from the palette, which fall back to a
    /// title-derived row id.
    var id: String?
    let title: String
    var detail: String?
    let symbolName: RafuGlyph
    var keywords: [String]
    var shortcut: String? = nil
    var isEnabled = true
    /// The agent CLI this command starts, if any (drawn as its vendor mark).
    var agent: ConductorCLIID? = nil
    let action: @MainActor () -> Void

    var searchText: String { ([title, detail ?? ""] + keywords).joined(separator: " ") }
}

/// The palette's footer legend: arrow keys, Return and Escape as the keys the
/// user presses, not as pictograms.
nonisolated enum PaletteFooterHints {
    static let text = text(boardActive: false)

    /// With an Ensemble as the focused tab, ⌘↩ adds the selected file to it.
    static func text(boardActive: Bool) -> String {
        let base = "↑↓ Navigate · ↩ Open · esc Close"
        return boardActive ? base + " · ⌘↩ Add to Ensemble" : base
    }
}

/// Splits a palette query into its mode prefix and search term: plain text
/// searches files, ">" prefixes commands, "@" prefixes active-buffer symbols.
/// Wrap-around arrow-key movement over the palette's result rows.
nonisolated enum PaletteSelection {
    /// Moves `index` by `delta` within `count` rows, wrapping at both ends.
    /// An index left past the end by a shrinking result set is re-anchored
    /// to the last row BEFORE the delta applies, so ↓ from a stale index
    /// never silently wraps to an unrelated row. Returns 0 for an empty
    /// result set.
    static func moved(from index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let anchored = min(max(index, 0), count - 1)
        return (anchored + delta % count + count) % count
    }
}

nonisolated enum PaletteQueryParser {
    enum Mode: Equatable, Sendable {
        case files
        case commands
        case symbols
        case workspaceSymbols
        case gotoLine
    }

    struct ParsedQuery: Equatable, Sendable {
        let mode: Mode
        let term: String
    }

    static func parse(_ query: String) -> ParsedQuery {
        if let first = query.first, let mode = prefixModes[first] {
            return ParsedQuery(
                mode: mode,
                term: String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
            )
        }
        return ParsedQuery(mode: .files, term: query.trimmingCharacters(in: .whitespaces))
    }

    private static let prefixModes: [Character: Mode] = [
        ">": .commands, "@": .symbols, "#": .workspaceSymbols, ":": .gotoLine,
    ]
}

/// Pure parser for the ⌃G go-to-line palette term (issue #14): ":20" → line
/// 20. `PaletteQueryParser.parse` already strips the leading ":" and
/// surrounding whitespace, so `term` here is just the digits.
nonisolated enum GotoLineQuery {
    /// `nil` for an empty, non-numeric, or non-positive term.
    static func parse(_ term: String) -> Int? {
        guard let value = Int(term), value > 0 else { return nil }
        return value
    }
}

nonisolated enum CommandPaletteMatcher {
    /// A tier above any full-path substring score, so a filename match
    /// always outranks a same-strength path match (e.g. typing "view" finds
    /// `Sources/RafuApp/Views/CommandPaletteView.swift` ahead of a file that
    /// merely lives under a `View`-named directory).
    private static let filenameBonus = 6_000

    /// Ranks full workspace-relative file paths for the command palette's
    /// file mode. Unlike `rank`, this scores the filename (last path
    /// component) and the full path independently and keeps the higher of
    /// the two (filename boosted), so a strong filename match always beats
    /// a weaker path-only match regardless of nesting depth. Runs inside
    /// `WorkspaceFileNameIndex`, checking for cancellation periodically so a
    /// keystroke supersedes an in-flight rank over a large index.
    static func rankFiles(query: String, paths: [String], limit: Int) async throws -> [String] {
        let needle = normalized(query).filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return Array(paths.prefix(max(0, limit))) }

        var scored: [(score: Int, index: Int)] = []
        scored.reserveCapacity(paths.count)
        for (index, path) in paths.enumerated() {
            if index.isMultiple(of: 4_096) { try Task.checkCancellation() }
            guard let matchScore = fileScore(needle: needle, path: path) else { continue }
            scored.append((matchScore, index))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let lhsPath = paths[lhs.index]
            let rhsPath = paths[rhs.index]
            if lhsPath.count != rhsPath.count { return lhsPath.count < rhsPath.count }
            return lhsPath < rhsPath
        }
        return scored.prefix(max(0, limit)).map { paths[$0.index] }
    }

    private static func fileScore(needle: String, path: String) -> Int? {
        let fullPathScore = score(needle: needle, candidate: normalized(path))
        let fileName = (path as NSString).lastPathComponent
        let filenameScore = score(needle: needle, candidate: normalized(fileName))
            .map { $0 + filenameBonus }
        switch (filenameScore, fullPathScore) {
        case (.some(let a), .some(let b)): return max(a, b)
        case (.some(let a), nil): return a
        case (nil, .some(let b)): return b
        case (nil, nil): return nil
        }
    }

    static func rank(query: String, candidates: [String]) -> [Int] {
        let needle = normalized(query).filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return Array(candidates.indices) }

        return candidates.enumerated().compactMap { index, candidate -> (Int, Int)? in
            score(needle: needle, candidate: normalized(candidate)).map { ($0, index) }
        }
        .sorted { lhs, rhs in
            lhs.0 == rhs.0 ? lhs.1 < rhs.1 : lhs.0 > rhs.0
        }
        .map(\.1)
    }

    static func score(query: String, candidate: String) -> Int? {
        let needle = normalized(query).filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return 0 }
        return score(needle: needle, candidate: normalized(candidate))
    }

    private static func score(needle: String, candidate: String) -> Int? {
        if needle == candidate { return 10_000 }
        if let range = candidate.range(of: needle) {
            return 5_000 - candidate.distance(from: candidate.startIndex, to: range.lowerBound)
        }

        let needleCharacters = Array(needle)
        let candidateCharacters = Array(candidate)
        var needleIndex = 0
        var score = max(0, 200 - candidateCharacters.count)
        var previousMatchIndex: Int?

        for index in candidateCharacters.indices {
            guard needleIndex < needleCharacters.count,
                candidateCharacters[index] == needleCharacters[needleIndex]
            else { continue }

            if let previousMatchIndex {
                let gap = index - previousMatchIndex - 1
                score += gap == 0 ? 24 : max(1, 8 - gap)
            } else {
                score += index == 0 ? 32 : max(1, 12 - index)
            }
            if index == 0 || !candidateCharacters[index - 1].isLetter {
                score += 18
            }
            previousMatchIndex = index
            needleIndex += 1
        }
        return needleIndex == needleCharacters.count ? score : nil
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }
}
