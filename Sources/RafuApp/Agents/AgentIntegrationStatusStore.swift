import Foundation
import Observation
import RafuCore

/// The blocking work of the old Cursor CLI entry removal, off the main
/// actor.
nonisolated enum AgentSetupLegacyCursorIO {
    @concurrent
    static func prepare(destination: URL, helper: URL) async -> LegacyCursorHookCleanup.Change? {
        LegacyCursorHookCleanup.prepare(destination: destination, helper: helper)
    }

    /// `nil` on success, else the failure.
    @concurrent
    static func apply(_ change: LegacyCursorHookCleanup.Change) async
        -> AgentHookConfigurationError?
    {
        do {
            try LegacyCursorHookCleanup.apply(change)
            return nil
        } catch let error as AgentHookConfigurationError {
            return error
        } catch {
            return .fileSystemFailure
        }
    }
}

/// The setup pieces of one agent that Rafu can connect. Connect does all of
/// them in one reviewed change; the status word covers all of them.
nonisolated struct AgentSetupTarget: Equatable, Sendable {
    let cli: ConductorCLIID
    /// Rafu's activity hooks in the agent's own configuration file.
    let hookProvider: AgentHookProvider?
    /// Rafu's skills in the agent's own skills folder.
    let skillDestination: ConductorSkillDestination?
    /// Rafu's tool entry in `~/.gemini/config/mcp_config.json` (Antigravity)
    /// or in `~/.grok/config.toml` (Grok Build).
    let hasToolEntry: Bool

    /// `nil` for an agent with nothing to connect. Claude Code and Codex get
    /// Rafu's tools at each Ensemble start, so they have no tool entry.
    /// Grok Build reads Rafu's skills from the Claude Code skills folder, so
    /// Rafu writes no second copy (two copies give "the name belongs to more
    /// than one skill").
    static func target(for cli: ConductorCLIID) -> AgentSetupTarget? {
        switch cli {
        case .claudeCode:
            AgentSetupTarget(
                cli: cli, hookProvider: .claude, skillDestination: .claudeCode,
                hasToolEntry: false)
        case .codex:
            AgentSetupTarget(
                cli: cli, hookProvider: .codex, skillDestination: .codex, hasToolEntry: false)
        case .grokBuild:
            AgentSetupTarget(
                cli: cli, hookProvider: .grok, skillDestination: nil, hasToolEntry: true)
        case .antigravity:
            AgentSetupTarget(
                cli: cli, hookProvider: .agy, skillDestination: .antigravity, hasToolEntry: true)
        case .openCode, .cline, .kimi, .geminiCLI:
            nil
        }
    }

    /// The words of the pieces, for the review and the first-run card.
    var pieceNames: [String] {
        var names: [String] = []
        if hookProvider != nil { names.append(AgentSetupPiece.activity.title) }
        if hasToolEntry { names.append(AgentSetupPiece.tools.title) }
        if skillDestination != nil { names.append(AgentSetupPiece.skills.title) }
        return names
    }
}

nonisolated enum AgentSetupPiece: Equatable, Hashable, Sendable {
    case activity
    case tools
    case skills

    var title: String {
        switch self {
        case .activity: "Activity"
        case .tools: "Rafu tools"
        case .skills: "Skills"
        }
    }
}

/// The state of one piece.
nonisolated enum AgentSetupPieceState: Equatable, Sendable {
    case checking
    case missing
    case inPlace
    /// In place for an older Rafu (moved app, older skill files), or Rafu
    /// could not read it.
    case outdated
}

/// One agent's setup state: the word on its Setup row and the first-run card.
nonisolated enum AgentSetupState: Equatable, Sendable {
    case checking
    case notConnected
    /// Some pieces are in place, or one is for an older Rafu.
    case needsUpdate
    case connected
    /// Connected, and a live session sends activity.
    case receiving

    /// "Connected" only when every piece is in place.
    static func combine(_ pieces: [AgentSetupPieceState], receiving: Bool = false) -> Self {
        if pieces.isEmpty { return .connected }
        if pieces.contains(.checking) { return .checking }
        if pieces.allSatisfy({ $0 == .inPlace }) { return receiving ? .receiving : .connected }
        if pieces.allSatisfy({ $0 == .missing }) { return .notConnected }
        return .needsUpdate
    }

    /// An open need: the agent is not fully connected.
    var isOpenNeed: Bool { self == .notConnected || self == .needsUpdate }

    /// True when Disconnect has something to remove.
    var hasSomethingConnected: Bool {
        self == .connected || self == .receiving || self == .needsUpdate
    }
}

