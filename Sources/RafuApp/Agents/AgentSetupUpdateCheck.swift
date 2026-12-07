import AppKit
import Foundation
import Observation
import RafuCore

/// What this copy of Rafu remembers about agent setup, in its own defaults
/// domain: the pieces that were in place, and the agents that ran in a Rafu
/// terminal. No path, no file content.
@MainActor
final class AgentSetupMemory {
    /// `"<agent>.<piece>"` of each piece that read in place, for example
    /// `claudeCode.activity`. A reviewed Disconnect removes the agent's keys.
    static let wasInPlaceKey = "agentSetup.wasInPlace"
    /// The raw ids of the agents that Rafu saw start in a terminal.
    static let usedKey = "agentSetup.usedAgents"
    /// The raw ids of the agents that the person disconnected on purpose
    /// with a reviewed Disconnect. A reviewed Connect removes the id. "Later"
    /// on the alert never adds an id.
    static let disconnectedKey = "agentSetup.disconnectedAgents"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The memory of the app (`UserDefaults.standard`).
    static let standard = AgentSetupMemory(defaults: .standard)

    var wasInPlace: Set<String> {
        Set(defaults.stringArray(forKey: Self.wasInPlaceKey) ?? [])
    }

    var used: Set<ConductorCLIID> {
        Set((defaults.stringArray(forKey: Self.usedKey) ?? []).compactMap(ConductorCLIID.init))
    }

    var disconnected: Set<ConductorCLIID> {
        Set(
            (defaults.stringArray(forKey: Self.disconnectedKey) ?? []).compactMap(
                ConductorCLIID.init))
    }

    /// Fills the list one time from the providers that were connected before
    /// this list existed. Call it before the first read.
    func seedIfNeeded(connected: Set<AgentHookProvider>) {
        guard defaults.object(forKey: Self.wasInPlaceKey) == nil else { return }
        let keys = connected.map { AgentSetupUpdatePolicy.key($0.cli, .activity) }
        defaults.set(keys.sorted(), forKey: Self.wasInPlaceKey)
    }

    func noteInPlace(_ keys: Set<String>) {
        let current = wasInPlace
        guard !keys.isSubset(of: current) else { return }
        defaults.set(current.union(keys).sorted(), forKey: Self.wasInPlaceKey)
    }

    /// A reviewed Disconnect of `cli`.
    func forget(_ cli: ConductorCLIID) {
        var declined = disconnected
        if declined.insert(cli).inserted {
            defaults.set(declined.map(\.rawValue).sorted(), forKey: Self.disconnectedKey)
        }
        let current = wasInPlace
        let kept = current.filter { !$0.hasPrefix(cli.rawValue + ".") }
        guard kept.count != current.count else { return }
        defaults.set(kept.sorted(), forKey: Self.wasInPlaceKey)
    }

    /// A reviewed Connect of `cli`: the agent may show in the alert again.
    func reconnected(_ cli: ConductorCLIID) {
        var declined = disconnected
        guard declined.remove(cli) != nil else { return }
        defaults.set(declined.map(\.rawValue).sorted(), forKey: Self.disconnectedKey)
    }

    func noteUsed(_ cli: ConductorCLIID) {
        var current = used
        guard current.insert(cli).inserted else { return }
        defaults.set(current.map(\.rawValue).sorted(), forKey: Self.usedKey)
    }
}

/// A request to the Agents pane of one window: review each agent in turn.
nonisolated struct AgentReviewAllRequest: Equatable, Sendable {
    let id = UUID()
    /// `nil`: the first Agents pane that sees it takes it.
    let owner: ObjectIdentifier?
    let clis: [ConductorCLIID]
}

/// The one check after an app update: which agent connections are from an
/// older Rafu, were removed, or were never made in this copy of Rafu.
///
/// At launch it runs only on the first launch of a new version (or the first
/// launch of a build with this check, when an agent was connected before).
/// It reads each agent's files once, off the main actor, and writes no agent
/// file. It shows one alert sheet on the first key workspace window, one
/// time for each pair of version and open set, and keeps the list for the
/// card in the Agents pane. Only the reviewed sheets of the pane write.
@MainActor
@Observable
final class AgentSetupUpdateCheck {
    static let shared = AgentSetupUpdateCheck()

