import AppKit
import SwiftUI

/// The left sidebar's content: whichever section `session.navigatorMode`
/// selects. Files keeps its own tree view (`WorkspaceSidebarView`); this
/// hosts the other sections, each a peer in the same pane.
struct WorkspaceSidebarPanelView: View {
    @Bindable var session: WorkspaceSession
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        panelContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // One sidebar tone for every section, so switching the rail
            // selection never changes the pane's own background — only
            // `WorkspaceSidebarView` painted this before; Search, Source
            // Control, Terminals, Ensembles, and History now share this same pane.
            .rafuFrameSurface(.sidebar)
    }

    @ViewBuilder
    private var panelContent: some View {
        switch session.navigatorMode {
        case .files:
            WorkspaceSidebarView(session: session)
        case .search:
            WorkspaceSearchNavigatorView(session: session)
        case .sourceControl:
            SourceControlPanelView(session: session)
        case .terminals:
            WorkspaceTerminalsPanelView(session: session)
        case .ensemble:
            CanvasNavigatorPanelView(session: session)
        case .agents:
            AgentsPanelView(session: session)
        case .history:
            AgentHistoryPanelView(session: session)
        case .meetings:
            // The header is fixed; the body is the Meetings navigator hook.
            MeetingsNavigatorPanelView(session: session)
        }
    }
}

/// The rail and the sidebar pane as one unit, so the window can put the unit
/// on either edge. On the leading edge the order is rail, sidebar; on the
/// trailing edge it is sidebar, rail, which makes the sidebar open toward the
/// leading side. The unit sits above the deck for hit testing: a later HStack
/// child is on top, and deck content that reaches past its edge (an Ensemble
/// card) would otherwise take the sidebar's clicks.
struct WorkbenchNavigatorColumn: View {
    @Bindable var session: WorkspaceSession
    let edge: WorkbenchSidebarEdge
    let showsShortcutHints: Bool

    @Environment(\.rafuSidebar) private var appearance

    var body: some View {
        HStack(spacing: 0) {
            if appearance.style != .dock {
                WorkbenchPillSidebar(
                    session: session, edge: edge, showsShortcutHints: showsShortcutHints)
            } else if edge == .leading {
                rail
                sidebar
            } else {
                sidebar
                rail
            }
        }
        .frame(maxHeight: .infinity)
        .zIndex(1)
    }

    @ViewBuilder
    private var rail: some View {
        if session.showsNavigatorRail {
            WorkspaceActivityRail(
                session: session, edge: edge, showsShortcutHints: showsShortcutHints
            )
            .previewPart(.rail)
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        if session.showsSidebarPane {
            // A fixed `.frame(width:)` centres an over-wide child, which
            // paints half of it over the Activity Rail. So sidebar content
            // must declare no minimum above
            // `WorkbenchSidebarResize.minimumWidth`; alignment toward the
            // rail plus the clip keep the rail on screen regardless.
            WorkspaceSidebarPanelView(session: session)
                .frame(
                    width: WorkbenchSidebarResize.clamp(session.sidebarWidth),
                    alignment: edge.frameAlignment
                )
                .clipped()
                .frame(maxHeight: .infinity)
                .previewPart(.sidebar)
        }
    }
}

/// The one always-visible icon rail (user decision 2026-10-19): every
/// navigator mode (Files, Search, Source Control, Terminals, Ensembles, Agents,
/// History, Meetings) lives
/// here, selecting which section the left sidebar shows. This supersedes
/// ADR 0003's right-rail mode placement — there is no right rail and no
/// right utility panel anymore. The rail itself is never gated on
/// `isSidebarCollapsed`; only the sidebar content below it is.
struct WorkspaceActivityRail: View {
    @Bindable var session: WorkspaceSession
    /// The window edge the rail sits on. The 5 pt outer inset and the 3 pt
    /// deck-side strip swap sides with it.
    var edge: WorkbenchSidebarEdge = .leading
    /// True while the hold-⌘ badges are on screen (`NavigatorShortcutHintMonitor`).
    var showsShortcutHints = false
    @Environment(\.rafuTheme) private var theme

    /// The rail's full width: `leadingInset` + a 30 pt button +
    /// `deckSideInset`.
    static let width: CGFloat = 38
    static let leadingInset: CGFloat = 5
    /// The empty strip between the buttons and the rail's deck-side edge.
    /// It counts toward the collapsed rail-to-card gap
    /// (`RafuMetrics.deckGapCollapsedRail`, via `WorkbenchDeckLane`).
    nonisolated static let deckSideInset: CGFloat = 3

