import Foundation
import Observation
import RafuCore

/// Where one Ensemble terminal node is: its board, its card and its
/// workspace. The three keys of `AgentProfileAssignmentStore`.
nonisolated struct CanvasAgentProfilePlace: Hashable, Sendable {
    let board: CanvasID
    let card: CanvasCardID
    let workspace: TerminalGroupWorkspaceKey?
}

/// The account one node uses for one agent kind.
nonisolated enum CanvasAgentAccount: Equatable, Sendable {
    /// The CLI's own default folder.
    case `default`
    case profile(UUID)
    /// The node names a profile that is not in the list any more.
    case missing(UUID)

    /// Two accounts are the same when both are the default, or both name
    /// the same profile id.
    func isSame(as other: CanvasAgentAccount) -> Bool {
        switch (self, other) {
        case (.default, .default): true
        case (.profile(let a), .profile(let b)), (.missing(let a), .missing(let b)),
            (.profile(let a), .missing(let b)), (.missing(let a), .profile(let b)):
            a == b
        default: false
        }
    }
}

/// Agent profiles on the Ensemble: resolution, the launcher's answer, the
/// "profile in use" record and names for agents.
///
/// Everything an agent sees goes through `agentName(_:)`: names only, never
/// a folder, an email or an icon.
@Observable
@MainActor
final class CanvasAgentProfiles {
    static let shared = CanvasAgentProfiles()

    /// Tests set this for one task tree instead of the shared instance.
    @TaskLocal static var override: CanvasAgentProfiles?

    static var current: CanvasAgentProfiles { override ?? shared }

    let assignments: AgentProfileAssignmentStore
    /// The one profile list (`AgentProfileStore.shared` in the app). Read
    /// through, so observation follows the Settings store.
    var profiles: [AgentProfile] { loadProfiles() }
    /// The profile the launcher was last given, per node and kind (`nil` is
    /// the default account). Memory only, so the badge can say "A → B at next
    /// start" while an agent still runs on the old account.
    private(set) var inUse: [InUseKey: UUID?] = [:]
    /// Message links whose two ends use different accounts of one agent kind,
    /// per board. The link bar and the edge label show "Different accounts".
    private(set) var differentAccountLinks: [CanvasID: Set<UUID>] = [:]

    nonisolated struct InUseKey: Hashable, Sendable {
        let board: CanvasID
        let card: CanvasCardID
        let kind: AgentProfileKind
    }

    @ObservationIgnored private let loadProfiles: @MainActor () -> [AgentProfile]
    @ObservationIgnored private let folderExists: @Sendable (String) async -> Bool
    /// The status of a profile before a cross-account question: the Settings
    /// model's result, checked again when it is older than 10 minutes.
    @ObservationIgnored let status: @MainActor (AgentProfile) async -> AgentProfileStatus?

    init(
        assignments: AgentProfileAssignmentStore = AgentProfileAssignmentStore(),
        loadProfiles: @escaping @MainActor () -> [AgentProfile] = {
            AgentProfileStore.shared.profiles
        },
        folderExists: @escaping @Sendable (String) async -> Bool = { path in
            await CanvasAgentProfiles.folderIsPresent(path)
        },
        status: @escaping @MainActor (AgentProfile) async -> AgentProfileStatus? = { profile in
            await CanvasAgentProfiles.settingsStatus(profile)
        }
    ) {
        self.assignments = assignments
        self.loadProfiles = loadProfiles
        self.folderExists = folderExists
        self.status = status
    }

    /// The one status presentation is the Settings model's: its cached
    /// result when fresh, else one check (5 s at most).
    static func settingsStatus(_ profile: AgentProfile) async -> AgentProfileStatus? {
        let model = AgentProfilesModel.shared
        let row = AgentProfilesModel.Row(target: .profile(profile))
        if case .checked(let status, let at) = model.state(of: row),
            Date().timeIntervalSince(at) <= AgentProfileChecker.defaultMaximumAge
        {
            return status
        }
        return await model.checkNow(.profile(profile))
    }

    @concurrent
    nonisolated static func folderIsPresent(_ path: String) async -> Bool {
        AgentProfileStore.folderExists(path)
    }