    /// `"<version>|<sorted open keys>"` of the last alert.
    static let toldKey = "agentSetup.updateNotice.told"
    /// The raw ids of the agents on the card, until the person closes it.
    static let cardKey = "agentSetup.updateNotice.card"
    /// The other app copy's name for each agent on the card that only the
    /// other copy has entries for: `"<agent>=<name>"`.
    static let cardOtherCopyKey = "agentSetup.updateNotice.otherCopy"

    struct Dependencies {
        /// One agent's files, read once. Holds only the pieces Rafu could
        /// read.
        var read: @MainActor (ConductorCLIID) async -> [AgentSetupPiece: AgentSetupPieceState]
        /// The agents whose CLI is found on this Mac. Starts no process.
        var installed: @MainActor ([ConductorCLIID]) async -> Set<ConductorCLIID>
        /// The agents whose files have entries of the other app copy.
        var otherCopy: @MainActor ([ConductorCLIID]) async -> Set<ConductorCLIID>
        var otherCopyName: String
        var connectedProviders: @MainActor () -> Set<AgentHookProvider>
        /// The terminal strip may show again for these agents.
        var resetStripKeys: @MainActor (Set<ConductorCLIID>) -> Void
        /// Shows the alert sheet.
        var present: @MainActor (_ version: String, _ needs: [AgentSetupUpdateNeed]) -> Void
    }

    /// The agents on the card, in roster order.
    private(set) var cardAgents: [ConductorCLIID]
    /// The other copy name of the card agents that only it connected.
    private(set) var cardOtherCopy: [ConductorCLIID: String]
    /// Review… in the alert, or Review All… in the card.
    var reviewAllRequest: AgentReviewAllRequest?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let memory: AgentSetupMemory
    @ObservationIgnored private var dependencies: Dependencies?
    @ObservationIgnored private var isStarted = false

    init(
        defaults: UserDefaults = .standard,
        memory: AgentSetupMemory? = nil,
        dependencies: Dependencies? = nil
    ) {
        self.defaults = defaults
        self.memory = memory ?? AgentSetupMemory(defaults: defaults)
        self.dependencies = dependencies
        cardAgents = (defaults.stringArray(forKey: Self.cardKey) ?? []).compactMap(
            ConductorCLIID.init)
        var other: [ConductorCLIID: String] = [:]
        for raw in defaults.stringArray(forKey: Self.cardOtherCopyKey) ?? [] {
            let parts = raw.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, let cli = ConductorCLIID(rawValue: parts[0]) {
                other[cli] = parts[1]
            }
        }
        cardOtherCopy = other
    }

    /// App launch, one time. Fills the "was connected" list before any read,
    /// then checks only when the version changed. Reads nothing on a launch
    /// of the same version.
    func start(change: AppVersionChange = AppVersionChange.thisLaunch) {
        guard !isStarted else { return }
        isStarted = true
        let dependencies = dependencies ?? .live()
        self.dependencies = dependencies
        let connected = dependencies.connectedProviders()
        memory.seedIfNeeded(connected: connected)
        guard
            AgentSetupUpdatePolicy.shouldCheck(
                AppVersionChangeKind(change), hadConnectedAgent: !connected.isEmpty)
        else { return }
        Task { await checkNow(version: change.current) }
    }