    var body: some View {
        VStack(spacing: 6) {
            // 4 pt plus the stack's 6 pt spacing: a 10 pt gap to the modes.
            RafuRailAppTile()
                .padding(.bottom, 4)
            ForEach(WorkspaceNavigatorMode.allCases, id: \.self) { mode in
                railButton(mode)
            }
            Spacer()
        }
        // The rail starts below the titlebar row (`WindowTitlebarRow`) so
        // the traffic lights and sidebar toggle stay clear above it. The top
        // padding equals the deck's top inset, so the app tile's top edge
        // lines up with the deck card's (window gap tightening: 10 → 6 → 2).
        .padding(.top, RafuMetrics.deckInsetTop)
        // 30 pt buttons: 5 pt from the window edge, and only 3 pt on the
        // deck side (40 → 38). The split handle is an overlay, so with the
        // sidebar collapsed only 2 pt of gutter follows (5 pt in total).
        .padding(edge == .leading ? .leading : .trailing, Self.leadingInset)
        .frame(width: Self.width, alignment: edge.frameAlignment)
        .frame(maxHeight: .infinity)
        .fixedSize(horizontal: true, vertical: false)
        .background(WindowDragHandle())
        // No frame fill here: the workbench row paints the `.app` frame
        // under the rail and the deck lane together. The rail is drawn above
        // the deck (for hit testing), so a fill of its own would cut the
        // deck's sideways shadow at the rail edge, 2 pt from a collapsed
        // sidebar's card.
    }

