import RafuCore
import SwiftUI

/// The History navigator (X12): Claude Code and Codex sessions on this Mac,
/// "This Workspace" first, then "All Projects". The index loads the first
/// time this panel appears, never earlier.
struct AgentHistoryPanelView: View {
    @Bindable var session: WorkspaceSession
    var store = AgentHistoryStore.shared

    var body: some View {
        VStack(spacing: 0) {
            RafuUtilityPanelHeader(title: "History") {
                AgentHistoryRefreshButton(store: store)
            }
            AgentHistoryPanelContent(
                session: session, state: session.agentHistory, store: store
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { store.loadIfNeeded() }
    }
}

private struct AgentHistoryRefreshButton: View {
    let store: AgentHistoryStore

    var body: some View {
        Button("Refresh", systemImage: "arrow.clockwise") { store.refresh() }
            .buttonStyle(RafuIconButtonStyle(size: 24))
            .disabled(store.isScanning)
            .help("Refresh Agent History")
            .accessibilityLabel("Refresh Agent History")
    }
}

private struct AgentHistoryPanelContent: View {
    @Bindable var session: WorkspaceSession
    @Bindable var state: AgentHistoryWindowState
    let store: AgentHistoryStore
    @Environment(\.rafuTheme) private var theme
    @FocusState private var isQueryFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // No divider under the controls: space separates them from the
            // list, as in Files (sidebar redesign).
            AgentHistoryControls(
                state: state, isQueryFocused: $isQueryFocused, searchMessages: searchMessages)
            results
        }
        .onChange(of: state.searchFocusRequest, initial: true) { _, request in
            guard request > state.handledSearchFocusRequest else { return }
            state.handledSearchFocusRequest = request
            isQueryFocused = true
        }
        .onChange(of: state.query) { _, _ in
            if state.messageMatchesQuery != nil || state.isSearchingMessages {
                state.clearMessageSearch()
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        let sections = state.sections(
            for: store.index, generation: store.lastScanDate,
            workspaceRoots: session.agentHistoryWorkspaceRoots)
        if store.index.sessions.isEmpty {
            emptyIndex
        } else if sections.sessionCount == 0 {
            RafuPanelEmptyState(
                icon: "magnifyingglass",
                title: "No Matching Sessions",
                message: state.query.isEmpty
                    ? "No sessions for this agent."
                    : "No session title, folder, or branch matches.",
                compact: true
            ) {
                if !state.query.isEmpty, state.messageMatchesQuery == nil {
                    Button("Search Message Text", action: searchMessages)
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .disabled(state.isSearchingMessages)
                }
            }
        } else {
            AgentHistorySessionList(session: session, state: state, sections: sections)
        }
    }

    @ViewBuilder
    private var emptyIndex: some View {
        switch store.phase {
        case .idle, .scanning:
            ProgressView("Reading agent history…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            RafuPanelEmptyState(
                icon: "exclamationmark.triangle", title: "History Unavailable", message: message,
                compact: true
            ) {
                Button("Try Again") { store.refresh() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
        case .ready:
            RafuPanelEmptyState(
                icon: WorkspaceNavigatorMode.history.glyph,
                title: "No Agent History",
                message: store.showsClaudeCode || store.showsCodex || store.showsAntigravity
                    || store.showsGrokBuild
                    ? "Claude Code, Codex, Antigravity and Grok Build sessions on this Mac appear here."
                    : "Turn on Claude Code, Codex, Antigravity or Grok Build history in Settings > Agents.",
                compact: true
            )
        }
    }

    private func searchMessages() {
        let sessions = store.index.filtered(provider: state.providerFilter, query: "").sessions
        state.searchMessages(in: sessions)
    }
}

private struct AgentHistoryControls: View {
    @Bindable var state: AgentHistoryWindowState
    var isQueryFocused: FocusState<Bool>.Binding
    let searchMessages: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.rafu(11, weight: .medium))
                        .foregroundStyle(theme.palette.textMuted)
                        .accessibilityHidden(true)
                    TextField("Search history", text: $state.query)
                        .textFieldStyle(.plain)
                        .focused(isQueryFocused)
                        .onSubmit(searchMessages)
                        .help(
                            "Filter by title, folder, or branch. Press Return to search message text."
                        )
                }
                .rafuField(isFocused: isQueryFocused.wrappedValue)
                Button(
                    "Search Message Text", systemImage: "text.magnifyingglass",
                    action: searchMessages
                )
                .buttonStyle(RafuIconButtonStyle(size: 24))
                .disabled(state.query.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Search Message Text")
                .accessibilityLabel("Search message text")
            }
            AgentHistoryProviderFilterControl(selection: $state.providerFilter)
            messageSearchStatus
        }
        .padding(.horizontal, RafuMetrics.sidebarTextInset)
        .padding(.bottom, RafuMetrics.space2)
    }