    // MARK: Resolution

    func profile(id: UUID) -> AgentProfile? { profiles.first { $0.id == id } }

    func profiles(of kind: AgentProfileKind) -> [AgentProfile] {
        profiles.filter { $0.kind == kind }
    }

    func resolution(at place: CanvasAgentProfilePlace, kind: AgentProfileKind)
        -> AgentProfileAssignmentStore.Resolution
    {
        assignments.resolve(
            node: place.card, board: place.board, workspace: place.workspace, kind: kind)
    }

    func account(at place: CanvasAgentProfilePlace, kind: AgentProfileKind)
        -> CanvasAgentAccount
    {
        guard let id = resolution(at: place, kind: kind).profileID else { return .default }
        return profile(id: id) == nil ? .missing(id) : .profile(id)
    }

    /// The profile name an agent may see for an account: `nil` for the
    /// default account, the name for a profile, and "unavailable" for a
    /// profile that is not there.
    func agentName(_ account: CanvasAgentAccount) -> String? {
        switch account {
        case .default: nil
        case .profile(let id): profile(id: id)?.name ?? Self.unavailableName
        case .missing: Self.unavailableName
        }
    }

    static let unavailableName = "unavailable"

    /// The user's words for an account: "the profile Personal", "the default
    /// account" or "a removed profile".
    func accountWords(_ account: CanvasAgentAccount) -> String {
        switch account {
        case .default: "the default account"
        case .profile(let id):
            profile(id: id).map { "the profile \($0.name)" } ?? "a removed profile"
        case .missing: "a removed profile"
        }
    }

    func folderPresent(_ path: String) async -> Bool { await folderExists(path) }

    // MARK: Launcher answer

    /// The answer to the launcher's `agent_profile` question for one node.
    /// `none` for the default account; `missing` for a profile that is not in
    /// the list or whose folder is not a folder now; else the folder text
    /// exactly as stored, the name, and the remove list (empty when the
    /// profile's switch is off). Records the profile in use for the badge
    /// only when `recordsUse` is true: an attached interactive start. A
    /// question from `claude --version` in a subshell must not change it.
    func answer(
        at place: CanvasAgentProfilePlace, kind: AgentProfileKind, recordsUse: Bool
    ) async -> CanvasBridgeAgentProfile {
        let key = InUseKey(board: place.board, card: place.card, kind: kind)
        guard let id = resolution(at: place, kind: kind).profileID else {
            if recordsUse { inUse[key] = .some(nil) }
            return .defaultAccount
        }
        guard let profile = profile(id: id) else { return .missing }
        guard await folderExists(profile.configDirectory) else { return .missing }
        // The list may have changed while the folder check ran.
        guard let current = self.profile(id: id), current.configDirectory == profile.configDirectory
        else { return .missing }
        if recordsUse { inUse[key] = .some(id) }
        return CanvasBridgeAgentProfile(
            state: .profile, name: current.name, configDirectory: current.configDirectory,
            removes: current.cleansProviderVariables ? kind.removedVariables : [])
    }

    /// The profile the node's running agent got, when the launcher asked.
    func profileInUse(at place: CanvasAgentProfilePlace, kind: AgentProfileKind) -> UUID?? {
        inUse[InUseKey(board: place.board, card: place.card, kind: kind)]
    }

    // MARK: Badge

    /// The badge for a terminal node, or `nil` when each kind uses the
    /// default account and no change waits.
    func badge(
        at place: CanvasAgentProfilePlace, runningKind: AgentProfileKind?,
        home: String = NSHomeDirectory()
    ) -> CanvasAgentProfileBadge? {
        let entries = AgentProfileKind.allCases.map { kind in
            let resolution = resolution(at: place, kind: kind)
            return CanvasAgentProfileBadge.Entry(
                kind: kind, resolution: resolution,
                profile: resolution.profileID.flatMap(profile(id:)),
                inUse: profileInUse(at: place, kind: kind).map { used in
                    used.map { id in
                        profile(id: id)
                            ?? AgentProfile(
                                id: id, kind: kind, name: CanvasAgentProfileBadge.removedText,
                                configDirectory: "")
                    }
                })
        }
        return CanvasAgentProfileBadge.make(entries: entries, runningKind: runningKind, home: home)
    }