    private func railButton(_ mode: WorkspaceNavigatorMode) -> some View {
        // Files needs no open workspace — it shows "Open a folder to begin"
        // itself — and Agents and Meetings need none either (Meetings: macOS 26
        // only), so they
        // stay enabled and can show as selected without one; the other
        // modes need a workspace for both.
        let isEnabled = session.isNavigatorModeAvailable(mode)
        let isActive = isEnabled && session.navigatorMode == mode && !session.isSidebarCollapsed
        // Only computed for `.terminals` — deriving it for every rail
        // button would needlessly walk `terminal.sessions` on every render.
        let attentionCount =
            mode == .terminals
            ? TerminalsPanelModel.attentionCount(sessions: session.terminal.sessions)
            : 0
        let button =
            Button(mode.title, glyph: mode.glyph) {
                session.selectNavigatorRailIcon(mode)
            }
            .buttonStyle(
                RafuRailButtonStyle(
                    isSelected: isActive,
                    deckFacingEdge: .trailing,
                    tooltip: NavigatorRailPresentation.tooltip(
                        title: mode.title, isEnabled: isEnabled, isActive: isActive,
                        shortcut: mode.shortcutLabel,
                        disabledReason: session.navigatorModeUnavailableReason(mode)),
                    badge: mode == .terminals && attentionCount > 0 ? attentionCount : nil
                )
            )
            .disabled(!isEnabled)
            .accessibilityHint(mode.shortcutHint)
            .overlay(alignment: .bottomTrailing) {
                if showsShortcutHints && isEnabled {
                    NavigatorShortcutBadge(label: mode.shortcutLabel)
                }
            }
        // The panel headers have no close button (ADR 0002: one sidebar
        // toggle), so the active rail icon says that a click hides the panel.
        let value = NavigatorRailPresentation.accessibilityValue(
            isActive: isActive, attentionCount: attentionCount)
        return Group {
            if let value {
                button.accessibilityValue(value)
            } else {
                button
            }
        }
    }
}

/// Tooltip and VoiceOver value for one Activity Rail button. A click on the
/// active icon hides the sidebar (`selectNavigatorRailIcon`); with no close
/// button in the panel headers, the rail must say so.
nonisolated enum NavigatorRailPresentation {
    /// `shortcut` is the ⌘-number label ("⌘1"); it is appended in brackets
    /// when the icon is usable. `disabledReason` follows the title of an
    /// unusable icon ("open a folder first" unless the mode says otherwise,
    /// for example "Meetings needs macOS 26").
    static func tooltip(
        title: String, isEnabled: Bool, isActive: Bool, shortcut: String? = nil,
        disabledReason: String? = nil
    ) -> String {
        guard isEnabled else { return "\(title) — \(disabledReason ?? "open a folder first")" }
        let text = isActive ? "Hide \(title)" : title
        guard let shortcut else { return text }
        return "\(text) (\(shortcut))"
    }

    /// "Selected, sidebar shown" for the active icon, plus the Terminals
    /// attention count; `nil` when there is nothing to say.
    static func accessibilityValue(isActive: Bool, attentionCount: Int) -> String? {
        var parts: [String] = []
        if isActive { parts.append("Selected, sidebar shown") }
        if attentionCount > 0 { parts.append("\(attentionCount) needing attention") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Rafu's identity tile at the top of the rail, 10 pt above the first mode
/// button: a 28 pt rounded tile in the selected-tab fill with a hairline,
/// holding the app icon's "seam" glyph (two panes stitched by one thread)
/// drawn natively in `textPrimary`. Drawn in theme colours rather than as
/// the bundle icon, so it belongs to both frames: the dark icon was the only
/// dark object on the Khadi frame and almost vanished on the Indigo one.
/// It is identity only: not a control, hidden from VoiceOver, and it lets
/// clicks fall through to the rail's window-drag handle.
struct RafuRailAppTile: View {
    static let size: CGFloat = 28
    static let cornerRadius: CGFloat = 8
    static let glyphSize: CGFloat = 16

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            .fill(theme.palette.tabActiveBackground)
            .overlay(
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
            )
            .overlay {
                ZStack {
                    RafuSeamGlyph.Panes()
                        .fill(theme.palette.textPrimary.opacity(0.2))
                    RafuSeamGlyph.Thread()
                        .stroke(
                            theme.palette.textPrimary,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                        )
                }
                .frame(width: Self.glyphSize, height: Self.glyphSize)
            }
            .frame(width: Self.size, height: Self.size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The "seam" mark from `Resources/AppIcon/rafu-icon-seam.svg` as two
/// single-colour shapes: the two rounded panes and the zigzag thread that
/// joins them. Coordinates are the SVG's (a 320 × 307 box inside its
/// 512 canvas), scaled to fit and centred in the given rect.
nonisolated enum RafuSeamGlyph {
    private static let box = CGRect(x: 96, y: 102, width: 320, height: 307)
    private static let threadPoints: [CGPoint] = [
        CGPoint(x: 218, y: 137), CGPoint(x: 294, y: 178), CGPoint(x: 218, y: 219),
        CGPoint(x: 294, y: 260), CGPoint(x: 218, y: 301), CGPoint(x: 294, y: 342),
        CGPoint(x: 218, y: 376),
    ]

    /// Maps an SVG point into `rect`, keeping the mark's aspect ratio.
    static func transform(for rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width / box.width, rect.height / box.height)
        let x = rect.midX - box.midX * scale
        let y = rect.midY - box.midY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)
    }

    nonisolated struct Panes: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            for paneX in [96.0, 273.0] {
                path.addRoundedRect(
                    in: CGRect(x: paneX, y: 102, width: 143, height: 307),
                    cornerSize: CGSize(width: 27, height: 27),
                    style: .continuous
                )
            }
            return path.applying(RafuSeamGlyph.transform(for: rect))
        }
    }

    nonisolated struct Thread: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.addLines(RafuSeamGlyph.threadPoints)
            return path.applying(RafuSeamGlyph.transform(for: rect))
        }
    }
}

struct WorkspaceSearchNavigatorView: View {
    @Bindable var session: WorkspaceSession