    @ViewBuilder
    private var messageSearchStatus: some View {
        if state.isSearchingMessages {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Searching message text…")
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                Spacer()
                Button("Stop") { state.clearMessageSearch() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
        } else if state.messageMatchesQuery != nil {
            HStack(spacing: 6) {
                Text(messageMatchSummary)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                Spacer()
                Button("Clear") { state.clearMessageSearch() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
        }
    }

    private var messageMatchSummary: String {
        let count = state.messageMatchesForCurrentQuery().count
        return count == 1
            ? "1 session matches in message text"
            : "\(count) sessions match in message text"
    }
}

/// The lazy session list. Rows are plain buttons so every row is reachable
/// with the keyboard; actions are in each row's context menu and in the tab.
private struct AgentHistorySessionList: View {
    let session: WorkspaceSession
    @Bindable var state: AgentHistoryWindowState
    let sections: AgentHistorySections

    var body: some View {
        List {
            if !sections.workspace.isEmpty {
                Section {
                    ForEach(sections.workspace) { project in
                        if sections.workspace.count > 1 {
                            AgentHistoryProjectLabel(project: project)
                        }
                        ForEach(project.sessions) { summary in
                            row(summary)
                        }
                    }
                } header: {
                    Text("This Workspace").rafuListText(.rafu(.subheadline, weight: .semibold))
                }
            }
            if !sections.others.isEmpty {
                Section {
                    ForEach(sections.others) { project in
                        DisclosureGroup(isExpanded: expansion(for: project.id)) {
                            ForEach(project.sessions) { summary in
                                row(summary)
                            }
                        } label: {
                            AgentHistoryProjectLabel(project: project)
                        }
                    }
                } header: {
                    Text(sections.workspace.isEmpty ? "Projects" : "All Projects").rafuListText(
                        .rafu(.subheadline, weight: .semibold))
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
    }

    private func row(_ summary: AgentHistorySessionSummary) -> some View {
        AgentHistorySessionRow(
            summary: summary,
            isOpen: state.visibleSession?.key == summary.key,
            session: session,
            open: { session.openAgentSession(summary) }
        )
        .contextMenu {
            AgentHistorySessionMenuItems(session: session, summary: summary, includesOpen: true)
        }
    }

    private func expansion(for id: String) -> Binding<Bool> {
        Binding(
            get: { !state.query.isEmpty || state.expandedProjects.contains(id) },
            set: { isExpanded in
                if isExpanded {
                    state.expandedProjects.insert(id)
                } else {
                    state.expandedProjects.remove(id)
                }
            }
        )
    }
}

private struct AgentHistoryProjectLabel: View {
    let project: AgentHistoryProject
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: project.path == nil ? "questionmark.folder" : "folder")
                .font(.rafu(.caption))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(project.displayName)
                .font(.rafu(.caption).weight(.semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            RafuChip(text: "\(project.sessions.count)", monospacedDigit: true)
        }
        .rafuListRow()
        .help(project.path ?? project.displayName)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(project.displayName), \(project.sessions.count) sessions")
    }
}

private struct AgentHistorySessionRow: View {
    let summary: AgentHistorySessionSummary
    let isOpen: Bool
    let session: WorkspaceSession
    let open: () -> Void
    @Environment(\.rafuTheme) private var theme
    /// This row's own identity for the dimmed source ghost while it is
    /// being dragged — stable for the row's lifetime, compared against
    /// `session.dragInFlight`.
    @State private var dragToken = RafuDragSourceToken()

    var body: some View {
        // Not a `Button`, for the same reason as a Files-tree file row
        // (`WorkspaceFileTreeItem.interactiveRow`): the `.onDrag` lift
        // gesture must be the row's only press owner. One tap handler keeps
        // single-click opening; focus, Return/Space, and the VoiceOver
        // button element are restored below.
        HStack(alignment: .top, spacing: 7) {
            AgentIconView(cli: summary.provider.cli, size: 14)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(.rafu(.callout))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                AgentHistorySessionMetadata(summary: summary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .rafuListRow()
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The reference for every sidebar list's quiet selection.
        .rafuRowSelection(isSelected: isOpen)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.return, .space]) { _ in
            open()
            return .handled
        }
        .opacity(session.dragInFlight == dragToken ? 0.4 : 1)
        // Drag a row onto an Ensemble to resume the session there. The
        // payload holds only the provider and the session id.
        .onDrag(
            {
                session.beginDragSourceTracking(dragToken)
                session.activeEnsembleDragHint = .agentSession
                return CanvasBoardDragPayload.agentSession(
                    provider: summary.key.provider, sessionID: summary.key.sessionID
                ).makeItemProvider()
            },
            preview: {
                RafuDragPreviewLabel(
                    icon: AgentIconView(cli: summary.provider.cli, size: 13), title: summary.title)
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Opens the transcript in a tab")
        .accessibilityAction { open() }
    }

    private var accessibilityText: String {
        var parts = [summary.title, summary.provider.displayName]
        if let branch = summary.gitBranch { parts.append("branch \(branch)") }
        return parts.joined(separator: ", ")
    }
}

/// "2 hours ago · main · 14 messages" under a session title.
struct AgentHistorySessionMetadata: View {
    let summary: AgentHistorySessionSummary
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Text(summary.activityDate, format: .relative(presentation: .named))
            if let branch = summary.gitBranch {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(messageCountText)
                .monospacedDigit()
        }
        .font(.rafu(.caption))
        .foregroundStyle(theme.palette.textSecondary)
        .lineLimit(1)
    }

    private var messageCountText: String {
        let prefix = summary.isMessageCountEstimated ? "~" : ""
        return summary.messageCount == 1
            ? "\(prefix)1 message" : "\(prefix)\(summary.messageCount) messages"
    }
}

/// The session actions, shared by the row context menu and the tab's More
/// menu. Menus use system symbols only (vendor SVGs do not draw in NSMenu).
struct AgentHistorySessionMenuItems: View {
    let session: WorkspaceSession
    let summary: AgentHistorySessionSummary
    let includesOpen: Bool

    var body: some View {
        if includesOpen {
            Button("Open Transcript", systemImage: "doc.text") {
                session.openAgentSession(summary)
            }
        }
        Button("Resume in Terminal", systemImage: "terminal") {
            session.resumeAgentSession(summary)
        }
        Button("Resume in Ensemble", menuGlyph: CanvasBoardState.ensembleSymbol) {
            session.resumeAgentSessionInEnsemble(summary)
        }
        AgentHandoffMenuItems(session: session, summary: summary)
        Divider()
        Button("Reveal Transcript in Finder", systemImage: "folder") {
            session.revealAgentTranscript(summary)
        }
        Button("Copy Session ID", systemImage: "doc.on.doc") {
            session.copyAgentSessionID(summary)
        }
        Button("Open Project Folder", systemImage: "macwindow.badge.plus") {
            session.openAgentProjectFolder(summary)
        }
        .disabled(summary.projectPath == nil)
    }
}

/// The navigator's agent filter: "All" and one agent mark for each agent
/// (the name is the tooltip and the accessibility label), so every agent fits
/// a narrow sidebar. A menu picker with the same "Agent" label is the
/// fallback when even the marks do not fit. Both are keyboard reachable.
private struct AgentHistoryProviderFilterControl: View {
    @Binding var selection: AgentHistoryProviderFilter

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RafuSegmentedPicker(
                items: AgentHistoryProviderFilter.allCases, selection: $selection,
                fillsWidth: true,
                image: { filter in
                    filter.provider.map { AnyView(AgentIconView(cli: $0.cli, size: 15)) }
                }
            ) { $0.title }
            .accessibilityLabel("Agent")
            Picker("Agent", selection: $selection) {
                ForEach(AgentHistoryProviderFilter.allCases, id: \.self) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Agent")
        }
    }
}

extension AgentHistoryProviderFilter {
    /// The one agent of a filter; `nil` for All.
    fileprivate var provider: AgentHistoryProvider? {
        switch self {
        case .all: nil
        case .claudeCode: .claudeCode
        case .codex: .codex
        case .antigravity: .antigravity
        case .grokBuild: .grokBuild
        }
    }
}