    // MARK: Selection

    /// A selection while an agent runs waits for the user's answer here.
    var pendingSwitch: CanvasAgentProfilePendingSwitch?

    /// The account the node would use after `choice` at the node level.
    func account(
        after choice: AgentProfileAssignmentStore.Choice?, at place: CanvasAgentProfilePlace,
        kind: AgentProfileKind
    ) -> CanvasAgentAccount {
        let id: UUID?
        switch choice {
        case .default: id = nil
        case .profile(let value): id = value
        case nil:
            id =
                (assignments.boardChoice(board: place.board, kind: kind)
                ?? assignments.workspaceChoice(workspace: place.workspace, kind: kind))?.profileID
        }
        guard let id else { return .default }
        return profile(id: id) == nil ? .missing(id) : .profile(id)
    }

    /// True while an agent of `kind` is connected in the node.
    func agentRuns(
        _ kind: AgentProfileKind, in card: CanvasCard, session: WorkspaceSession,
        bridge: CanvasLiveBridge = .shared
    ) -> Bool {
        guard case .terminal(let groupID) = card.content,
            let controller = session.terminal.terminalGroup(groupID)?.panes.first?.sessionID
        else { return false }
        return bridge.connectedProvider(controllerID: controller) == kind.rawValue
    }

    /// The agent kind that runs, or last ran, in a terminal node: the
    /// connected provider, else the agent an Ensemble tool started there.
    func runningKind(
        of card: CanvasCard, in session: WorkspaceSession, bridge: CanvasLiveBridge = .shared
    ) -> AgentProfileKind? {
        guard case .terminal(let groupID) = card.content else { return nil }
        var agent = session.terminal.terminalGroup(groupID)?.panes.first?.sessionID.flatMap {
            bridge.connectedProvider(controllerID: $0)
        }
        if agent == nil { agent = CanvasAgentCenter.shared.creator(of: card.id)?.agent }
        if agent == nil { agent = CanvasAgentCenter.shared.launchedAgent(of: card.id) }
        return agent.flatMap(AgentProfileKind.init(rawValue:))
    }

    /// The node's own choice for one kind.
    func selectNode(
        _ choice: AgentProfileAssignmentStore.Choice?, kind: AgentProfileKind,
        card: CanvasCardID, board: CanvasBoardState, session: WorkspaceSession
    ) {
        assignments.setNodeChoice(choice, board: board.id, card: card, kind: kind)
        selectionChanged(in: [board], session: session)
    }

    func selectBoardDefault(
        _ choice: AgentProfileAssignmentStore.Choice?, kind: AgentProfileKind,
        board: CanvasBoardState, session: WorkspaceSession
    ) {
        assignments.setBoardChoice(choice, board: board.id, kind: kind)
        selectionChanged(in: [board], session: session)
    }

    func selectWorkspaceDefault(
        _ choice: AgentProfileAssignmentStore.Choice?, kind: AgentProfileKind,
        session: WorkspaceSession
    ) {
        guard let workspace = session.canvas.workspace else { return }
        assignments.setWorkspaceChoice(choice, workspace: workspace, kind: kind)
        selectionChanged(in: Array(session.canvas.boards.values), session: session)
    }

    /// After a selection change each Live message link is checked for two
    /// accounts of one kind.
    private func selectionChanged(in boards: [CanvasBoardState], session: WorkspaceSession) {
        for board in boards { pauseLinksAcrossAccounts(in: board, session: session) }
    }

    // MARK: Links