    /// The check; tests await it directly.
    func checkNow(version: String) async {
        guard let dependencies else { return }
        let clis = ConductorCLIID.allCases.filter { AgentSetupTarget.target(for: $0) != nil }
        var states: [ConductorCLIID: [AgentSetupPiece: AgentSetupPieceState]] = [:]
        for cli in clis {
            states[cli] = await dependencies.read(cli)
        }
        let installed = await dependencies.installed(clis)
        let otherCopy = await dependencies.otherCopy(clis)
        let wasInPlace = memory.wasInPlace
        let wasConnected = Set(
            wasInPlace.compactMap { $0.split(separator: ".").first }.compactMap {
                ConductorCLIID(rawValue: String($0))
            })
        let used = memory.used.union(otherCopy).union(wasConnected)
        // "Connected to the other copy only": no piece of this copy in place.
        let otherCopyOnly = otherCopy.filter { cli in
            !(states[cli]?.values.contains(.inPlace) ?? false)
        }
        let needs = AgentSetupUpdatePolicy.needs(
            states: states, wasInPlace: wasInPlace, installed: installed, used: used,
            otherCopyOnly: otherCopyOnly, otherCopyName: dependencies.otherCopyName)
        let agents = needs.map(\.cli)
        dependencies.resetStripKeys(Set(agents))
        guard !needs.isEmpty else { return }
        setCard(needs)
        // The card may list an agent that the person disconnected on
        // purpose. The alert never repeats for it.
        let alertNeeds = AgentSetupUpdatePolicy.alertNeeds(
            needs, disconnected: memory.disconnected)
        guard !alertNeeds.isEmpty else { return }
        let told = AgentSetupUpdatePolicy.toldValue(version: version, needs: alertNeeds)
        guard defaults.string(forKey: Self.toldKey) != told else { return }
        defaults.set(told, forKey: Self.toldKey)
        dependencies.present(version, alertNeeds)
    }

    private func setCard(_ needs: [AgentSetupUpdateNeed]) {
        cardAgents = needs.map(\.cli)
        var other: [ConductorCLIID: String] = [:]
        for need in needs {
            if let name = need.otherCopyName { other[need.cli] = name }
        }
        cardOtherCopy = other
        defaults.set(cardAgents.map(\.rawValue), forKey: Self.cardKey)
        defaults.set(
            other.map { "\($0.key.rawValue)=\($0.value)" }.sorted(),
            forKey: Self.cardOtherCopyKey)
    }

    /// "Later" on the card: it closes until the next update.
    func dismissCard() {
        cardAgents = []
        cardOtherCopy = [:]
        defaults.removeObject(forKey: Self.cardKey)
        defaults.removeObject(forKey: Self.cardOtherCopyKey)
    }

    /// Review… in the alert: the Agents pane of `session` (or of the first
    /// workspace window) reviews each agent in turn.
    func requestReviewAll(_ clis: [ConductorCLIID], session: WorkspaceSession?) {
        guard !clis.isEmpty else { return }
        if let session = session ?? WorkspaceWindowRegistry.shared.frontmostSession() {
            session.showNavigator(.agents)
            reviewAllRequest = AgentReviewAllRequest(owner: ObjectIdentifier(session), clis: clis)
        } else {
            AgentsPaneRouter.showAgentsPane()
            reviewAllRequest = AgentReviewAllRequest(owner: nil, clis: clis)
        }
    }

    /// The Agents pane of window `owner` takes its request, once.
    func takeReviewAllRequest(owner: ObjectIdentifier) -> [ConductorCLIID]? {
        guard let request = reviewAllRequest, request.owner == nil || request.owner == owner
        else { return nil }
        reviewAllRequest = nil
        return request.clis
    }
}

// MARK: - Live dependencies

extension AgentSetupUpdateCheck.Dependencies {
    static func live(
        integration: AgentIntegrationStatusStore = .shared,
        activity: AgentActivityStore = .shared,
        notices: AgentConnectNoticeStore = .shared,
        identity: RafuAppIdentity = .current
    ) -> Self {
        let other: RafuAppIdentity = identity.isLightning ? .release : .lightning
        let otherHelper = AgentTrackingPaths(identity: other).helper
        return Self(
            read: { cli in await integration.refresh(cli, includeTools: true) },
            installed: { clis in
                await AgentSetupUpdateIO.installed(
                    clis, home: FileManager.default.homeDirectoryForCurrentUser,
                    searchPath: RafuConductorEnvironment.discoverySearchPath())
            },
            otherCopy: { clis in
                let targets = clis.compactMap { cli -> (ConductorCLIID, AgentHookProvider, URL)? in
                    guard let provider = AgentSetupTarget.target(for: cli)?.hookProvider else {
                        return nil
                    }
                    // Grok Build: each copy has its own file; read the other's.
                    return (
                        cli, provider,
                        integration.hooks.destination(for: provider, identity: other)
                    )
                }
                return await AgentSetupUpdateIO.otherCopy(targets, helper: otherHelper)
            },
            otherCopyName: other.displayName,
            connectedProviders: { activity.connectedProviders },
            resetStripKeys: { notices.forgetShown(for: $0) },
            present: { version, needs in
                AgentSetupUpdateAlert.shared.present(version: version, needs: needs)
            })
    }
}

