import AppKit
import RafuCore
import SwiftUI

/// The Agents pane of the Navigator: each agent CLI with its state, the
/// account profiles below Claude Code and Codex, each agent's Setup, the
/// agent sessions that run in this window, and the account folders found
/// on this Mac. It is the one place for agents; nothing here sends the
/// person to Settings.
///
/// Showing the pane starts no process except the agent check that the
/// shared store already runs (at most once in 10 minutes, or on Check
/// Again), and reads the setup files at most once in 10 minutes. Every write
/// to a provider file goes through its reviewed sheet.
struct AgentsPanelView: View {
    @Bindable var session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme
    @Environment(\.appearsActive) private var appearsActive
    @State private var profileSheets = AgentProfileSheetRouter()
    /// The list cursor. Up and Down move it; Return does the row's primary
    /// action; Right and Left open and close a group.
    @State private var selection: String?
    /// Per window: the open agents, Setup groups and Found group.
    @SceneStorage("agents.expanded") private var storedExpanded = ""
    @AppStorage(AgentProfileEmailPreference.key) private var showsEmail = false
    @AppStorage(AgentsSetupCardPreference.key) private var setupCardDismissed = false

    private var availability: AgentAvailabilityStore { .shared }
    private var profiles: AgentProfilesModel { .shared }
    private var integration: AgentIntegrationStatusStore { .shared }
    private var conductor: ConductorSettingsModel { .shared }
    private var updateCheck: AgentSetupUpdateCheck { .shared }

    /// The review sheets of this window only.
    private var owner: ObjectIdentifier { ObjectIdentifier(session) }

    var body: some View {
        let rows = agentRows
        let isChecking = availability.options == nil
        VStack(spacing: 0) {
            header(rows: rows, isChecking: isChecking)
            if AgentsPanelModel.foundNoAgent(rows: rows, isChecking: isChecking) {
                emptyState
            } else {
                list(rows: rows)
            }
        }
        // Load-bearing per the panel top-alignment rule in AGENTS.md.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await availability.refreshIfStale() }
        .task {
            profiles.checkStale()
            await profiles.scanFoundFolders()
            await profiles.refreshInstalled()
        }
        .task { await integration.refreshIfStale() }
        // The rings in the rows read the usage pipeline. One read when the data
        // is old (the same open-time rule as the notch); no timer, no process.
        .task { _ = NotchCompanionModel.shared.refreshUsage() }
        .onChange(of: profiles.pendingCreateRequest, initial: true) { _, requested in
            // The palette's "New Agent Profile…" asks the key window.
            guard requested, appearsActive else { return }
            profiles.pendingCreateRequest = false
            profileSheets.openCreate()
        }
        .onChange(of: AgentConnectNoticeStore.shared.connectRequest, initial: true) {
            // Connect… in a terminal's setup notice, or the palette.
            if let cli = AgentConnectNoticeStore.shared.takeConnectRequest(owner: owner) {
                connectFromCard(cli)
            }
        }
        .onChange(of: AgentSetupUpdateCheck.shared.reviewAllRequest, initial: true) {
            // Review… in the alert after an app update.
            if let clis = AgentSetupUpdateCheck.shared.takeReviewAllRequest(owner: owner) {
                integration.reviewAll(clis, owner: owner)
            }
        }
        .agentProfileSheets(profileSheets)
        .background { setupSheetHost }
        .background { answersSheetHost }
    }

    // MARK: - Data

    private var agentRows: [AgentsPanelModel.AgentRow] {
        var counts: [AgentProfileKind: Int] = [:]
        for kind in AgentProfileKind.allCases {
            counts[kind] = profiles.store.profiles(of: kind).count
        }
        var states: [ConductorCLIID: AgentSetupState] = [:]
        for cli in ConductorCLIID.allCases {
            states[cli] = integration.state(for: cli)
        }
        return AgentsPanelModel.agentRows(
            options: availability.options, profileCounts: counts, setupStates: states)
    }

    private var runningInputs: [AgentsPanelModel.RunningInput] {
        session.terminal.sessions.compactMap { controller in
            guard controller.hasLiveProcess, let cli = controller.resolvedAgentProvider else {
                return nil
            }
            return AgentsPanelModel.RunningInput(
                sessionID: controller.id, title: controller.displayName, cli: cli,
                needsAttention: TerminalSessionPresentation.needsAttention(controller.status),
                isProducingOutput: controller.isProducingOutput,
                profileName: controller.agentProfileName)
        }
    }