/// The skill part of one agent, file by file.
nonisolated enum AgentSkillReadState: Equatable, Sendable {
    case plans([ConductorSkillInstallPlan])
    case unreadable(String)

    var pieceState: AgentSetupPieceState {
        switch self {
        case .unreadable: .outdated
        case .plans(let plans):
            if plans.allSatisfy(\.isInPlace) {
                .inPlace
            } else if plans.allSatisfy(\.isAbsent) {
                .missing
            } else {
                .outdated
            }
        }
    }
}

/// One reviewed Connect or Disconnect of an agent. Writes happen only in
/// `AgentIntegrationStatusStore.apply()`, after the person confirms.
nonisolated struct AgentSetupChange: Identifiable, Sendable {
    let id = UUID()
    let cli: ConductorCLIID
    let removing: Bool
    /// The hooks change, when it is not a no-op.
    let hooks: AgentHookChange?
    /// The Antigravity tool entry change, when it is not a no-op.
    let tools: AntigravityToolServerConfiguration.Change?
    /// The Grok Build tool entry change, when it is not a no-op.
    var grokTools: GrokToolServerConfiguration.Change? = nil
    /// Connect: the skills Rafu writes. Disconnect: the skills that stay.
    let skills: [ConductorSkillInstallPlan]
    /// Grok Build Connect only: the removal of Rafu's old Cursor CLI entries
    /// from `~/.cursor/hooks.json`, when there are any.
    var legacyCursor: LegacyCursorHookCleanup.Change? = nil

    var displayName: String { cli.displayName }

    /// The change writes a tool entry (Antigravity or Grok Build).
    var hasToolChange: Bool { tools != nil || grokTools != nil }
}

/// One app-wide owner of agent setup: activity hooks, the Antigravity tool
/// entry, and Rafu's skills for each agent, and the opt-in answer hook of
/// Claude Code. The Agents pane of each window reads it, so a Connect in one
/// window updates the rows of every window.
///
/// Every write is two steps: `prepare` reads the files and builds a reviewed
/// change; only `apply`, after the person confirms the sheet, writes. File
/// work runs off the main actor. A review sheet shows in the one window
/// that asked for it (`pendingOwner`).
@Observable
@MainActor
final class AgentIntegrationStatusStore {
    static let shared = AgentIntegrationStatusStore(memory: .standard)

    typealias CatalogsProvider = @MainActor () throws -> [ConductorBundledSkillCatalog]

    /// The same age as the agent and profile checks.
    static let defaultMaximumAge: TimeInterval = 600

    let hooks: AgentHookSetupModel
    /// The Antigravity tool entry.
    let tools: AntigravityToolServerSetupModel
    /// The Grok Build tool entry.
    let grokTools: GrokToolServerSetupModel

    /// The cached state of the tool entry of `cli`, `nil` for an agent with
    /// no tool entry (or no agent).
    func toolStatus(for cli: ConductorCLIID?) -> AntigravityToolServerSetupModel.Status? {
        switch cli {
        case .antigravity: tools.status
        case .grokBuild: grokTools.status
        default: nil
        }
    }

    private(set) var skills: [ConductorCLIID: AgentSkillReadState] = [:]
    /// The combined change waiting for review.
    private(set) var pending: AgentSetupChange?
    /// The answer hook change waiting for review.
    private(set) var pendingAnswers: AgentHookChange?
    /// The window that asked for the review that waits.
    private(set) var pendingOwner: ObjectIdentifier?
    private(set) var isWorking = false
    private(set) var messages: [ConductorCLIID: String] = [:]
    /// The last answers message, with the provider it is about.
    private(set) var answersMessages: [AgentHookProvider: String] = [:]
    /// Claude Code's answers message.
    var answersMessage: String? { answersMessages[.claude] }