    var body: some View {
        VStack(spacing: 0) {
            RafuUtilityPanelHeader(title: "Search") {
                WorkspaceSearchHeaderActions(session: session, search: session.workspaceSearch)
            }
            WorkspaceSearchContent(session: session, search: session.workspaceSearch)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// The Search header's two trailing actions: Recent Searches (a menu) and the
/// Replace toggle. The Replace toggle uses the replace glyph with an active
/// state, not a disclosure chevron, so it reads as a toggle with a name.
private struct WorkspaceSearchHeaderActions: View {
    @Bindable var session: WorkspaceSession
    @Bindable var search: WorkspaceSearchModel

    var body: some View {
        Menu {
            ForEach(search.recentQueries, id: \.self) { recentQuery in
                Button(recentQuery) {
                    search.query = recentQuery
                    guard session.rootURL != nil else { return }
                    search.search(in: session.workspaceSearchRoots)
                }
            }
        } label: {
            Label("Recent Searches", systemImage: "clock")
        }
        .menuStyle(.button)
        .buttonStyle(RafuIconButtonStyle(size: 24))
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(search.recentQueries.isEmpty)
        .help("Recent Searches")
        .accessibilityLabel("Recent Searches")
        Button(
            search.isReplacePresented ? "Hide Replace" : "Show Replace",
            systemImage: "arrow.left.arrow.right"
        ) { search.isReplacePresented.toggle() }
        .buttonStyle(RafuIconButtonStyle(isActive: search.isReplacePresented, size: 24))
        .help(search.isReplacePresented ? "Hide Replace" : "Show Replace")
        .accessibilityAddTraits(search.isReplacePresented ? .isSelected : [])
    }
}

nonisolated enum SearchFileFilterDisclosure {
    static func requiresExpandedFilters(includePattern: String, excludePattern: String) -> Bool {
        !includePattern.isEmpty || !excludePattern.isEmpty
    }
}

private struct WorkspaceSearchContent: View {
    @Bindable var session: WorkspaceSession
    @Bindable var search: WorkspaceSearchModel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @FocusState private var isQueryFocused: Bool
    @FocusState private var isIncludeFocused: Bool
    @FocusState private var isExcludeFocused: Bool
    @FocusState private var isReplaceFocused: Bool
    @State private var isFileFiltersExpanded = false
    @State private var isApplyConfirmationPresented = false

    var body: some View {
        // No divider under the controls: space separates them from the
        // results, as in Files (sidebar redesign).
        VStack(spacing: 0) {
            searchControls
            searchResults
        }
        .defaultFocus($isQueryFocused, true)
        .sheet(isPresented: errorBinding) {
            RafuMessagePopup(
                title: "Workspace Search", message: search.errorMessage ?? "Search failed."
            ) {
                search.clearError()
            }
        }
        .sheet(isPresented: $isApplyConfirmationPresented) {
            // Cancel stays the Return action: the replacement writes many
            // files at once.
            RafuConfirmPopup(
                symbol: "arrow.left.arrow.right",
                title: "Apply \(search.replacementPreview?.replacementCount ?? 0) replacements?",
                message: "Files changed since this preview was created will not be overwritten.",
                actions: [
                    .init("Apply Replacements") {
                        isApplyConfirmationPresented = false
                        Task { await session.applyWorkspaceReplacement() }
                    }
                ]
            ) {
                isApplyConfirmationPresented = false
            }
        }
    }

    private var searchControls: some View {
        VStack(spacing: 7) {
            // Full-width field with a leading glyph; Return searches. The
            // recent-searches menu and the Replace toggle are header actions.
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.rafu(11, weight: .medium))
                    .foregroundStyle(theme.palette.textMuted)
                    .accessibilityHidden(true)
                TextField("Search workspace", text: $search.query)
                    .textFieldStyle(.plain)
                    .focused($isQueryFocused)
                    .onSubmit(performSearch)
                    .help("Press Return to search")
            }
            .rafuField(isFocused: isQueryFocused)
            DisclosureGroup("File filters", isExpanded: fileFiltersExpandedBinding) {
                HStack(spacing: 6) {
                    TextField("files to include", text: $search.includePattern)
                        .textFieldStyle(.plain)
                        .rafuField(isFocused: isIncludeFocused)
                        .focused($isIncludeFocused)
                        .controlSize(.small)
                        .onSubmit(performSearch)
                        .help("Include only matching files, e.g. *.swift, Sources/**")
                    TextField("files to exclude", text: $search.excludePattern)
                        .textFieldStyle(.plain)
                        .rafuField(isFocused: isExcludeFocused)
                        .focused($isExcludeFocused)
                        .controlSize(.small)
                        .onSubmit(performSearch)
                        .help("Skip matching files and folders, e.g. *.md, Tests/**")
                }
                .padding(.top, RafuMetrics.space1)
            }
            .font(.rafu(.caption))
            .foregroundStyle(theme.palette.textSecondary)
            HStack(spacing: 4) {
                RafuOptionToggle(
                    glyph: .text("Aa"), label: "Match Case",
                    isOn: optionBinding(.caseSensitive))
                RafuOptionToggle(
                    glyph: .text("ab", underlined: true), label: "Whole Word",
                    isOn: optionBinding(.wholeWord))
                RafuOptionToggle(
                    glyph: .text(".*", monospaced: true), label: "Regular Expression",
                    isOn: optionBinding(.regularExpression))
                Spacer()
                if search.isSearching { ProgressView().controlSize(.small) }
                if let result = search.result {
                    Text("\(result.totalMatchCount) matches")
                        .font(.rafu(.caption).monospacedDigit())
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
            if search.isReplacePresented {
                HStack(spacing: 6) {
                    TextField("Replace", text: $search.replacement)
                        .textFieldStyle(.plain)
                        .rafuField(isFocused: isReplaceFocused)
                        .focused($isReplaceFocused)
                        .onSubmit(previewReplacements)
                    Button("Preview", action: previewReplacements)
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .disabled(search.query.isEmpty)
                    if let preview = search.replacementPreview {
                        Button("Apply \(preview.replacementCount)") {
                            isApplyConfirmationPresented = true
                        }
                        .buttonStyle(RafuProminentButtonStyle(compact: true))
                        .disabled(preview.replacementCount == 0 || search.isApplying)
                    }
                }
            }
        }
        .padding(.horizontal, RafuMetrics.sidebarTextInset)
        .padding(.bottom, RafuMetrics.space2)
    }

    @ViewBuilder
    private var searchResults: some View {
        if let preview = search.replacementPreview {
            List {
                ForEach(preview.files) { file in
                    Section {
                        ForEach(file.edits) { edit in
                            Button {
                                session.openSearchLocation(fileURL: file.fileURL, range: edit.range)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Line \(edit.line)").font(.rafu(.caption2))
                                        .foregroundStyle(theme.palette.textSecondary)
                                    Text(edit.originalPreview).font(.rafu(.caption).monospaced())
                                        .foregroundStyle(theme.palette.error)
                                        .strikethrough(
                                            true, color: theme.palette.error.opacity(0.5)
                                        )
                                        .lineLimit(1)
                                    Text(edit.replacementPreview).font(.rafu(.caption).monospaced())
                                        .foregroundStyle(theme.palette.success).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        fileHeader(
                            relativePath: file.relativePath, count: file.edits.count,
                            noun: "replacements")
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        } else if let result = search.result, !result.groups.isEmpty {
            List {
                ForEach(result.groups) { group in
                    Section {
                        ForEach(group.matches) { match in
                            Button {
                                session.openSearchMatch(group, match: match)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Text("\(match.line)")
                                        .font(.rafu(.caption2).monospacedDigit())
                                        .foregroundStyle(theme.palette.textMuted)
                                        .rafuFrame(width: 32, alignment: .trailing)
                                    Text(snippetText(for: match))
                                        .font(.rafu(.caption).monospaced())
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .rafuListRow()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .help("Line \(match.line), column \(match.column)")
                            .accessibilityLabel(
                                "Line \(match.line), column \(match.column): \(match.preview)")
                        }
                    } header: {
                        fileHeader(
                            relativePath: group.relativePath, count: group.matches.count,
                            noun: "matches")
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        } else if search.isSearching {
            ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            RafuPanelEmptyState(
                icon: "magnifyingglass",
                title: "Search Workspace",
                message: "Find or replace text across the open folder.",
                compact: true
            )
        }
    }

    private var fileFiltersExpandedBinding: Binding<Bool> {
        Binding(
            get: {
                isFileFiltersExpanded
                    || SearchFileFilterDisclosure.requiresExpandedFilters(
                        includePattern: search.includePattern,
                        excludePattern: search.excludePattern
                    )
            },
            set: { requestedValue in
                guard
                    !SearchFileFilterDisclosure.requiresExpandedFilters(
                        includePattern: search.includePattern,
                        excludePattern: search.excludePattern
                    )
                else {
                    isFileFiltersExpanded = true
                    return
                }
                isFileFiltersExpanded = requestedValue
            }
        )
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { search.errorMessage != nil },
            set: { if !$0 { search.clearError() } }
        )
    }

    /// Every folder of the workspace, primary first; results are labelled
    /// by folder when there is more than one.
    private func performSearch() {
        guard session.rootURL != nil else { return }
        search.search(in: session.workspaceSearchRoots)
    }

    private func previewReplacements() {
        guard session.rootURL != nil else { return }
        search.previewReplacements(in: session.workspaceSearchRoots)
    }

    private func optionBinding(_ option: TextSearchOptions) -> Binding<Bool> {
        Binding(
            get: { search.options.contains(option) },
            set: { isOn in
                if isOn {
                    search.options.insert(option)
                } else {
                    search.options.remove(option)
                }
            }
        )
    }

    /// One result line: the match in the find-match colour, bold, with a little
    /// context on each side. The line is cut around the match, not at the start.
    private func snippetText(for match: WorkspaceSearchMatch) -> AttributedString {
        let snippet = SearchResultSnippet.make(
            preview: match.preview, column: match.column, matchLength: match.range.length)
        var before = AttributedString(snippet.prefix)
        before.foregroundColor = theme.palette.textSecondary
        var hit = AttributedString(snippet.match)
        hit.font = RafuFont.rafu(.caption).monospaced().bold().resolved(scale: typeScale)
        hit.foregroundColor = theme.palette.textPrimary
        hit.backgroundColor = Color(nsColor: theme.editorFindMatchBackgroundColor)
        var after = AttributedString(snippet.suffix)
        after.foregroundColor = theme.palette.textSecondary
        return before + hit + after
    }

    /// File header: icon, name, folder (secondary) and a match-count capsule.
    private func fileHeader(relativePath: String, count: Int, noun: String) -> some View {
        let parts = SearchResultPathParts.split(relativePath)
        let icon = FileIconProvider.fileIcon(named: parts.name)
        return HStack(spacing: 6) {
            FileIconView(icon: icon, size: 12)
                .accessibilityHidden(true)
            Text(parts.name)
                .font(.rafu(.caption).weight(.semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            if !parts.folder.isEmpty {
                Text(parts.folder)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            RafuChip(text: "\(count)", monospacedDigit: true)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(relativePath), \(count) \(noun)")
    }
}

/// Splits a workspace-relative path into the file name and its folder, for
/// the search result file header (name first, folder in secondary text).
nonisolated enum SearchResultPathParts {
    static func split(_ relativePath: String) -> (name: String, folder: String) {
        guard let slash = relativePath.lastIndex(of: "/") else { return (relativePath, "") }
        let name = String(relativePath[relativePath.index(after: slash)...])
        let folder = String(relativePath[..<slash])
        return (name.isEmpty ? relativePath : name, folder)
    }
}

/// A one-line search result cut around its match: a little leading context,
/// the match itself, and trailing context. Offsets are UTF-16 (`NSString`),
/// matching `WorkspaceSearchMatch.column` and `range`.
nonisolated struct SearchResultSnippet: Equatable, Sendable {
    let prefix: String
    let match: String
    let suffix: String

    static func make(
        preview: String,
        column: Int,
        matchLength: Int,
        contextBefore: Int = 24,
        maximumMatch: Int = 48,
        contextAfter: Int = 72
    ) -> SearchResultSnippet {
        let line = preview as NSString
        let length = line.length
        // Skip the indentation: a result starts at the first visible character.
        var firstVisible = 0
        while firstVisible < length, isWhitespace(line.character(at: firstVisible)) {
            firstVisible += 1
        }
        let matchStart = min(max(column - 1, 0), length)
        guard matchStart < length else {
            // The match lies beyond the clipped preview; show the line start.
            let text = line.substring(from: min(firstVisible, length))
            return SearchResultSnippet(prefix: text, match: "", suffix: "")
        }
        let lowerBound = min(firstVisible, matchStart)
        var begin = max(lowerBound, matchStart - contextBefore)
        if begin > lowerBound, begin < length {
            begin = line.rangeOfComposedCharacterSequence(at: begin).location
        }
        var matchEnd = min(matchStart + max(matchLength, 0), length)
        var matchWasCut = false
        if matchEnd - matchStart > maximumMatch {
            matchEnd = matchStart + maximumMatch
            matchWasCut = true
        }
        if matchEnd < length {
            matchEnd = NSMaxRange(line.rangeOfComposedCharacterSequence(at: max(matchEnd - 1, 0)))
        }
        var suffixEnd = min(matchEnd + contextAfter, length)
        if suffixEnd < length {
            suffixEnd = NSMaxRange(
                line.rangeOfComposedCharacterSequence(at: max(suffixEnd - 1, 0)))
        }
        let leading = begin > lowerBound ? "…" : ""
        let trailing = (suffixEnd < length || matchWasCut) ? "…" : ""
        return SearchResultSnippet(
            prefix: leading
                + line.substring(with: NSRange(location: begin, length: matchStart - begin)),
            match: line.substring(
                with: NSRange(location: matchStart, length: matchEnd - matchStart)),
            suffix: line.substring(with: NSRange(location: matchEnd, length: suffixEnd - matchEnd))
                + trailing
        )
    }

    private static func isWhitespace(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x09
    }
}