    private var expanded: Set<String> { AgentsPanelModel.expandedIDs(fromStored: storedExpanded) }

    private func expansion(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { open in
                var ids = expanded
                if open { ids.insert(id) } else { ids.remove(id) }
                storedExpanded = AgentsPanelModel.stored(ids)
            })
    }

    /// The agents of the notice after an update that still need a
    /// connection, with the words of each line.
    private var updateCardLines: [(cli: ConductorCLIID, text: String)] {
        updateCheck.cardAgents.compactMap { cli in
            guard integration.state(for: cli)?.isOpenNeed == true else { return nil }
            let pieces = AgentSetupPiece.all.compactMap { integration.pieceState($0, for: cli) }
            return (
                cli,
                AgentSetupUpdatePolicy.cardLine(
                    cli, pieces: pieces, otherCopyName: updateCheck.cardOtherCopy[cli])
            )
        }
    }

    private var setupCardNeeds: [(cli: ConductorCLIID, pieces: [AgentSetupPiece])] {
        guard !setupCardDismissed, let options = availability.options else { return [] }
        let installed = options.filter { $0.installedExecutableURL != nil }.map(\.id)
        return integration.openNeeds(installed: installed).map {
            (cli: $0, pieces: integration.openPieces(for: $0))
        }
    }

    // MARK: - Header

    private func header(rows: [AgentsPanelModel.AgentRow], isChecking: Bool) -> some View {
        RafuUtilityPanelHeader(
            title: "Agents",
            context: {
                Text(AgentsPanelModel.contextLine(rows: rows, isChecking: isChecking))
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
            },
            actions: {
                Button {
                    checkAgain()
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(RafuIconButtonStyle(size: 24))
                .disabled(isChecking)
                .help("Check installed agent CLIs and their setup again")
                .accessibilityLabel("Check Again")
                Button {
                    profileSheets.openCreate()
                } label: {
                    Label("New Profile…", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(RafuIconButtonStyle(size: 24))
                .help("New account profile for Claude Code or Codex")
                .accessibilityLabel("New Profile")
                moreMenu
            }
        )
    }

    private var moreMenu: some View {
        Menu {
            // No key equivalent here: ⌘⇧A belongs to the app command, and a
            // second registration in a pane menu could fire twice.
            Button("New Agent Terminal…") { session.presentAgentTerminalSheet() }
                .disabled(session.descriptor == nil)
            Divider()
            Button("Check All Profiles") { profiles.checkAll() }
            Button("Look for Launcher Scripts") {
                expansion(AgentsPanelModel.foundExpansionID).wrappedValue = true
                Task { await profiles.scanLaunchers() }
            }
            .disabled(profiles.launcherScanState == .scanning)
            Button("Show Found Folders") {
                expansion(AgentsPanelModel.foundExpansionID).wrappedValue = true
                Task { await profiles.scanFoundFolders() }
            }
            Divider()
            Button("Show Setup Notices Again") {
                setupCardDismissed = false
                AgentConnectNoticeStore.shared.resetShown()
            }
            .disabled(!setupCardDismissed && !AgentConnectNoticeStore.shared.hasShownKeys)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More agent actions")
        .accessibilityLabel("More agent actions")
    }

    private func checkAgain() {
        Task { await availability.refresh() }
        Task { await integration.refresh() }
        Task { await profiles.refreshInstalled() }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        RafuPanelEmptyState(
            icon: AgentSymbols.agentTerminal,
            title: "No Agents Found",
            message: "Rafu found no agent CLI on this Mac. Install one, then select Check Again.",
            compact: true
        ) {
            Button("Check Again") { checkAgain() }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - List

    private func list(rows: [AgentsPanelModel.AgentRow]) -> some View {
        let running = AgentsPanelModel.runningRows(runningInputs)
        let updateLines = updateCardLines
        // The update card replaces the first-run card while it shows.
        let needs = updateLines.isEmpty ? setupCardNeeds : []
        return List(selection: $selection) {
            if !updateLines.isEmpty {
                AgentSetupUpdateCard(
                    lines: updateLines, isBusy: integration.isBusy,
                    update: { connectFromCard($0) },
                    reviewAll: { integration.reviewAll(updateLines.map(\.cli), owner: owner) },
                    dismiss: { updateCheck.dismissCard() }
                )
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            if !needs.isEmpty {
                AgentsFirstRunCard(
                    needs: needs, isBusy: integration.isBusy,
                    connect: { connectFromCard($0) },
                    dismiss: { setupCardDismissed = true }
                )
                .listRowSeparator(.hidden)
                .selectionDisabled()
            }
            if !running.rows.isEmpty {
                Section {
                    ForEach(running.rows) { row in
                        AgentRunningListRow(row: row)
                            .simultaneousGesture(
                                TapGesture(count: 2).onEnded {
                                    session.revealTerminalSession(row.sessionID)
                                }
                            )
                            .tag(AgentsPanelSelection.running(row.sessionID).tag)
                            .contextMenu {
                                Button("Show") { session.revealTerminalSession(row.sessionID) }
                            }
                            .accessibilityAction { session.revealTerminalSession(row.sessionID) }
                    }
                    if running.more > 0 {
                        Button("Show All in Terminals") { session.showNavigator(.terminals) }
                            .buttonStyle(.link)
                            .font(.rafu(.caption))
                            .selectionDisabled()
                    }
                } header: {
                    Text("Running").rafuListText(.rafu(.subheadline, weight: .semibold))
                }
            }
            Section {
                ForEach(rows) { row in
                    agentEntry(row)
                }
            } header: {
                Text("Agents").rafuListText(.rafu(.subheadline, weight: .semibold))
            }
            if !profiles.foundFolders.isEmpty || !profiles.launchers.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: expansion(AgentsPanelModel.foundExpansionID)) {
                        foundRows
                    } label: {
                        Text("Found on this Mac")
                            .rafuListText()
                            .help(AgentFoundPresentation.foldersHelp)
                    }
                    .tag(AgentsPanelSelection.found.tag)
                }
            }
        }
        .listStyle(.sidebar)
        .rafuSystemButtons()
        .scrollContentBackground(.hidden)
        .background(OverlayScrollerConfigurator(knobStyle: theme.isDark ? .light : .dark))
        .rafuQuietListSelection()
        .onKeyPress(.return) {
            performPrimary(selection, rows: rows) ? .handled : .ignored
        }
        .accessibilityLabel("Agents")
    }

    @ViewBuilder
    private func agentEntry(_ row: AgentsPanelModel.AgentRow) -> some View {
        let tag = AgentsPanelSelection.agent(row.id).tag
        if row.hasChildren {
            DisclosureGroup(isExpanded: expansion(AgentsPanelModel.agentExpansionID(row.id))) {
                agentChildren(row)
            } label: {
                agentRowView(row, isSelected: selection == tag)
            }
            .tag(tag)
        } else {
            agentRowView(row, isSelected: selection == tag)
                .tag(tag)
        }
    }

    private func agentRowView(_ row: AgentsPanelModel.AgentRow, isSelected: Bool) -> some View {
        AgentRosterListRow(
            row: row, isSelected: isSelected,
            hasFolder: session.rootURL != nil,
            hasEnsemble: session.selectedCanvas != nil,
            showsUsage: AgentRowUsage.agentRowShowsRings(
                account: AgentRowUsage.account(for: row.id),
                isExpanded: row.hasChildren
                    && expanded.contains(AgentsPanelModel.agentExpansionID(row.id))),
            actions: rosterActions(row)
        )
        // Each launchable agent row drags onto a board: Claude Code and Codex
        // with the Default account, the others with no account.
        .modifier(
            AgentStartDrag(
                session: session,
                start: row.profileKind.map { .account(kind: $0, profile: nil) } ?? .agent(row.id),
                isEnabled: AgentsPanelModel.ensembleDisabledReason(row: row, hasEnsemble: true)
                    == nil))
    }

    /// The agent row's Start button and Return: on the selected Ensemble
    /// (Claude Code and Codex with the Default account), else in a new
    /// terminal. False when neither can start now.
    private func startPrimary(_ row: AgentsPanelModel.AgentRow) -> Bool {
        switch AgentsPanelModel.primaryStart(
            row: row, hasFolder: session.rootURL != nil,
            hasEnsemble: session.selectedCanvas != nil)
        {
        case .ensemble:
            startOnEnsemble(agent: row)
            return true
        case .terminal:
            startInTerminal(row.id)
            return true
        case nil:
            return false
        }
    }

    @ViewBuilder
    private func agentChildren(_ row: AgentsPanelModel.AgentRow) -> some View {
        if let kind = row.profileKind {
            ForEach(profiles.rows(of: kind)) { profileRow in
                profileEntry(profileRow, agent: row)
            }
            Button("New Profile…") {
                profileSheets.openCreate(AgentProfileCreatePrefill(kind: kind))
            }
            .buttonStyle(.link)
            .font(.rafu(.callout))
            .help(
                "Add an account profile for \(kind.displayName). \(AgentProfileScopeCopy.changes) \(AgentProfileScopeCopy.doesNotChange)"
            )
            .tag(AgentsPanelSelection.newProfile(kind).tag)
        }
        DisclosureGroup(isExpanded: expansion(AgentsPanelModel.setupExpansionID(row.id))) {
            AgentSetupRows(
                cli: row.id, option: availability.option(for: row.id), owner: owner,
                integration: integration, conductor: conductor)
        } label: {
            setupLabel(row)
        }
        .tag(AgentsPanelSelection.setup(row.id).tag)
    }

    private func setupLabel(_ row: AgentsPanelModel.AgentRow) -> some View {
        HStack(spacing: RafuMetrics.space2) {
            Text("Setup").rafuListText()
            Spacer(minLength: RafuMetrics.space1)
            if let state = row.setupState {
                HStack(spacing: 4) {
                    Image(systemName: AgentSetupPresentation.symbol(state))
                        .accessibilityHidden(true)
                    Text(AgentSetupPresentation.word(state))
                }
                .font(.rafu(.caption))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize()
            }
            AgentSetupHelpButton(cli: row.id)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            ["\(row.launcher.displayName) setup", row.setupState.map(AgentSetupPresentation.word)]
                .compactMap { $0 }.joined(separator: ", "))
    }

    private func profileEntry(
        _ profileRow: AgentProfilesModel.Row, agent: AgentsPanelModel.AgentRow
    )
        -> some View
    {
        let state = profiles.state(of: profileRow)
        let tag = AgentsPanelSelection.profile(profileRow.id).tag
        let reveals = selection == tag
        let ensembleReason = profileEnsembleReason(profileRow, state: state, agent: agent)
        let startReason = AgentsPanelModel.profileStartDisabledReason(
            row: agent, hasFolder: session.rootURL != nil, status: state.status?.state)
        return AgentProfileListRow(isSelected: reveals) { showsButton in
            AgentRowUsageReader(
                account: .agent(profileRow.kind, profileID: profileRow.profile?.id)
            ) { usage in
                HStack(spacing: RafuMetrics.space1) {
                    AgentProfileRow(
                        name: profileRow.name, kind: profileRow.kind, icon: profileRow.icon,
                        folderPath: profileSheets.folder(of: profileRow), state: state,
                        email: showsEmail ? state.status?.email : nil,
                        expectedSignIn: profileRow.profile?.expectedSignIn, home: profiles.home,
                        style: .compact, showsPrimaryAction: showsButton, usage: usage,
                        perform: { profileSheets.perform($0, on: profileRow) })
                    AgentProfileStartButton(name: profileRow.name, reason: ensembleReason) {
                        startOnEnsemble(profileRow)
                    }
                }
            }
        }
        .modifier(
            AgentStartDrag(
                session: session,
                start: .account(kind: profileRow.kind, profile: profileRow.profile),
                isEnabled: AgentsPanelModel.profileEnsembleReason(
                    agent: agent, hasEnsemble: true, status: state.status?.state) == nil)
        )
        .tag(tag)
        .contextMenu {
            Button("Start in Terminal") { startInTerminal(agent.id, profile: profileRow.profile) }
                .disabled(startReason != nil)
            Button("Start on Ensemble") { startOnEnsemble(profileRow) }
                .disabled(ensembleReason != nil)
            Divider()
            ForEach(profileMenuActions(profileRow), id: \.self) { action in
                if action == .remove {
                    Divider()
                    Button(action.menuTitle, role: .destructive) {
                        profileSheets.perform(action, on: profileRow)
                    }
                } else {
                    Button(action.menuTitle) { profileSheets.perform(action, on: profileRow) }
                }
            }
        }
        .accessibilityActions {
            if startReason == nil {
                Button("Start in Terminal") {
                    startInTerminal(agent.id, profile: profileRow.profile)
                }
            }
            if ensembleReason == nil {
                Button("Start on Ensemble") { startOnEnsemble(profileRow) }
            }
            ForEach(profileMenuActions(profileRow), id: \.self) { action in
                Button(action.menuTitle) { profileSheets.perform(action, on: profileRow) }
            }
        }
    }

    private func profileMenuActions(_ row: AgentProfilesModel.Row) -> [AgentProfileRowAction] {
        [.check]
            + (row.profile == nil
                ? AgentProfileRowAction.defaultMenu : AgentProfileRowAction.profileMenu)
    }

    @ViewBuilder
    private var foundRows: some View {
        ForEach(profiles.foundFolders, id: \.folderName) { candidate in
            AgentFoundFolderRow(candidate: candidate) {
                profileSheets.openCreate(
                    AgentProfileCreatePrefill(
                        kind: candidate.kind, name: candidate.suggestedName,
                        existingFolder: profiles.home + "/" + candidate.folderName))
            }
            .tag(AgentsPanelSelection.foundItem("folder." + candidate.folderName).tag)
        }
        ForEach(profiles.launchers) { launcher in
            AgentLauncherScriptRow(
                launcher: launcher, home: profiles.home, isAdded: profiles.isAdded(launcher)
            ) {
                guard let folder = launcher.folder else { return }
                profileSheets.openCreate(
                    AgentProfileCreatePrefill(
                        kind: launcher.kind, name: launcher.suggestedName, existingFolder: folder))
            }
            .tag(AgentsPanelSelection.foundItem("launcher." + launcher.fileName).tag)
        }
    }

    // MARK: - Sheets of setup (this window only)

    private var setupSheetHost: some View {
        Color.clear
            .sheet(
                item: Binding(
                    get: { integration.pendingOwner == owner ? integration.pending : nil },
                    set: { if $0 == nil, integration.pending != nil { integration.cancelReview() } }
                )
            ) { change in
                AgentSetupReviewSheet(
                    change: change, isBusy: integration.isBusy,
                    onCancel: { integration.cancelReview() },
                    onConfirm: { integration.apply() })
            }
    }

    private var answersSheetHost: some View {
        Color.clear
            .sheet(
                item: Binding(
                    get: { integration.pendingOwner == owner ? integration.pendingAnswers : nil },
                    set: {
                        if $0 == nil, integration.pendingAnswers != nil {
                            integration.cancelReview()
                        }
                    })
            ) { change in
                AgentHookReviewSheet(
                    change: change, isBusy: integration.isBusy,
                    onCancel: { integration.cancelReview() },
                    onConfirm: { integration.applyAnswers() })
            }
    }

    // MARK: - Actions

    private func rosterActions(_ row: AgentsPanelModel.AgentRow) -> AgentRosterListRow.Actions {
        AgentRosterListRow.Actions(
            startPrimary: { _ = startPrimary(row) },
            startInTerminal: { startInTerminal(row.id) },
            startOnEnsemble: { startOnEnsemble(agent: row) },
            startWithOptions: { session.presentAgentTerminalSheet(agent: row.id) },
            signIn: row.profileKind.map { kind in
                {
                    profileSheets.perform(
                        .signIn, on: AgentProfilesModel.Row(target: .default(kind)))
                }
            },
            checkAgain: { checkAgain() },
            showSetup: {
                expansion(AgentsPanelModel.agentExpansionID(row.id)).wrappedValue = true
                expansion(AgentsPanelModel.setupExpansionID(row.id)).wrappedValue = true
                selection = AgentsPanelSelection.setup(row.id).tag
            },
            isEnabled: conductor.binding(for: row.id),
            executablePath: availability.option(for: row.id)?.installedExecutableURL?.path)
    }

    /// A new Agent Terminal in this workspace, with the default account or
    /// with `profile`. Only a ready agent reaches it.
    private func startInTerminal(_ cli: ConductorCLIID, profile: AgentProfile? = nil) {
        guard let option = availability.option(for: cli) else { return }
        session.startAgentTerminal(option, profile: profile)
    }

    /// One new terminal node on the selected Ensemble, started at once with
    /// this account. The person's action is the consent.
    private func startOnEnsemble(_ row: AgentProfilesModel.Row) {
        guard let board = session.selectedCanvas else { return }
        CanvasAgentProfiles.shared.addAgentNode(
            kind: row.kind, profile: row.profile, board: board, session: session)
    }

    /// One new terminal node on the selected Ensemble for an agent row:
    /// Claude Code and Codex with the Default account, every other agent
    /// with no account.
    private func startOnEnsemble(agent row: AgentsPanelModel.AgentRow) {
        if let kind = row.profileKind {
            startOnEnsemble(AgentProfilesModel.Row(target: .default(kind)))
            return
        }
        guard let board = session.selectedCanvas else { return }
        CanvasAgentProfiles.shared.addAgentNode(cli: row.id, board: board, session: session)
    }

    private func profileEnsembleReason(
        _ row: AgentProfilesModel.Row, state: AgentProfileCheckState,
        agent: AgentsPanelModel.AgentRow
    ) -> String? {
        AgentsPanelModel.profileEnsembleReason(
            agent: agent, hasEnsemble: session.selectedCanvas != nil, status: state.status?.state)
    }

    private func connectFromCard(_ cli: ConductorCLIID) {
        expansion(AgentsPanelModel.agentExpansionID(cli)).wrappedValue = true
        expansion(AgentsPanelModel.setupExpansionID(cli)).wrappedValue = true
        selection = AgentsPanelSelection.setup(cli).tag
        integration.prepare(cli, removing: false, owner: owner)
    }

    /// Return on the selected row. Returns false when the row has none.
    private func performPrimary(_ tag: String?, rows: [AgentsPanelModel.AgentRow]) -> Bool {
        guard let tag, let target = AgentsPanelSelection(tag: tag) else { return false }
        switch target {
        case .agent(let cli):
            guard let row = rows.first(where: { $0.id == cli }) else { return false }
            return startPrimary(row)
        case .profile(let id):
            guard let row = profiles.allRows.first(where: { $0.id == id }),
                let agent = rows.first(where: { $0.profileKind == row.kind })
            else { return false }
            let state = profiles.state(of: row)
            switch AgentsPanelModel.profileReturn(
                ensembleReason: profileEnsembleReason(row, state: state, agent: agent))
            {
            case .startOnEnsemble:
                startOnEnsemble(row)
            case .rowAction:
                profileSheets.perform(AgentProfileRow.primaryAction(for: state), on: row)
            }
            return true
        case .newProfile(let kind):
            profileSheets.openCreate(AgentProfileCreatePrefill(kind: kind))
            return true
        case .setup(let cli):
            let binding = expansion(AgentsPanelModel.setupExpansionID(cli))
            binding.wrappedValue.toggle()
            return true
        case .running(let id):
            session.revealTerminalSession(id)
            return true
        case .found, .foundItem:
            return false
        }
    }
}

/// The list tags of the Agents pane, as strings for `List(selection:)`.
enum AgentsPanelSelection: Equatable {
    case agent(ConductorCLIID)
    case profile(String)
    case newProfile(AgentProfileKind)
    case setup(ConductorCLIID)
    case running(UUID)
    case found
    case foundItem(String)

    var tag: String {
        switch self {
        case .agent(let cli): "agent:\(cli.rawValue)"
        case .profile(let id): "profile:\(id)"
        case .newProfile(let kind): "new-profile:\(kind.rawValue)"
        case .setup(let cli): "setup:\(cli.rawValue)"
        case .running(let id): "running:\(id.uuidString)"
        case .found: "found"
        case .foundItem(let id): "found:\(id)"
        }
    }

    init?(tag: String) {
        let parts = tag.split(separator: ":", maxSplits: 1).map(String.init)
        let value = parts.count == 2 ? parts[1] : ""
        switch parts.first {
        case "agent":
            guard let cli = ConductorCLIID(rawValue: value) else { return nil }
            self = .agent(cli)
        case "profile": self = .profile(value)
        case "new-profile":
            guard let kind = AgentProfileKind(rawValue: value) else { return nil }
            self = .newProfile(kind)
        case "setup":
            guard let cli = ConductorCLIID(rawValue: value) else { return nil }
            self = .setup(cli)
        case "running":
            guard let id = UUID(uuidString: value) else { return nil }
            self = .running(id)
        case "found": self = value.isEmpty ? .found : .foundItem(value)
        default: return nil
        }
    }
}

/// One agent row: the shared roster row, and at the trailing edge (on
/// hover, on selection, and always for VoiceOver) its main control. Each
/// action is also in the context menu and is an accessibility action.
private struct AgentRosterListRow: View {
    struct Actions {
        /// The Start button's main click: on the selected Ensemble, else in
        /// a new terminal (`AgentsPanelModel.primaryStart`).
        let startPrimary: () -> Void
        let startInTerminal: () -> Void
        let startOnEnsemble: () -> Void
        let startWithOptions: () -> Void
        /// Claude Code and Codex only: the Default account's sign-in sheet.
        let signIn: (() -> Void)?
        let checkAgain: () -> Void
        let showSetup: () -> Void
        let isEnabled: Binding<Bool>
        let executablePath: String?
    }

    let row: AgentsPanelModel.AgentRow
    let isSelected: Bool
    let hasFolder: Bool
    let hasEnsemble: Bool
    /// False while the open row hands its rings to the Default child.
    let showsUsage: Bool
    let actions: Actions

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var isHovering = false

    private var revealsControl: Bool { isHovering || isSelected || voiceOver }
    private var startReason: String? {
        AgentsPanelModel.startDisabledReason(row: row, hasFolder: hasFolder)
    }
    private var ensembleReason: String? {
        AgentsPanelModel.ensembleDisabledReason(row: row, hasEnsemble: hasEnsemble)
    }
    private var primaryStart: AgentsPanelModel.StartTarget? {
        AgentsPanelModel.primaryStart(row: row, hasFolder: hasFolder, hasEnsemble: hasEnsemble)
    }
    private var isSignedOut: Bool {
        if case .unavailable = row.launcher.state, !row.launcher.isNotInstalled { return true }
        return false
    }

    var body: some View {
        AgentRowUsageReader(account: showsUsage ? AgentRowUsage.account(for: row.id) : nil) {
            usage in
            rowContent(usage: usage)
        }
    }

    private func rowContent(usage: TerminalTitleUsageRingsValue?) -> some View {
        AgentRosterRowContent(
            row: row.launcher, needsSetup: row.needsSetup,
            showsStateWord: !(revealsControl && row.launcher.isLaunchable), usage: usage
        ) {
            // Start is always there; Sign In… shows on hover, on selection
            // and for VoiceOver.
            if row.launcher.isLaunchable || revealsControl { trailingControl }
        }
        .onHover { isHovering = $0 }
        .help(row.tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityValue(usage.map(AgentRowUsage.spokenValue) ?? "")
        .contextMenu { menuItems }
        .accessibilityActions {
            if startReason == nil {
                Button("Start in Terminal", action: actions.startInTerminal)
            }
            if ensembleReason == nil {
                Button("Start on Ensemble", action: actions.startOnEnsemble)
            }
            if isSignedOut, let signIn = actions.signIn {
                Button("Sign In", action: signIn)
            }
            if row.isInstalled { Button("Show Setup", action: actions.showSetup) }
        }
    }

    @ViewBuilder
    private var trailingControl: some View {
        if row.launcher.isLaunchable {
            Menu {
                startItems
            } label: {
                Label("Start", systemImage: "play")
                    .labelStyle(.iconOnly)
            } primaryAction: {
                actions.startPrimary()
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .fixedSize()
            .disabled(primaryStart == nil)
            .help(
                AgentsPanelModel.startHelp(row: row, hasFolder: hasFolder, hasEnsemble: hasEnsemble)
            )
            .accessibilityLabel(
                primaryStart == .ensemble
                    ? "Start \(row.launcher.displayName) on Ensemble"
                    : "Start \(row.launcher.displayName)")
        } else if isSignedOut, let signIn = actions.signIn {
            Button("Sign In…", action: signIn)
                .controlSize(.small)
                .help("Sign in to \(row.launcher.displayName) in a visible terminal.")
        }
    }

    @ViewBuilder
    private var startItems: some View {
        Button("Start in Terminal", action: actions.startInTerminal)
            .disabled(startReason != nil)
            .help(startReason ?? "")
        Button("Start on Ensemble", action: actions.startOnEnsemble)
            .disabled(ensembleReason != nil)
            .help(ensembleReason ?? "")
        Button("Start with Options…", action: actions.startWithOptions)
            .disabled(startReason != nil)
    }

    @ViewBuilder
    private var menuItems: some View {
        if row.launcher.isLaunchable { startItems }
        if isSignedOut, let signIn = actions.signIn {
            Button("Sign In…", action: signIn)
        }
        Divider()
        Button("Check Again", action: actions.checkAgain)
        if row.isInstalled {
            Button("Show Setup", action: actions.showSetup)
            Toggle("Enabled", isOn: actions.isEnabled)
        }
        if let path = actions.executablePath {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }
}

/// A profile row whose Sign In… or Check button shows on hover, on
/// selection, and always for VoiceOver.
private struct AgentProfileListRow<Content: View>: View {
    let isSelected: Bool
    @ViewBuilder let content: (Bool) -> Content

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var isHovering = false

    var body: some View {
        content(isHovering || isSelected || voiceOver)
            .onHover { isHovering = $0 }
    }
}

/// Drags an agent or profile row onto an Ensemble board, where it starts
/// that agent (with that account, for Claude Code and Codex) in a new
/// terminal node at the drop point. The payload holds the agent and the
/// profile id only. Rows that cannot start (agent not ready, signed out) do
/// not drag.
private struct AgentStartDrag: ViewModifier {
    /// What the drag starts.
    enum Start {
        /// Claude Code or Codex with an account (`nil`: the Default account).
        case account(kind: AgentProfileKind, profile: AgentProfile?)
        /// Any other roster agent; it has no accounts.
        case agent(ConductorCLIID)

        var cli: ConductorCLIID {
            switch self {
            case .account(let kind, _): kind.cli
            case .agent(let cli): cli
            }
        }

        var title: String {
            switch self {
            case .account(let kind, let profile):
                "\(kind.displayName) · \(profile?.name ?? "Default")"
            case .agent(let cli): cli.displayName
            }
        }

        var hint: EnsembleDragHint {
            switch self {
            case .account(let kind, let profile): .agentStart(kind: kind, profile: profile?.id)
            case .agent(let cli): .rosterAgentStart(cli: cli)
            }
        }

        var payload: CanvasBoardDragPayload {
            switch self {
            case .account(let kind, let profile): .agentStart(kind: kind, profile: profile?.id)
            case .agent(let cli): .rosterAgentStart(cli: cli)
            }
        }
    }

    let session: WorkspaceSession
    let start: Start
    let isEnabled: Bool

    @State private var dragToken = RafuDragSourceToken()

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .opacity(session.dragInFlight == dragToken ? 0.4 : 1)
                .onDrag(
                    {
                        session.beginDragSourceTracking(dragToken)
                        session.activeEnsembleDragHint = start.hint
                        return start.payload.makeItemProvider()
                    },
                    preview: {
                        RafuDragPreviewLabel(
                            icon: AgentIconView(cli: start.cli, size: 13), title: start.title)
                    }
                )
        } else {
            content
        }
    }
}

/// The always-present play glyph of a profile row: start this account on
/// the selected Ensemble. Disabled with its reason as the help ("Open an
/// Ensemble first", "Sign in first").
private struct AgentProfileStartButton: View {
    let name: String
    let reason: String?
    let start: () -> Void

    var body: some View {
        Button(action: start) {
            Label("Start \(name) on Ensemble", systemImage: "play")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 11))
        .disabled(reason != nil)
        .help(reason.map { "Start on Ensemble: \($0)" } ?? "Start \(name) on this Ensemble")
        .accessibilityLabel("Start \(name) on Ensemble")
    }
}

/// One agent session that runs in this window.
private struct AgentRunningListRow: View {
    let row: AgentsPanelModel.RunningRow
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            AgentIconView(cli: row.cli, size: 16)
                .rafuFrame(width: 18, height: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title).lineLimit(1).truncationMode(.tail)
                // A profile session says its limit in place of the agent name
                // (the title already has it); two lines so it stays readable.
                Text(row.limit ?? row.detail)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(row.limit == nil ? 1 : 2)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: RafuMetrics.space1)
            HStack(spacing: 4) {
                Image(systemName: row.symbol).accessibilityHidden(true)
                Text(row.stateWord).lineLimit(1)
            }
            .font(.rafu(.caption))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
        }
        .help(AgentsPanelModel.runningHelp(row))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
    }
}