/// The blocking reads of the check, always off the main actor. They start
/// no process and write nothing.
nonisolated enum AgentSetupUpdateIO {
    /// The command name of each agent with something to connect.
    static func executableName(_ cli: ConductorCLIID) -> String? {
        switch cli {
        case .claudeCode: "claude"
        case .codex: "codex"
        case .grokBuild: "grok"
        case .antigravity: "agy"
        case .openCode, .cline, .kimi, .geminiCLI: nil
        }
    }

    /// The agents whose command is an executable file in `searchPath` or in
    /// a standard install folder. It only looks at files; it runs nothing.
    @concurrent
    static func installed(_ clis: [ConductorCLIID], home: URL, searchPath: String) async
        -> Set<ConductorCLIID>
    {
        installedNow(clis, home: home, searchPath: searchPath)
    }

    static func installedNow(_ clis: [ConductorCLIID], home: URL, searchPath: String)
        -> Set<ConductorCLIID>
    {
        let fileManager = FileManager.default
        var folders = searchPath.split(separator: ":").map(String.init).filter {
            $0.hasPrefix("/")
        }
        folders.append(home.appending(path: ".local/bin").path)
        var result: Set<ConductorCLIID> = []
        for cli in clis {
            guard let name = executableName(cli) else { continue }
            var candidates = folders.map {
                URL(fileURLWithPath: $0, isDirectory: true).appending(path: name).path
            }
            if cli == .codex {
                candidates.append("/Applications/ChatGPT.app/Contents/Resources/codex")
            }
            if candidates.contains(where: fileManager.isExecutableFile(atPath:)) {
                result.insert(cli)
            }
        }
        return result
    }

    /// The agents whose hook file has an entry that runs `helper`, the
    /// helper of the other app copy.
    @concurrent
    static func otherCopy(
        _ targets: [(ConductorCLIID, AgentHookProvider, URL)], helper: URL
    ) async -> Set<ConductorCLIID> {
        Set(
            targets.filter { _, provider, destination in
                AgentHookInstaller.referencesHelper(
                    provider: provider, destination: destination, helper: helper)
            }.map(\.0))
    }
}

/// The one alert sheet after an update: a Rafu popup sheet on the first key
/// workspace window. It waits for that window and never runs app-modal.
@MainActor
final class AgentSetupUpdateAlert {
    static let shared = AgentSetupUpdateAlert()

    private var waiting: (version: String, needs: [AgentSetupUpdateNeed])?
    private var observer: (any NSObjectProtocol)?

    func present(version: String, needs: [AgentSetupUpdateNeed]) {
        waiting = (version, needs)
        if showIfPossible() { return }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                _ = AgentSetupUpdateAlert.shared.showIfPossible()
            }
        }
    }

    /// Shows the waiting alert on the key workspace window. False when no
    /// workspace window is key, or it shows a sheet now.
    private func showIfPossible() -> Bool {
        guard let waiting else { return true }
        let registry = WorkspaceWindowRegistry.shared
        guard
            let snapshot = registry.sessionSnapshots().first(where: \.isKeyWindow),
            let window = registry.entries[ObjectIdentifier(snapshot.session)]?.window,
            window.attachedSheet == nil, RafuPopupPresenter.parentWindow() === window
        else { return false }
        self.waiting = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        let session = snapshot.session
        let clis = waiting.needs.map(\.cli)
        let height: CGFloat = 200 + CGFloat(waiting.needs.count) * 18
        RafuPopupPresenter.presentSheet(size: NSSize(width: 420, height: height)) { dismiss in
            AgentSetupUpdatePopup(
                title: AgentSetupUpdatePolicy.alertTitle(version: waiting.version),
                message: AgentSetupUpdatePolicy.alertBody(waiting.needs),
                review: { [weak session] in
                    dismiss()
                    AgentSetupUpdateCheck.shared.requestReviewAll(clis, session: session)
                },
                later: dismiss)
        }
        return true
    }
}