    func answersMessage(for provider: AgentHookProvider) -> String? {
        answersMessages[provider]
    }
    private(set) var checkedAt: Date?
    /// The agents that "Review All…" still reviews, in order. The review of
    /// the first one is open (or is being built).
    private(set) var reviewQueue: [ConductorCLIID] = []
    /// True while "Review All…" runs: a write, a no-op or a failure goes on
    /// to the next agent; Cancel stops the sequence.
    private(set) var isReviewingAll = false

    @ObservationIgnored private let activityStore: AgentActivityStore
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let bundledHelper: URL?
    @ObservationIgnored private let cliPath: String
    @ObservationIgnored private let catalogsProvider: CatalogsProvider
    @ObservationIgnored private var catalogs: [ConductorBundledSkillCatalog]?
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let maximumAge: TimeInterval
    @ObservationIgnored private var isRefreshing = false
    /// The "was connected" list of the notice after an update. `nil` in
    /// tests that do not check it.
    @ObservationIgnored private let memory: AgentSetupMemory?
    @ObservationIgnored private var queueOwner: ObjectIdentifier?

    init(
        activityStore: AgentActivityStore = .shared,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundledHelper: URL? = AgentHookSetupModel.defaultBundledHelper,
        cliURL: URL = CLIInstaller().source,
        identity: RafuAppIdentity = .current,
        catalogsProvider: @escaping CatalogsProvider = {
            try ConductorBundledSkillCatalog.bundledSkills()
        },
        now: @escaping @MainActor () -> Date = { Date() },
        maximumAge: TimeInterval = AgentIntegrationStatusStore.defaultMaximumAge,
        memory: AgentSetupMemory? = nil
    ) {
        self.memory = memory
        self.activityStore = activityStore
        self.home = home
        self.bundledHelper = bundledHelper
        self.cliPath = cliURL.path
        self.catalogsProvider = catalogsProvider
        self.now = now
        self.maximumAge = maximumAge
        hooks = AgentHookSetupModel(
            store: activityStore, home: home, environment: environment,
            bundledHelper: bundledHelper, identity: identity)
        tools = AntigravityToolServerSetupModel(home: home, cliURL: cliURL, identity: identity)
        grokTools = GrokToolServerSetupModel(
            home: home, environment: environment, cliURL: cliURL, identity: identity)
    }

    /// One change at a time, also across windows.
    var isBusy: Bool { isWorking || hooks.isBusy || tools.isBusy }

    // MARK: - State

    func pieceState(_ piece: AgentSetupPiece, for cli: ConductorCLIID) -> AgentSetupPieceState? {
        guard let target = AgentSetupTarget.target(for: cli) else { return nil }
        switch piece {
        case .activity:
            guard let provider = target.hookProvider else { return nil }
            switch hooks.status(for: provider) {
            case .unknown: return .checking
            case .notConnected: return .missing
            case .connected, .receiving:
                return hooks.isActivityOutdated(provider) ? .outdated : .inPlace
            }
        case .tools:
            guard target.hasToolEntry, let status = toolStatus(for: cli) else { return nil }
            switch status {
            case .unknown: return .checking
            case .notConnected: return .missing
            case .connected: return .inPlace
            case .stale: return .outdated
            }
        case .skills:
            guard target.skillDestination != nil else { return nil }
            return skills[cli]?.pieceState ?? .checking
        }
    }

    /// `nil` for an agent with nothing to connect.
    func state(for cli: ConductorCLIID) -> AgentSetupState? {
        guard let target = AgentSetupTarget.target(for: cli) else { return nil }
        let pieces = [AgentSetupPiece.activity, .tools, .skills].compactMap {
            pieceState($0, for: cli)
        }
        let receiving = target.hookProvider.map { hooks.status(for: $0) == .receiving } ?? false
        return AgentSetupState.combine(pieces, receiving: receiving)
    }

    /// The pieces of `cli` that are not in place, for the first-run card.
    func openPieces(for cli: ConductorCLIID) -> [AgentSetupPiece] {
        [AgentSetupPiece.activity, .tools, .skills].filter {
            guard let state = pieceState($0, for: cli) else { return false }
            return state == .missing || state == .outdated
        }
    }

    /// The agents among `installed` that have an open need, in roster order.
    func openNeeds(installed: [ConductorCLIID]) -> [ConductorCLIID] {
        installed.filter { state(for: $0)?.isOpenNeed == true }
    }