    /// The message links of `board` whose two ends run the same agent kind
    /// on different accounts. A Claude Code to Codex link never counts.
    func linksAcrossAccounts(
        in board: CanvasBoardState, session: WorkspaceSession,
        bridge: CanvasLiveBridge = .shared
    ) -> Set<UUID> {
        let workspace = session.canvas.workspace
        var result = Set<UUID>()
        for edge in board.connections where edge.isMessageLink {
            guard let from = board.cards.first(where: { $0.id == edge.from }),
                let to = board.cards.first(where: { $0.id == edge.to }),
                let fromKind = runningKind(of: from, in: session, bridge: bridge),
                let toKind = runningKind(of: to, in: session, bridge: bridge),
                fromKind == toKind
            else { continue }
            let a = account(
                at: .init(board: board.id, card: from.id, workspace: workspace), kind: fromKind)
            let b = account(
                at: .init(board: board.id, card: to.id, workspace: workspace), kind: toKind)
            if !a.isSame(as: b) { result.insert(edge.id) }
        }
        return result
    }

    /// Recomputes the "Different accounts" links of `board` without pausing
    /// any. `terminal_create` uses it after an approved start: the approval
    /// was the user's consent, so that link stays Live.
    func refreshLinks(
        in board: CanvasBoardState, session: WorkspaceSession, bridge: CanvasLiveBridge = .shared
    ) {
        let links = linksAcrossAccounts(in: board, session: session, bridge: bridge)
        if differentAccountLinks[board.id] ?? [] != links {
            differentAccountLinks[board.id] = links.isEmpty ? nil : links
        }
    }

    /// After a selection change: pauses each Live link that now joins two
    /// accounts of one kind, and posts one notice with Resume.
    ///
    /// Known limit: "Different accounts" is evaluated only after a selection
    /// change or `terminal_create`. It is not evaluated again after an agent
    /// relaunch, after a profile is removed in Settings, or after an agent's
    /// `edge_create` followed by `link_set_state` live. Such a link keeps its
    /// state until the next selection change.
    func pauseLinksAcrossAccounts(
        in board: CanvasBoardState, session: WorkspaceSession, bridge: CanvasLiveBridge = .shared
    ) {
        let before = differentAccountLinks[board.id] ?? []
        refreshLinks(in: board, session: session, bridge: bridge)
        let crossing = differentAccountLinks[board.id] ?? []
        let paused = crossing.subtracting(before).filter { bridge.isEnabled($0, in: board) }
        guard !paused.isEmpty else { return }
        for edge in paused { bridge.pause(edge, in: board, cause: .profileChange) }
        guard let first = board.connections.first(where: { paused.contains($0.id) }) else { return }
        let title: (CanvasCardID) -> String = { id in
            board.cards.first { $0.id == id }.map {
                CanvasAgentText.singleLine($0.title, limit: 40)
            }
                ?? "A node"
        }
        let message = Self.pausedNotice(from: title(first.from), to: title(first.to))
        board.showNotice(
            message, tone: .warn,
            action: .init(title: "Resume") { [weak board] in
                guard let board else { return }
                for edge in paused { bridge.resume(edge, in: board, cause: .userResume) }
            })
    }

    static func pausedNotice(from: String, to: String) -> String {
        "Link paused: \(from) and \(to) use different accounts."
    }

    static let differentAccountsText = "Different accounts"

    func hasDifferentAccounts(_ edge: UUID, in board: CanvasID) -> Bool {
        differentAccountLinks[board]?.contains(edge) == true
    }

    // MARK: Pruning

    /// Drops the stored node selections of cards that are not on the board.
    /// Called when a board opens, never at a removal: Edit > Undo brings a
    /// removed node back, and it must keep its profile. The store's cap of
    /// 4,096 node entries bounds the rest.
    func prune(_ board: CanvasBoardState) {
        let cards = Set(board.cards.map(\.id))
        assignments.prune(board: board.id, keeping: cards)
        forgetInUse(board)
    }

    /// Drops only the in-memory "profile in use" record of cards that are
    /// not on the board. The stored selection stays, so Undo of a removal
    /// restores the node with its profile.
    func forgetInUse(_ board: CanvasBoardState) {
        let cards = Set(board.cards.map(\.id))
        inUse = inUse.filter { $0.key.board != board.id || cards.contains($0.key.card) }
    }
}

extension CanvasAgentProfilePlace {
    @MainActor
    init(board: CanvasBoardState, card: CanvasCardID, session: WorkspaceSession) {
        self.init(board: board.id, card: card, workspace: session.canvas.workspace)
    }
}