    /// The line under the Setup group, until the next action.
    func message(for cli: ConductorCLIID) -> String? {
        if let message = messages[cli] { return message }
        if hooks.message == AgentHookSetupModel.helperRefreshFailure,
            pieceState(.activity, for: cli) == .inPlace
        {
            return hooks.message
        }
        return nil
    }

    // MARK: - Reads

    /// Reads every file when the last read is missing or older than 10
    /// minutes. Showing the pane calls it; it starts no process.
    func refreshIfStale() async {
        if let checkedAt, now().timeIntervalSince(checkedAt) <= maximumAge { return }
        await refresh()
    }

    /// Reads the four hook files, the tool file and the skill folders, off
    /// the main actor. A second call while one runs returns at once.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await hooks.refresh()
        await tools.refresh()
        await grokTools.refresh()
        for cli in ConductorCLIID.allCases {
            await refreshSkills(for: cli)
        }
        checkedAt = now()
        rememberInPlace()
    }

    /// Adds each piece that reads in place to the "was connected" list.
    private func rememberInPlace() {
        guard let memory else { return }
        var keys: Set<String> = []
        for cli in ConductorCLIID.allCases {
            for piece in AgentSetupPiece.all where pieceState(piece, for: cli) == .inPlace {
                keys.insert(AgentSetupUpdatePolicy.key(cli, piece))
            }
        }
        memory.noteInPlace(keys)
    }

    /// Reads the files of one agent only, off the main actor: its hook
    /// file, its skill files and, with `includeTools`, the Antigravity tool
    /// file. The agent connect notice calls it at an agent start. A piece
    /// Rafu cannot read (a link, a file over 1 MB, not valid JSON, a read
    /// error) is left out of the result and keeps its cached state, so it
    /// never shows as "not connected". Writes nothing.
    func refresh(_ cli: ConductorCLIID, includeTools: Bool) async
        -> [AgentSetupPiece: AgentSetupPieceState]
    {
        guard let target = AgentSetupTarget.target(for: cli) else { return [:] }
        var result: [AgentSetupPiece: AgentSetupPieceState] = [:]
        if let provider = target.hookProvider {
            let state = await AgentHookSetupIO.activityConnection(
                provider: provider, destination: hooks.destination(for: provider),
                paths: activityStore.paths)
            if let state {
                hooks.noteActivityConnection(provider, state: state)
                result[.activity] =
                    switch state {
                    case .connected: .inPlace
                    case .outdated: .outdated
                    case .notConnected: .missing
                    }
            }
        }
        if includeTools, target.hasToolEntry, cli == .antigravity {
            let status = await AntigravityToolServerSetupIO.statusIfKnown(
                destination: tools.destination, cliPath: cliPath, entryName: tools.entryName)
            if let status {
                tools.noteStatus(status)
                result[.tools] = pieceState(.tools, for: cli)
            }
        }
        if includeTools, target.hasToolEntry, cli == .grokBuild {
            let status = await GrokToolServerSetupIO.statusIfKnown(
                destination: grokTools.destination, cliPath: cliPath,
                entryName: grokTools.entryName)
            if let status {
                grokTools.noteStatus(status)
                result[.tools] = pieceState(.tools, for: cli)
            }
        }
        if let destination = target.skillDestination {
            let read = await readSkills(at: destination)
            skills[cli] = read
            if case .plans = read { result[.skills] = read.pieceState }
        }
        memory?.noteInPlace(
            Set(
                result.filter { $0.value == .inPlace }.keys.map {
                    AgentSetupUpdatePolicy.key(cli, $0)
                }))
        return result
    }

    private func loadedCatalogs() throws -> [ConductorBundledSkillCatalog] {
        if let catalogs { return catalogs }
        let loaded = try catalogsProvider()
        catalogs = loaded
        return loaded
    }

    private func refreshSkills(for cli: ConductorCLIID) async {
        guard let destination = AgentSetupTarget.target(for: cli)?.skillDestination else { return }
        skills[cli] = await readSkills(at: destination)
    }

    private func readSkills(at destination: ConductorSkillDestination) async
        -> AgentSkillReadState
    {
        do {
            let installers = try loadedCatalogs().map {
                ConductorSkillInstaller(catalog: $0, homeDirectory: home)
            }
            var plans: [ConductorSkillInstallPlan] = []
            for installer in installers {
                plans.append(try await installer.plan(at: destination))
            }
            return .plans(plans)
        } catch {
            return .unreadable(Self.skillExplanation(error))
        }
    }

    static func skillExplanation(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription
            ?? "Rafu could not read its skill files. Nothing was changed."
    }

    // MARK: - Connect and Disconnect

    /// Builds the reviewed change of every piece of `cli`. Writes nothing.
    /// A Connect with nothing to write shows no review.
    func prepare(_ cli: ConductorCLIID, removing: Bool, owner: ObjectIdentifier) {
        guard !isBusy, AgentSetupTarget.target(for: cli) != nil else { return }
        isWorking = true
        Task { await prepareNow(cli, removing: removing, owner: owner) }
    }

    /// The work of `prepare`; tests await it directly.
    func prepareNow(_ cli: ConductorCLIID, removing: Bool, owner: ObjectIdentifier) async {
        guard let target = AgentSetupTarget.target(for: cli) else { return }
        isWorking = true
        defer { isWorking = false }
        messages[cli] = nil
        let paths = activityStore.paths
        var hooksChange: AgentHookChange?
        if let provider = target.hookProvider {
            let result = await AgentHookSetupIO.prepare(
                provider: provider, destination: hooks.destination(for: provider),
                paths: paths, removing: removing, scope: .activity)
            switch result {
            case .success(let change): hooksChange = change.isNoOp ? nil : change
            case .failure(let error):
                messages[cli] = AgentHookSetupModel.explanation(error, provider: provider)
                return
            }
        }
        var toolsChange: AntigravityToolServerConfiguration.Change?
        if target.hasToolEntry, cli == .antigravity {
            let result = await AntigravityToolServerSetupIO.prepare(
                destination: tools.destination, cliPath: cliPath,
                entryName: tools.entryName, removing: removing)
            switch result {
            case .success(let change): toolsChange = change.isNoOp ? nil : change
            case .failure(let error):
                messages[cli] = AntigravityToolServerSetupModel.explanation(error)
                return
            }
        }
        var grokToolsChange: GrokToolServerConfiguration.Change?
        if target.hasToolEntry, cli == .grokBuild {
            let result = await GrokToolServerSetupIO.prepare(
                destination: grokTools.destination, cliPath: cliPath,
                entryName: grokTools.entryName, removing: removing)
            switch result {
            case .success(let change): grokToolsChange = change.isNoOp ? nil : change
            case .failure(let error):
                messages[cli] = grokTools.explanation(error)
                return
            }
        }
        var skillPlans: [ConductorSkillInstallPlan] = []
        if let destination = target.skillDestination {
            let read = await readSkills(at: destination)
            skills[cli] = read
            switch read {
            case .plans(let plans):
                skillPlans = plans.filter { removing ? !$0.isAbsent : !$0.isInPlace }
            case .unreadable(let message):
                if !removing {
                    messages[cli] = message
                    return
                }
            }
        }
        // Grok Build took the place of the Cursor CLI: its Connect also
        // removes Rafu's old Cursor CLI entries, in the same review.
        var legacyCursor: LegacyCursorHookCleanup.Change?
        if cli == .grokBuild, !removing {
            legacyCursor = await AgentSetupLegacyCursorIO.prepare(
                destination: LegacyCursorHookCleanup.destination(home: home),
                helper: paths.helper)
        }
        if hooksChange == nil, toolsChange == nil, grokToolsChange == nil, legacyCursor == nil,
            removing || skillPlans.isEmpty
        {
            messages[cli] =
                removing
                ? "Rafu's entries are not in \(cli.displayName)'s files. Nothing was changed."
                : "\(cli.displayName) is already connected. Nothing was changed."
            return
        }
        pending = AgentSetupChange(
            cli: cli, removing: removing, hooks: hooksChange, tools: toolsChange,
            grokTools: grokToolsChange, skills: skillPlans, legacyCursor: legacyCursor)
        pendingOwner = owner

    }

    func cancelReview() {
        pending = nil
        pendingAnswers = nil
        pendingOwner = nil
        // Cancel stops "Review All…".
        reviewQueue = []
        isReviewingAll = false
        queueOwner = nil
    }

    // MARK: - Review All

    /// "Review All…": one reviewed Connect for each agent of `clis`, in
    /// order. An agent with nothing to write is skipped. Cancel stops.
    func reviewAll(_ clis: [ConductorCLIID], owner: ObjectIdentifier) {
        guard !isBusy, !clis.isEmpty else { return }
        isWorking = true
        Task { await reviewAllNow(clis, owner: owner) }
    }

    /// The work of `reviewAll`; tests await it directly.
    func reviewAllNow(_ clis: [ConductorCLIID], owner: ObjectIdentifier) async {
        reviewQueue = clis.filter { AgentSetupTarget.target(for: $0) != nil }
        queueOwner = owner
        isReviewingAll = true
        // `prepareNow` marks each step as busy on its own.
        isWorking = false
        await advanceReviewQueue()
    }

    /// Builds the review of the next agent in the queue. Returns when a
    /// review waits, or when the queue is empty.
    private func advanceReviewQueue() async {
        while isReviewingAll, pending == nil, let owner = queueOwner, !reviewQueue.isEmpty {
            let next = reviewQueue.removeFirst()
            await prepareNow(next, removing: false, owner: owner)
        }
        if pending == nil {
            isReviewingAll = false
            queueOwner = nil
            reviewQueue = []
        }
    }

    /// Writes the reviewed change: the hooks, then the tool entry, then the
    /// skills. A failure stops the steps after it; each written step stays.
    func apply() {
        guard pending != nil, !isBusy else { return }
        isWorking = true
        Task { await applyNow() }
    }

    /// The work of `apply`; tests await it directly. During "Review All…"
    /// it then builds the review of the next agent.
    func applyNow() async {
        await applyPendingNow()
        if isReviewingAll { await advanceReviewQueue() }
    }

    private func applyPendingNow() async {
        guard let change = pending else { return }
        isWorking = true
        defer { isWorking = false }
        pending = nil
        pendingOwner = nil
        let cli = change.cli
        let paths = activityStore.paths
        let helper = bundledHelper
        if let hooksChange = change.hooks {
            switch await AgentHookSetupIO.apply(hooksChange, paths: paths, bundledHelper: helper)
            {
            case .success: hooks.record(hooksChange)
            case .failure(let error):
                messages[cli] = AgentHookSetupModel.explanation(
                    error, provider: hooksChange.provider)
                await refreshSkills(for: cli)
                return
            }
        }
        if let legacyCursor = change.legacyCursor {
            if let error = await AgentSetupLegacyCursorIO.apply(legacyCursor) {
                messages[cli] = Self.legacyCursorFailure(error)
                return
            }
        }
        if let toolsChange = change.tools {
            switch await AntigravityToolServerSetupIO.apply(toolsChange) {
            case .success: tools.record(toolsChange)
            case .failure(let error):
                messages[cli] = AntigravityToolServerSetupModel.explanation(error)
                return
            }
        }
        if let grokToolsChange = change.grokTools {
            switch await GrokToolServerSetupIO.apply(grokToolsChange) {
            case .success: grokTools.record(grokToolsChange)
            case .failure(let error):
                messages[cli] = grokTools.explanation(error)
                return
            }
        }
        if !change.removing, !change.skills.isEmpty,
            let destination = AgentSetupTarget.target(for: cli)?.skillDestination
        {
            if let failure = await installSkills(change.skills, at: destination) {
                messages[cli] = failure
                await refreshSkills(for: cli)
                return
            }
        }
        await refreshSkills(for: cli)
        messages[cli] = Self.successMessage(change)
        if change.removing {
            memory?.forget(cli)
        } else {
            memory?.reconnected(cli)
            rememberInPlace()
        }

    }

    /// Installs each reviewed skill. Stops when a file changed after the
    /// review. Returns the failure words, or `nil`.
    private func installSkills(
        _ reviewed: [ConductorSkillInstallPlan], at destination: ConductorSkillDestination
    ) async -> String? {
        do {
            let installers = try loadedCatalogs().map {
                ConductorSkillInstaller(catalog: $0, homeDirectory: home)
            }
            for plan in reviewed {
                guard let installer = installers.first(where: { $0.skillIdentifier == plan.skill })
                else { continue }
                guard try await installer.plan(at: destination) == plan else {
                    return Self.changedSinceReview
                }
                let result = try await installer.install(
                    at: destination,
                    existingFilePolicy: plan.different.isEmpty
                        ? .requireConfirmation : .replaceConfirmed)
                if result.requiresConfirmation { return Self.changedSinceReview }
            }
            return nil
        } catch {
            return Self.skillExplanation(error)
        }
    }

    static let changedSinceReview =
        "A skill file changed after the review. Review the change again; Rafu stopped before that skill."

    /// The words after a written change. They name no file content.
    static func successMessage(_ change: AgentSetupChange) -> String {
        let name = change.displayName
        if change.removing {
            var parts: [String] = []
            if change.hooks != nil { parts.append("\(name) no longer reports activity to Rafu.") }
            if change.hasToolChange { parts.append("Rafu's tools are removed from \(name).") }
            if !change.skills.isEmpty {
                parts.append(
                    "Rafu's skill files stay. Delete them in Finder if you do not want them.")
            }
            return parts.joined(separator: " ")
        }
        var parts = ["Connected."]
        if change.hooks != nil { parts.append("Start a new \(name) session to see activity.") }
        if change.legacyCursor != nil {
            parts.append("Rafu's old Cursor CLI entries are removed.")
        }
        if change.hasToolChange {
            parts.append("Start \(name) again in an Ensemble terminal to use Rafu's tools.")
        }
        if !change.skills.isEmpty { parts.append("Rafu's skills are installed.") }
        return parts.joined(separator: " ")
    }

    /// The words when the removal of the old Cursor CLI entries fails. They
    /// name no file content.
    static func legacyCursorFailure(_ error: AgentHookConfigurationError) -> String {
        switch error {
        case .changedSinceReview:
            "The Cursor hooks file changed after the review. Review the change again; Rafu stopped before it."
        default:
            "Rafu could not remove its old Cursor CLI entries. The file is unchanged; check its permissions and try again."
        }
    }

    // MARK: - Answers from Up next (Claude Code, Antigravity)

    /// Builds the reviewed change of an answer hook (Claude Code by default,
    /// or Antigravity). Writes nothing.
    func prepareAnswers(
        removing: Bool, owner: ObjectIdentifier, provider: AgentHookProvider = .claude
    ) {
        guard !isBusy else { return }
        isWorking = true
        Task { await prepareAnswersNow(removing: removing, owner: owner, provider: provider) }
    }

    func prepareAnswersNow(
        removing: Bool, owner: ObjectIdentifier, provider: AgentHookProvider = .claude
    ) async {
        isWorking = true
        defer { isWorking = false }
        answersMessages[provider] = nil
        let paths = activityStore.paths
        let destination = hooks.destination(for: provider)
        let result = await AgentHookSetupIO.prepare(
            provider: provider, destination: destination, paths: paths, removing: removing,
            scope: .answers)
        switch result {
        case .success(let change):
            pendingAnswers = change
            pendingOwner = owner
        case .failure(let error):
            answersMessages[provider] = AgentHookSetupModel.explanation(error, provider: provider)
        }

    }

    func applyAnswers() {
        guard pendingAnswers != nil, !isBusy else { return }
        isWorking = true
        Task { await applyAnswersNow() }
    }

    func applyAnswersNow() async {
        guard let change = pendingAnswers else { return }
        isWorking = true
        defer { isWorking = false }
        pendingAnswers = nil
        pendingOwner = nil
        let paths = activityStore.paths
        let helper = bundledHelper
        let name = change.provider.displayName
        switch await AgentHookSetupIO.apply(change, paths: paths, bundledHelper: helper) {
        case .success:
            hooks.record(change)
            answersMessages[change.provider] =
                change.removing
                ? "Rafu no longer answers \(name) permission requests."
                : "Connected. Start a new \(name) session to answer its requests from Up next."
        case .failure(let error):
            answersMessages[change.provider] = AgentHookSetupModel.explanation(
                error, provider: change.provider)
        }

    }
}
