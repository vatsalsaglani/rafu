import Foundation
import Observation
import RafuCore
import os

/// Live capability state is window/terminal scoped and is never saved in a board.
@Observable @MainActor
final class CanvasLiveBridge {
    /// The app's bridge. Its marker writer is installed at app launch
    /// (`installMessageNotes`), so a test process never touches the app's
    /// marker folder.
    static let shared = CanvasLiveBridge()
    typealias Location = (session: WorkspaceSession, board: CanvasBoardState, card: CanvasCard)
    @ObservationIgnored private let resolveLocation: (@MainActor (UUID) -> Location?)?
    @ObservationIgnored private let now: @MainActor () -> Date
    typealias ActivityBegin =
        @MainActor (ProcessInfo.ActivityOptions, String) -> any NSObjectProtocol
    typealias ActivityEnd = @MainActor (any NSObjectProtocol) -> Void
    /// `codex queue` for one message: executable, endpoint, thread, text. A test seam.
    typealias CodexSend = @Sendable (String, String, String, String) async throws -> Void
    @ObservationIgnored private let beginActivity: ActivityBegin
    @ObservationIgnored private let endActivity: ActivityEnd
    @ObservationIgnored private let channelPrompt: CanvasChannelPromptConfirmer
    /// Test seam: how the channel-prompt watch reads and answers a terminal.
    /// When nil, the watch uses the terminal's own view and pty.
    @ObservationIgnored private let terminalIO:
        (@MainActor (WorkspaceTerminalController) -> CanvasChannelPromptConfirmer.TerminalIO)?
    /// True when Rafu started, or was told it started, an agent CLI in the node.
    /// With a bound Codex route it marks a peer as still starting.
    @ObservationIgnored private let expectsAgent: @MainActor (CanvasCardID) -> Bool
    @ObservationIgnored private let sendToCodex: CodexSend
    /// Agent requests that wait for an answer from the Up next row.
    @ObservationIgnored private let agentRequests: AgentRequestStore
    /// Held only while at least one terminal has a live agent route. See `updateActivity`.
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    /// Gets one line for each link state change (`noteLinkChanges`). A test seam.
    @ObservationIgnored private let linkLog: @MainActor (String) -> Void
    /// Runs `work` after a delay on the main actor: the hold and freshness
    /// timers of the `agy` message waiters. A test seam.
    typealias Schedule =
        @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> Task<Void, Never>
    @ObservationIgnored private let schedule: Schedule
    /// Which helper serves the conversation on a screen (`CanvasLinkPeer`).
    @ObservationIgnored private let linkPeers: CanvasLinkPeerParts

    /// `beginActivity` and `endActivity` are test seams; the defaults use `ProcessInfo`.
    init(
        location: (@MainActor (UUID) -> Location?)? = nil,
        now: @escaping @MainActor () -> Date = { Date() },
        beginActivity: @escaping ActivityBegin = {
            ProcessInfo.processInfo.beginActivity(options: $0, reason: $1)
        },
        endActivity: @escaping ActivityEnd = { ProcessInfo.processInfo.endActivity($0) },
        channelPrompt: CanvasChannelPromptConfirmer = .shared,
        terminalIO: (
            @MainActor (WorkspaceTerminalController) -> CanvasChannelPromptConfirmer.TerminalIO
        )? = nil,
        expectsAgent: @escaping @MainActor (CanvasCardID) -> Bool = { card in
            let center = CanvasAgentCenter.shared
            return center.creator(of: card)?.agent != nil || center.launchedAgent(of: card) != nil
        },
        sendToCodex: @escaping CodexSend = { executable, endpoint, thread, text in
            try await CanvasCodexSession.send(
                executable: executable, endpoint: endpoint, threadID: thread, text: text)
        },
        agentRequests: AgentRequestStore = .shared,
        messageNotes: CanvasMessageNoteWriter? = nil,
        linkLog: @escaping @MainActor (String) -> Void = CanvasLiveBridge.writeLinkLog,
        schedule: Schedule? = nil,
        linkPeers: CanvasLinkPeerParts = CanvasLinkPeerParts()
    ) {
        resolveLocation = location
        self.now = now
        self.beginActivity = beginActivity
        self.endActivity = endActivity
        self.channelPrompt = channelPrompt
        self.terminalIO = terminalIO
        self.expectsAgent = expectsAgent
        self.sendToCodex = sendToCodex
        self.agentRequests = agentRequests
        self.linkLog = linkLog
        self.linkPeers = linkPeers
        self.schedule =
            schedule ?? { delay, work in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    work()
                }
            }
        if let messageNotes { installMessageNotes(messageNotes) }
    }

    /// Sets the Antigravity marker writer. Clears every marker first: a
    /// marker left by a Rafu that quit or crashed belongs to a terminal that
    /// is gone. Then arms the terminals that already have waiting messages.
    func installMessageNotes(_ writer: CanvasMessageNoteWriter) {
        messageNotes = writer
        writer.clearAll()
        armedTokens = []
        waitMarkers = []
        syncAntigravityMessages()
    }
    private enum SuspensionReason: String {
        case sessionChanged
        case transportLost

        /// The words for a Codex terminal that shows another conversation.
        /// The link comes back by itself on the linked conversation.
        static let conversationText = CanvasLinkDisconnectReason.conversationChanged.message

        var status: String {
            switch self {
            case .sessionChanged: Self.conversationText
            case .transportLost: "Connection lost. Run codex again to reconnect."
            }
        }

        var notice: String {
            switch self {
            case .sessionChanged: Self.conversationText
            case .transportLost:
                "Codex lost its terminal connection. Run codex again in its terminal to reconnect."
            }
        }
    }

    /// A route with a live agent is fresh for this long after its last request.
    private static let routeFreshness: TimeInterval = 15

    /// True while a running agent owns the terminal's route. A suspended route is
    /// dead by definition. A stale one belongs to an agent that stopped talking.
    private func routeHeld(_ endpoint: Endpoint) -> Bool {
        !endpoint.suspended && (endpoint.clientID != nil || endpoint.endpoint != nil)
            && now().timeIntervalSince(endpoint.lastSeen) < Self.routeFreshness
    }

    /// The messages between agents that the chat shows: bounded memory, never
    /// saved and never in a system log.
    let peerLog = ChatPeerMessageLog()

    /// A message for a peer that is still starting, or on a paused link, waits
    /// here, per target terminal, in send order. It is never saved.
    private struct HeldMessage {
        let message: CanvasBridgeMessage
        let sourceController: UUID
        /// The target card's id, to find the route again at delivery time.
        let destination: String
        /// The link the sender used. Another link between the same nodes never
        /// delivers the message.
        let edge: UUID
        let queuedAt: Date
        /// The earliest time to try again after a Codex delivery refusal.
        var notBefore: Date
    }
    @ObservationIgnored private var held: [UUID: [HeldMessage]] = [:]
    /// "expired" or "failed" per target terminal, set when a message to it was
    /// dropped or refused and cleared when the peer takes the next one.
    /// list_connections shows it as `lastDelivery`. Never message text.
    @ObservationIgnored private var lastDeliveryProblem: [UUID: String] = [:]
    @ObservationIgnored private var flushing: Set<UUID> = []
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    /// At most this many messages wait for one peer.
    static let heldLimit = 8
    /// A held message the peer never took is dropped after this long, and the
    /// link then shows Failed: the peer did not come up.
    static let heldLifetime: TimeInterval = 300
    /// Why a message waits. Each reason has its own words for the sender.
    private enum HoldReason {
        /// The peer terminal runs, but no agent client has connected there yet.
        case peerStarting
        /// A client is connected, but its agent has no route to take messages yet.
        case agentNotReady
        /// The agent refused the message while it started; Rafu tries again.
        case retrying
        /// Earlier messages for the same peer go first.
        case orderedBehind
        /// The user paused the link.
        case linkPaused
    }
    /// A Codex delivery refusal this soon after the client connected is a start-up
    /// race, not a failure: Rafu tries again every `retryInterval`.
    static let codexStartupGrace: TimeInterval = 45
    static let retryInterval: TimeInterval = 3

    private struct Endpoint {
        weak var controller: WorkspaceTerminalController?
        let generation: Int
        var clientID: String?
        var provider: String?
        var threadID: String?
        var endpoint: String?
        var executable: String?
        var lastSeen = Date()
        var inbox: [CanvasBridgeMessage] = []
        var suspended = false
        var suspensionReason: SuspensionReason = .sessionChanged
        /// The Codex supervisor bound `threadID` for `endpoint` (`bind`). A
        /// helper registration on that route cannot change the thread: a tool
        /// call from a side thread must not move delivery there.
        var boundBySupervisor = false
        /// When this supervisor route was bound or resumed. A request that
        /// came before is not in `agentRequests`: a suspension clears them.
        var requestsSince: Date?
        /// When the current client registered, and whether any client ever did on
        /// this capability. A terminal that never had a client may still be starting.
        var connectedSince: Date?
        var everConnected = false
        /// The open question about the Ensemble link (`CanvasLinkQuestion`).
        var linkQuestion: LinkQuestion?
        /// The clients whose place the user gave to a newer session. They never
        /// get it back on this capability. A new terminal start clears this.
        var displaced: Set<String> = []
        /// The user selected Keep: no more questions on this capability.
        var keepsLink = false
        /// The session that asked when its question closed with no answer. The
        /// messages that the question held back are for it, if it gets the place.
        var inboxHeir: String?
        var holder: Holder?
    }

    /// The Claude Code process of a client. It counts only while `clientID` has
    /// the place.
    private struct Holder {
        let clientID: String
        let claude: ProcessIdentity
    }

    /// One Claude Code session asks for the place that another one holds.
    private struct LinkQuestion {
        let request: CanvasAgentRequest
        /// The client that asks.
        let clientID: String
        var lastAsked: Date
    }

    /// A helper that has the link of a terminal because that terminal shows its
    /// conversation. Its own token is of another terminal, or of an older launch
    /// of Rafu. It gets no question: the user opened the conversation there.
    private struct Adoption {
        /// The token that the helper sends, and the token of the terminal.
        let sentToken: String
        let token: String
        let conversationID: String
        let helper: ProcessIdentity
        /// The client that had the place before.
        let previousClientID: String?
    }
    /// By client id. At most one for each terminal.
    @ObservationIgnored private var adoptions: [String: Adoption] = [:]
    /// When the process of a client was last read with no result.
    @ObservationIgnored private var adoptionChecks: [String: Date] = [:]
    static let adoptionCheckInterval: TimeInterval = 2
    @ObservationIgnored private var endpoints: [String: Endpoint] = [:] {
        didSet { syncAntigravityMessages() }
    }
    /// Writes and deletes the Antigravity message markers
    /// (`AntigravityMessageNote`). `nil` until app launch installs it, and in
    /// tests that do not check them.
    @ObservationIgnored private var messageNotes: CanvasMessageNoteWriter?
    /// The tokens of the `agy` terminals that have a marker (or will have
    /// one when the writer runs).
    @ObservationIgnored private var armedTokens: Set<String> = []
    /// The number of Ensemble messages that wait for each `agy` terminal on
    /// a live link, by controller id. A count, never a body. The node badge,
    /// the context menu and `AntigravityMessageNudge` read it.
    private(set) var antigravityWaiting: [UUID: Int] = [:]
    /// Called on the next main-actor turn with each controller whose
    /// `antigravityWaiting` count changed. `AntigravityMessageNudge` sets it.
    @ObservationIgnored var onAntigravityWaitingChanged: (@MainActor (UUID) -> Void)?

    /// One `agy` message waiter (`rafu-wait-messages`) for one route. It
    /// holds no message, count or text.
    private struct MessageWaiter {
        /// The waiter process's own client id.
        let clientID: String
        /// The tool-server client that owned the route when it registered.
        let agentClientID: String
        let controllerID: UUID
        let registeredAt: Date
        var lastRequest: Date
        /// The held request. Removed from the table before each resume, so
        /// each continuation resumes exactly one time.
        var pending:
            (id: UUID, continuation: CheckedContinuation<CanvasBridgeMessageWait.Code, Never>)?
        /// The final word for a waiter that was between requests when the
        /// bridge ended it; its next request gets it.
        var final: CanvasBridgeMessageWait.Code?
        /// The hold timer, or the freshness timer between requests.
        var timer: Task<Void, Never>?
    }
    /// The waiters by terminal token: at most one for each route.
    @ObservationIgnored private var messageWaiters: [String: MessageWaiter] = [:]
    /// The arm budget of each `agy` route, by token.
    @ObservationIgnored private var waitBudgets: [String: CanvasBridgeMessageWait.ArmBudget] = [:]
    /// The tokens whose arm marker is written (or will be when the writer runs).
    @ObservationIgnored private var waitMarkers: Set<String> = []
    /// The tokens whose last arm was refused by the budget, so the log line
    /// is written once.
    @ObservationIgnored private var armRefused: Set<String> = []
    /// When the last waiter of each terminal woke with `messages`, and when
    /// the last one ended in any way.
    @ObservationIgnored private var waiterWoke: [UUID: Date] = [:]
    @ObservationIgnored private var waiterEnded: [UUID: Date] = [:]
    /// The terminals with a registered waiter. Observed: the card, the notch
    /// and Up next read it through `AgentActivityStore`.
    private(set) var messageWaiterControllers: Set<UUID> = []
    /// Called on the next main-actor turn with each terminal whose waiter
    /// registered or ended. App launch wires it to the nudge and the
    /// activity store, the same calls that a new OSC 7501 status makes.
    @ObservationIgnored var onMessageWaiterChanged: (@MainActor (UUID) -> Void)?
    @ObservationIgnored private var directories: [UUID: URL] = [:]
    private struct SessionLinkPermission: Hashable {
        let board: ObjectIdentifier
        let edge: UUID
    }
    private final class PermissionBoard {
        weak var board: CanvasBoardState?
        init(_ board: CanvasBoardState) { self.board = board }
    }
    /// The two nodes of each link that the user removed since Rafu started, also
    /// with Undo. `send_message` never makes such a link again.
    @ObservationIgnored private var linksRemovedByUser: Set<Set<CanvasCardID>> = []
    @ObservationIgnored private var enabledEdges: [SessionLinkPermission: PermissionBoard] = [:]
    private struct Delivery {
        let sourceToken: String
        let targetToken: String
        let task: Task<Void, Error>
    }
    @ObservationIgnored private var deliveries: [UUID: Delivery] = [:]
    @ObservationIgnored private var sentAt: [Date] = []
    /// Per-link runtime state for the redesigned edges. Like the permission set
    /// it is window scoped and never saved; it holds counts and a refusal
    /// reason, never message bodies.
    private struct LinkRuntime {
        weak var board: CanvasBoardState?
        var activity = CanvasLinkActivity()
        var failure: String?
    }
    @ObservationIgnored private var linkRuntime: [SessionLinkPermission: LinkRuntime] = [:]
    private(set) var revision = 0
    /// Changes when a message is accepted on any link (badge count, dot).
    private(set) var activityRevision = 0
    /// The latest accepted message: connection and direction only, no body.
    private(set) var lastMessageEvent: CanvasLinkMessageEvent?
    private(set) var notice: String?

    func prepare(
        _ controller: WorkspaceTerminalController,
        isCurrent: @MainActor () -> Bool
    ) async -> CanvasTerminalBootstrap? {
        guard location(of: controller.id) != nil, isCurrent(), !Task.isCancelled else { return nil }
        let generation = controller.generation
        let token = UUID().uuidString + UUID().uuidString
        let shellPath = controller.shell.path
        let loginArguments = controller.shell.loginArguments
        let cliURL = CLIInstaller().source
        let socketURL = LauncherIPCSocketPath.resolve()
        do {
            let launch = try await CanvasTerminalBootstrap.prepare(
                shellPath: shellPath, loginArguments: loginArguments,
                token: token, cliURL: cliURL, socketURL: socketURL)
            guard !Task.isCancelled, controller.generation == generation,
                location(of: controller.id) != nil, isCurrent()
            else {
                Task.detached { try? FileManager.default.removeItem(at: launch.directory) }
                return nil
            }
            install(controller: controller, token: token)
            directories[controller.id] = launch.directory
            if launch.pathMayBeReordered {
                // A soft notice, not a failure: the launch still proceeds. Only a
                // shell with no private startup hook of its own (environmentOnly)
                // reaches here, so PATH order after the user's own startup files
                // is not guaranteed the way it is for every other shell.
                notice =
                    "Agent links are on. If your startup files change PATH, the claude, codex, agy and grok commands can start without Rafu."
            }
            revision &+= 1
            return launch
        } catch {
            guard !Task.isCancelled, controller.generation == generation, isCurrent() else {
                return nil
            }
            notice = "Agent links are not available. Start a new terminal to try again."
            revision &+= 1
            return nil
        }
    }

    /// Installs one private terminal capability without starting a process.
    func install(controller: WorkspaceTerminalController, token: String) {
        endpoints = endpoints.filter { $0.value.controller?.id != controller.id }
        agentRequests.clear(controllerID: controller.id)
        endpoints[token] = Endpoint(
            controller: controller, generation: controller.generation, lastSeen: now())
        updateActivity()
        revision &+= 1
        noteLinkChanges(.terminalStarted)
    }

    /// Keeps the process out of App Nap while an agent route exists. A napping
    /// app answers the stdio bridge late, so overnight agent updates would time
    /// out. `.userInitiatedAllowingIdleSystemSleep` stops App Nap and automatic
    /// termination but never keeps the Mac or the display awake; the user's own
    /// power settings still decide that. A client that dies without unregistering
    /// keeps the activity until its terminal closes.
    private func updateActivity() {
        let needed = endpoints.values.contains {
            $0.controller != nil && ($0.clientID != nil || $0.endpoint != nil) && !$0.suspended
        }
        if needed, activity == nil {
            activity = beginActivity(
                .userInitiatedAllowingIdleSystemSleep, "Ensemble agent links are connected")
        } else if !needed, let held = activity {
            endActivity(held)
            activity = nil
        }
    }

    func remove(_ controller: WorkspaceTerminalController) {
        channelPrompt.cancel(controllerID: controller.id)
        let tokens = Set(
            endpoints.compactMap { $0.value.controller?.id == controller.id ? $0.key : nil })
        for delivery in deliveries.values
        where tokens.contains(delivery.sourceToken) || tokens.contains(delivery.targetToken) {
            delivery.task.cancel()
        }
        endpoints = endpoints.filter { $0.value.controller?.id != controller.id }
        agentRequests.clear(controllerID: controller.id)
        waiterWoke[controller.id] = nil
        waiterEnded[controller.id] = nil
        if let directory = directories.removeValue(forKey: controller.id) {
            Task.detached { try? FileManager.default.removeItem(at: directory) }
        }
        dropHeld { $0 == controller.id || $1.sourceController == controller.id }
        peerLog.clear(controllerID: controller.id)
        ChatBoardChangeLog.shared.clear(controllerID: controller.id)
        updateActivity()
        revision &+= 1
        noteLinkChanges(.terminalEnded)
    }

    func enable(_ edge: UUID, in board: CanvasBoardState, cause: LinkChangeCause) {
        setEnabled(edge, in: board)
        noteLinkChanges(cause)
    }
    func disable(_ edge: UUID, in board: CanvasBoardState, cause: LinkChangeCause) {
        setDisabled(edge, in: board)
        if cause == .boardEdit {
            if let link = board.connection(edge), link.isMessageLink {
                let ends: Set = [link.from, link.to]
                if CanvasEditAuthor.active == nil {
                    linksRemovedByUser.insert(ends)
                } else {
                    linksRemovedByUser.remove(ends)
                }
            }
            // The link was removed or changed, not paused. The board calls this
            // before its document changes, so the edge can still be there: drop
            // the messages now, or an Undo and a Resume would send them.
            dropHeld { [self] _, message in
                guard message.edge == edge else { return false }
                guard let place = location(of: message.sourceController) else { return true }
                return place.board === board
            }
        }
        noteLinkChanges(cause)
    }
    private func setEnabled(_ edge: UUID, in board: CanvasBoardState) {
        // Weak identity prevents a later board from inheriting a recycled object address.
        enabledEdges = enabledEdges.filter { $0.value.board != nil }
        linkRuntime = linkRuntime.filter { $0.value.board != nil }
        let key = SessionLinkPermission(board: ObjectIdentifier(board), edge: edge)
        enabledEdges[key] = PermissionBoard(board)
        linkRuntime[key]?.failure = nil
        syncAntigravityMessages()
        revision &+= 1
        // Messages held while the link was paused go out now, in order.
        for (target, queue) in held where queue.contains(where: { $0.edge == edge }) {
            scheduleFlush(for: target)
        }
    }
    private func setDisabled(_ edge: UUID, in board: CanvasBoardState) {
        let key = SessionLinkPermission(board: ObjectIdentifier(board), edge: edge)
        enabledEdges.removeValue(forKey: key)
        linkRuntime[key]?.failure = nil
        purgeUnroutableHeld()
        syncAntigravityMessages()
        revision &+= 1
    }
    func isEnabled(_ edge: UUID, in board: CanvasBoardState) -> Bool {
        _ = revision
        return enabledEdges[SessionLinkPermission(board: ObjectIdentifier(board), edge: edge)]?
            .board === board
    }

    // MARK: Per-link state, pause and resume (review 7.6)

    /// A new message link starts Paused: nothing calls `resume` for it until the
    /// user chooses to. `pause` and `resume` are the per-link forms of
    /// `disable` and `enable`.
    func pause(_ edge: UUID, in board: CanvasBoardState, cause: LinkChangeCause) {
        disable(edge, in: board, cause: cause)
    }
    func resume(_ edge: UUID, in board: CanvasBoardState, cause: LinkChangeCause) {
        enable(edge, in: board, cause: cause)
    }

    func pauseAll(in board: CanvasBoardState, cause: LinkChangeCause = .pauseAll) {
        for edge in board.connections where edge.behavior == .session {
            setDisabled(edge.id, in: board)
        }
        noteLinkChanges(cause)
    }

    func resumeAll(in board: CanvasBoardState, cause: LinkChangeCause = .resumeAll) {
        for edge in board.connections where edge.behavior == .session {
            setEnabled(edge.id, in: board)
        }
        noteLinkChanges(cause)
    }

    // MARK: Link change log

    /// Why a link state changed: a fixed word for the `EnsembleLinks` log.
    enum LinkChangeCause: Equatable, Sendable {
        case userPause, userResume, pauseAll, resumeAll, agentTool, profileChange, boardEdit
        /// First sight of an edge on a board object (an app start or a board
        /// that was opened again).
        case boardLoaded
        /// The Codex relay suspended the route; `nil` for a cause it did not name.
        case relay(CanvasRelayCause?)
        case relayResumed
        case agentConnected
        case agentExited
        /// A connected agent stopped talking (its heartbeat is older than 15 seconds).
        case agentSilent
        case terminalStarted
        case terminalEnded
        case deliveryFailed
        case messageAccepted

        var word: String {
            switch self {
            case .userPause: "user_pause"
            case .userResume: "user_resume"
            case .pauseAll: "pause_all"
            case .resumeAll: "resume_all"
            case .agentTool: "agent_tool"
            case .profileChange: "profile_change"
            case .boardEdit: "board_edit"
            case .boardLoaded: "board_loaded"
            case .relay(let cause): "relay_" + (cause?.rawValue ?? "suspend")
            case .relayResumed: "relay_resumed"
            case .agentConnected: "agent_connected"
            case .agentExited: "agent_exited"
            case .agentSilent: "agent_silent"
            case .terminalStarted: "terminal_started"
            case .terminalEnded: "terminal_ended"
            case .deliveryFailed: "delivery_failed"
            case .messageAccepted: "message_accepted"
            }
        }
    }

    private static let linkLogger = Logger(
        subsystem: "dev.vatsalsaglani.rafu", category: "EnsembleLinks")

    /// The default sink. Each line holds an edge UUID and fixed words only:
    /// no name, path, thread id or message text. `.notice` so the system keeps it.
    static func writeLinkLog(_ line: String) {
        linkLogger.notice("\(line, privacy: .public)")
    }

    /// The last logged state of each link, and the boards already seen. Weak,
    /// so a closed board leaves nothing behind.
    private struct LoggedLink {
        weak var board: CanvasBoardState?
        var state: String
    }
    @ObservationIgnored private var loggedLinks: [SessionLinkPermission: LoggedLink] = [:]
    @ObservationIgnored private var loggedBoards: [ObjectIdentifier: PermissionBoard] = [:]

    /// The fixed word for a state in the log.
    private static func logWord(_ state: CanvasLinkState) -> String {
        switch state {
        case .live: "live"
        case .paused: "paused"
        case .disconnected(let reason): "disconnected:" + reason.code
        case .failed: "failed"
        }
    }

    /// Writes one line for each link whose state changed since the last call.
    /// Call it after a change, never from `linkStates` (views read that). A
    /// link that went down because its agent went quiet is logged at the next
    /// call, with the cause `agent_silent`.
    private func noteLinkChanges(_ cause: LinkChangeCause) {
        loggedLinks = loggedLinks.filter { $0.value.board != nil }
        loggedBoards = loggedBoards.filter { $0.value.board != nil }
        var boards: [ObjectIdentifier: CanvasBoardState] = [:]
        func add(_ board: CanvasBoardState?) {
            if let board { boards[ObjectIdentifier(board)] = board }
        }
        for holder in enabledEdges.values { add(holder.board) }
        for runtime in linkRuntime.values { add(runtime.board) }
        for logged in loggedLinks.values { add(logged.board) }
        for endpoint in endpoints.values {
            if let controller = endpoint.controller { add(location(of: controller.id)?.board) }
        }
        let current = now()
        for (id, board) in boards {
            let firstSight = loggedBoards[id]?.board !== board
            loggedBoards[id] = PermissionBoard(board)
            let states = linkStates(in: board)
            var silent: Set<CanvasCardID> = []
            for endpoint in endpoints.values {
                guard let controller = endpoint.controller, !endpoint.suspended,
                    endpoint.clientID != nil,
                    current.timeIntervalSince(endpoint.lastSeen) >= 15,
                    let place = location(of: controller.id), place.board === board
                else { continue }
                silent.insert(place.card.id)
            }
            for edge in board.connections where edge.behavior == .session {
                guard let state = states[edge.id] else { continue }
                let key = SessionLinkPermission(board: id, edge: edge.id)
                let old = loggedLinks[key]?.board === board ? loggedLinks[key]?.state : nil
                let word = Self.logWord(state)
                guard old != word else { continue }
                var lineCause: LinkChangeCause = firstSight ? .boardLoaded : cause
                if !firstSight, old == "live", state == .disconnected(.agentNotRunning),
                    silent.contains(edge.from) || silent.contains(edge.to)
                {
                    lineCause = .agentSilent
                }
                linkLog(
                    "link \(edge.id.uuidString) \(old ?? "none")->\(word) cause=\(lineCause.word)")
                loggedLinks[key] = LoggedLink(board: board, state: word)
            }
            for (key, logged) in loggedLinks
            where key.board == id && logged.board === board && states[key.edge] == nil {
                linkLog("link \(key.edge.uuidString) \(logged.state)->removed cause=\(cause.word)")
                loggedLinks[key] = nil
            }
        }
    }

    /// States of every message link on `board`, computed in one pass over the
    /// terminal capabilities. It only reads; it never changes observed state.
    func linkStates(in board: CanvasBoardState) -> [UUID: CanvasLinkState] {
        _ = revision
        let messageLinks = board.connections.filter { $0.behavior == .session }
        guard !messageLinks.isEmpty else { return [:] }
        let statuses = endpointStatuses(in: board)
        var result: [UUID: CanvasLinkState] = [:]
        for edge in messageLinks {
            let key = SessionLinkPermission(board: ObjectIdentifier(board), edge: edge.id)
            result[edge.id] = CanvasLinkStateMapper.resolve(
                isEnabled: isEnabled(edge.id, in: board),
                from: statuses[edge.from] ?? .missing, to: statuses[edge.to] ?? .missing,
                failure: linkRuntime[key]?.failure)
        }
        return result
    }

    func linkState(of edge: CanvasConnection, in board: CanvasBoardState) -> CanvasLinkState {
        linkStates(in: board)[edge.id] ?? .paused
    }

    func activity(of edge: UUID, in board: CanvasBoardState) -> CanvasLinkActivity {
        _ = activityRevision
        let key = SessionLinkPermission(board: ObjectIdentifier(board), edge: edge)
        guard let runtime = linkRuntime[key], runtime.board === board else {
            return CanvasLinkActivity()
        }
        return runtime.activity
    }

    static var burstPolicy: CanvasBurstPolicy {
        CanvasBurstPolicy(
            limit: RafuMotion.messageBurstLimit, window: RafuMotion.messageBurstWindow,
            travel: RafuMotion.messageTravel)
    }

    private func endpointStatuses(in board: CanvasBoardState) -> [CanvasCardID:
        CanvasLinkEndpointStatus]
    {
        var result: [CanvasCardID: CanvasLinkEndpointStatus] = [:]
        let current = now()
        for endpoint in endpoints.values {
            guard let controller = endpoint.controller,
                controller.generation == endpoint.generation,
                let place = location(of: controller.id), place.board === board
            else { continue }
            result[place.card.id] = CanvasLinkEndpointStatus.withToolsCheck(
                Self.status(of: endpoint, at: current),
                toolEntry: AgentIntegrationStatusStore.shared.toolStatus(
                    for: controller.observedAgentProvider))
        }
        return result
    }

    private static func status(of endpoint: Endpoint, at date: Date) -> CanvasLinkEndpointStatus {
        if endpoint.suspended {
            return .suspended(
                endpoint.suspensionReason == .transportLost
                    ? .connectionLost : .conversationChanged)
        }
        guard endpoint.clientID != nil, date.timeIntervalSince(endpoint.lastSeen) < 15 else {
            return .notConnected
        }
        return .connected
    }

    private func recordFailure(_ route: LiveRoute?, _ reason: String) {
        guard let route else { return }
        let key = SessionLinkPermission(board: ObjectIdentifier(route.board), edge: route.edge.id)
        var runtime = linkRuntime[key] ?? LinkRuntime(board: route.board)
        runtime.board = route.board
        runtime.failure = reason
        linkRuntime[key] = runtime
        revision &+= 1
        noteLinkChanges(.deliveryFailed)
    }

    private func recordAccepted(_ route: LiveRoute?) {
        guard let route else { return }
        let key = SessionLinkPermission(board: ObjectIdentifier(route.board), edge: route.edge.id)
        var runtime = linkRuntime[key] ?? LinkRuntime(board: route.board)
        runtime.board = route.board
        let clearsFailure = runtime.failure != nil
        runtime.failure = nil
        let direction: CanvasLinkDirection =
            route.sourceCard == route.edge.from ? .forward : .reverse
        let date = now()
        runtime.activity.record(direction: direction, at: date, policy: Self.burstPolicy)
        linkRuntime[key] = runtime
        lastMessageEvent = CanvasLinkMessageEvent(
            connectionID: route.edge.id, direction: direction, date: date)
        activityRevision &+= 1
        revision &+= 1
        if clearsFailure { noteLinkChanges(.messageAccepted) }
    }

    func status(for controllerID: UUID) -> String {
        _ = revision
        guard let endpoint = endpoints.values.first(where: { $0.controller?.id == controllerID }),
            endpoint.controller?.generation == endpoint.generation,
            location(of: controllerID) != nil
        else {
            return "Start a new terminal to enable the session bridge"
        }
        if endpoint.suspended {
            return endpoint.suspensionReason.status
        }
        guard endpoint.clientID != nil, now().timeIntervalSince(endpoint.lastSeen) < 15 else {
            return "Run claude, codex, agy or grok to connect"
        }
        if endpoint.provider == "codex", endpoint.threadID == nil {
            return "Codex: ask it to list Ensemble connections"
        }
        switch endpoint.provider {
        case "claude": return "Claude connected"
        case "agy": return "Antigravity connected"
        case "grok": return "Grok Build connected"
        default: return "Codex connected"
        }
    }

    /// Providers whose messages wait in the terminal's inbox: Claude Code
    /// (channel push, plus `receive_messages`), Antigravity and Grok Build
    /// (only `receive_messages`). Codex takes each message as a new turn.
    private static func usesInbox(_ provider: String?) -> Bool {
        provider == "claude" || receivesTurnEndNote(provider)
    }

    /// Providers with no channel push that learn at a turn end that messages
    /// wait (a one-shot marker for the `Stop` hook) and may get a typed line
    /// at an idle prompt: Antigravity (`agy`) and Grok Build (`grok`). The
    /// marker name is the token hash, so the two cannot collide.
    static func receivesTurnEndNote(_ provider: String?) -> Bool {
        provider == "agy" || provider == "grok"
    }

    private static let unregistered = CanvasBridgeResponse(
        error: CanvasBridgeResponse.unregisteredMessage, code: CanvasBridgeResponse.unregisteredCode
    )

    private func clearSuspensionNotice() {
        if notice == SuspensionReason.sessionChanged.notice
            || notice == SuspensionReason.transportLost.notice
        {
            notice = nil
        }
    }

    /// Cancels in-flight Codex queue processes for a terminal and waits for them.
    /// Callers store their state first, so a re-entrant request sees it.
    private func cancelDeliveries(for token: String) async {
        let pending = deliveries.values.filter {
            $0.sourceToken == token || $0.targetToken == token
        }
        for delivery in pending { delivery.task.cancel() }
        for delivery in pending { _ = await delivery.task.result }
    }

    /// `approvalOpen`, `approvalPoll` and `approvalClose` from the Codex
    /// supervisor of a bound, live route. The caller already refused a
    /// suspended route. Request text is never logged.
    private func handleApproval(
        _ request: CanvasBridgeRequest, controllerID: UUID, source: Endpoint
    ) -> CanvasBridgeResponse {
        guard request.provider == "codex", source.provider == "codex",
            let route = request.endpoint, source.endpoint == route,
            let thread = request.threadID, source.threadID == thread
        else { return .init(error: "This terminal cannot exchange that Codex request.") }
        switch request.operation {
        case CanvasAgentRequest.openOperation:
            guard let approval = request.approval else {
                return .init(error: "Invalid agent request.")
            }
            switch agentRequests.open(approval, controllerID: controllerID) {
            case .opened, .alreadyOpen: return .init()
            case .conflict: return .init(error: "Invalid agent request.")
            case .full: return .init(error: "Too many agent requests wait in this terminal.")
            }
        case CanvasAgentRequest.pollOperation:
            return .init(approvalDecision: agentRequests.pendingDecision(for: controllerID))
        case CanvasAgentRequest.closeOperation:
            // A stale or unknown key is not an error: the request is gone either way.
            if let key = request.approvalKey {
                agentRequests.close(controllerID: controllerID, key: key)
            }
            return .init()
        default:
            return .init(error: "Unsupported bridge request.")
        }
    }

    /// `peer` is the process that sent the request, from the kernel. Without it
    /// only the token counts.
    func handle(_ request: CanvasBridgeRequest, peer: ProcessIdentity? = nil) async
        -> CanvasBridgeResponse
    {
        var request = request
        if let token = await adoptedToken(for: request, peer: peer) { request.token = token }
        let response = await answer(request, peer: peer)
        if request.operation == "register", response.error == nil, let peer {
            await noteHolder(request, peer: peer)
        }
        return response
    }

    private func answer(_ request: CanvasBridgeRequest, peer: ProcessIdentity?) async
        -> CanvasBridgeResponse
    {
        guard UUID(uuidString: request.clientID) != nil,
            var source = endpoints[request.token], let controller = source.controller,
            isCurrent(source)
        else {
            let text = "This terminal session is no longer available."
            guard request.provider == "claude" else { return .init(error: text) }
            return .init(error: text + " " + CanvasLinkQuestion.unknownTerminalText)
        }
        guard
            [
                "bind", "suspend", "resume", "release", "register", "list", "send", "receive",
                "heartbeat", "unregister",
                "tool", CanvasChannelPrompt.launchOperation, CanvasAgentFullAccess.grantOperation,
                CanvasBridgeAgentProfile.profileOperation, CanvasBridgeMessageWait.operation,
            ].contains(request.operation)
                || CanvasAgentRequest.operations.contains(request.operation)
        else {
            return .init(error: "Unsupported bridge request.")
        }
        if request.operation == CanvasChannelPrompt.launchOperation {
            return recordClaudeLaunch(request, controller: controller, source: source)
        }
        if request.operation == CanvasAgentFullAccess.grantOperation {
            return fullAccessGrant(request, controller: controller)
        }
        if request.operation == CanvasBridgeAgentProfile.profileOperation {
            return await agentProfileAnswer(request, controller: controller)
        }
        if request.operation == CanvasBridgeMessageWait.operation {
            // The `agy` message waiter: token only, with its own client id.
            // It never changes the route's client, provider or freshness.
            let code = await handleMessageWait(request, source: source, controller: controller)
            if code != .none {
                linkLog("message_wait \(controller.id.uuidString) answer \(code.rawValue)")
            }
            return .init(code: code.rawValue)
        }
        if request.operation == "suspend" {
            guard request.provider == "codex", source.provider == "codex",
                request.endpoint == source.endpoint
            else { return .init(error: "This terminal cannot suspend that Codex session.") }
            guard let reason = SuspensionReason(rawValue: request.reason ?? "sessionChanged") else {
                return .init(error: "Unsupported suspension reason.")
            }
            // A changed conversation replaces a transport loss: it names what
            // the terminal shows. A legacy retry without a reason keeps the
            // first cause. Waiting messages stay: `receive` is refused while
            // suspended, and `release`, `unregister` and a new `bind` empty them.
            if !source.suspended || request.reason == SuspensionReason.sessionChanged.rawValue {
                source.suspensionReason = reason
            }
            source.suspended = true
            endpoints[request.token] = source
            agentRequests.clear(controllerID: controller.id)
            notice = source.suspensionReason.notice
            updateActivity()
            revision &+= 1
            noteLinkChanges(.relay(request.cause.flatMap(CanvasRelayCause.init(rawValue:))))
            // Revoke first, then stop in-flight queue processes before the TUI can navigate.
            await cancelDeliveries(for: request.token)
            return .init()
        }
        if request.operation == "resume" {
            // The supervisor's TUI is back on the bound thread of the same
            // server: after a reconnect, or with proof after a changed
            // conversation (the decision record about a Codex link that
            // recovers on its bound conversation, ADR 0062). Each process with
            // the terminal token can send this; that is the trust of `bind`.
            guard request.provider == "codex", source.provider == "codex",
                let route = request.endpoint, source.endpoint == route,
                let thread = request.threadID, source.threadID == thread,
                source.suspended
            else { return .init(error: "This terminal cannot resume that Codex session.") }
            source.suspended = false
            source.lastSeen = now()
            source.requestsSince = now()
            endpoints[request.token] = source
            clearSuspensionNotice()
            updateActivity()
            revision &+= 1
            noteLinkChanges(.relayResumed)
            scheduleFlush(for: controller.id)
            return .init()
        }
        if let provider = request.provider, let registered = source.provider,
            source.clientID == request.clientID, provider != registered
        {
            return .init(error: "The session provider cannot change.")
        }
        // A finished run must be able to leave, and a new run to take over, even
        // when the route is suspended. A suspended route is dead by definition.
        if request.operation == "release" {
            guard request.provider == "codex", let route = request.endpoint,
                source.endpoint == route
            else { return .init(error: "This terminal cannot release that Codex session.") }
            source.clientID = nil
            source.connectedSince = nil
            source.provider = nil
            source.threadID = nil
            source.endpoint = nil
            source.executable = nil
            source.inbox = []
            source.suspended = false
            source.boundBySupervisor = false
            source.linkQuestion = nil
            source.lastSeen = now()
            endpoints[request.token] = source
            agentRequests.clear(controllerID: controller.id)
            clearSuspensionNotice()
            updateActivity()
            revision &+= 1
            noteLinkChanges(.agentExited)
            await cancelDeliveries(for: request.token)
            return .init()
        }
        if request.operation == "bind" {
            let bindError = "This terminal cannot bind that Codex session."
            guard request.provider == "codex", let thread = request.threadID,
                UUID(uuidString: thread) != nil,
                Self.validCodexRoute(endpoint: request.endpoint, executable: request.executable)
            else { return .init(error: bindError) }
            if source.endpoint == request.endpoint {
                // The same supervisor run: keep the one thread it prepared.
                guard !source.suspended, source.threadID == nil || source.threadID == thread
                else { return .init(error: bindError) }
            } else {
                // A new supervisor run replaces a dead, stale or suspended route,
                // and never a live agent.
                guard !(source.provider != nil && routeHeld(source)) else {
                    return .init(
                        error:
                            "Another agent is already connected in this terminal. Exit it first, or start a new terminal."
                    )
                }
                source.clientID = nil
                source.inbox = []
                source.linkQuestion = nil
                source.suspended = false
                source.suspensionReason = .sessionChanged
                source.requestsSince = nil
                agentRequests.clear(controllerID: controller.id)
                clearSuspensionNotice()
            }
            source.provider = "codex"
            source.threadID = thread
            source.boundBySupervisor = true
            source.requestsSince = source.requestsSince ?? now()
            source.endpoint = request.endpoint
            source.executable = request.executable
            source.lastSeen = now()
            endpoints[request.token] = source
            updateActivity()
            revision &+= 1
            noteLinkChanges(.agentConnected)
            // The thread is known now: a message held for it can go.
            scheduleFlush(for: controller.id)
            return .init()
        }
        if request.operation == "unregister" {
            if source.linkQuestion?.clientID == request.clientID {
                // The session that asked is gone.
                closeLinkQuestion(&source, controllerID: controller.id, word: "closed")
                source.inboxHeir = nil
                endpoints[request.token] = source
                return .init()
            }
            guard source.clientID == request.clientID else { return Self.unregistered }
            releaseClient(&source, token: request.token, controllerID: controller.id)
            return .init()
        }
        if source.suspended && request.operation != "register" {
            return .init(error: source.suspensionReason.status)
        }
        if CanvasAgentRequest.operations.contains(request.operation) {
            return handleApproval(request, controllerID: controller.id, source: source)
        }
        if request.operation == "register" {
            guard ["claude", "codex", "agy", "grok"].contains(request.provider) else {
                return .init(error: "Unsupported session provider.")
            }
            if request.provider == "codex", request.endpoint != nil || request.executable != nil {
                guard
                    Self.validCodexRoute(endpoint: request.endpoint, executable: request.executable)
                else {
                    return .init(error: "Invalid Codex terminal route.")
                }
            }
            // A Codex client that sends no route keys keeps the route and thread the
            // supervisor bound. Writing nil over them left the peer "connected"
            // while every delivery found no route.
            let keepsRoute =
                request.provider == "codex" && request.endpoint == nil
                && request.executable == nil && source.provider == "codex"
                && source.endpoint != nil && source.executable != nil && !source.suspended
            let routeEndpoint = keepsRoute ? source.endpoint : request.endpoint
            let routeExecutable = keepsRoute ? source.executable : request.executable
            let fresh = now().timeIntervalSince(source.lastSeen) < Self.routeFreshness
            if source.displaced.contains(request.clientID) {
                return .init(error: CanvasLinkQuestion.displacedText)
            }
            if source.suspended {
                // Only another agent may take over a dead route, never its owner.
                guard source.clientID != request.clientID,
                    request.provider != "codex" || routeEndpoint != source.endpoint, !fresh
                else { return .init(error: source.suspensionReason.status) }
                source.suspended = false
                source.suspensionReason = .sessionChanged
                clearSuspensionNotice()
            }
            // The old agent must not retake a route a new supervisor just bound.
            if request.provider == "codex", source.endpoint != nil,
                routeEndpoint != source.endpoint, fresh
            {
                return .init(error: "Another agent is already connected in this terminal.")
            }
            if source.clientID != request.clientID {
                releaseEndedHolder(&source, token: request.token, controllerID: controller.id)
            }
            guard source.clientID == nil || source.clientID == request.clientID || !fresh else {
                guard request.provider == "claude", source.provider == "claude" else {
                    return .init(error: "Another agent is already connected in this terminal.")
                }
                if linkPeers.shownConversations()[controller.id] != nil {
                    // Neither answer to a question could help.
                    closeLinkQuestion(&source, controllerID: controller.id, word: "closed")
                    source.inboxHeir = nil
                    endpoints[request.token] = source
                    return .init(error: CanvasLinkQuestion.shownText)
                }
                return askForLink(request, source: source, controllerID: controller.id)
            }
            // The supervisor's thread stays on its own route. The helper sends
            // the thread of its latest tool call, which can be a side thread.
            let supervisorBound =
                source.boundBySupervisor && request.provider == "codex"
                && source.provider == "codex" && source.endpoint == routeEndpoint
                && source.threadID != nil
            if source.clientID != request.clientID {
                closeLinkQuestion(&source, controllerID: controller.id, word: "closed")
                if source.inboxHeir != request.clientID { source.inbox = [] }
                source.inboxHeir = nil
                if !keepsRoute, !supervisorBound,
                    source.clientID != nil || source.provider != request.provider
                        || source.endpoint != routeEndpoint
                {
                    source.threadID = nil
                }
            }
            if source.clientID != request.clientID { source.connectedSince = now() }
            source.everConnected = true
            source.clientID = request.clientID
            source.provider = request.provider
            if let threadID = request.threadID {
                guard UUID(uuidString: threadID) != nil else {
                    return .init(error: "Invalid session identity.")
                }
                if !supervisorBound { source.threadID = threadID }
            }
            if source.endpoint != routeEndpoint {
                agentRequests.clear(controllerID: controller.id)
                source.boundBySupervisor = false
            }
            source.endpoint = routeEndpoint
            source.executable = routeExecutable
            source.lastSeen = now()
            endpoints[request.token] = source
            updateActivity()
            revision &+= 1
            noteLinkChanges(.agentConnected)
            // The peer just connected: messages held while it started go out now.
            scheduleFlush(for: controller.id)
            return .init(peers: peers(for: controller.id))
        }
        guard source.clientID == request.clientID else { return Self.unregistered }
        source.lastSeen = now()
        endpoints[request.token] = source
        switch request.operation {
        case "list": return .init(peers: peers(for: controller.id, listsUnlinked: true))
        case "heartbeat":
            // Antigravity's heartbeat: the route stays fresh (above) and held
            // messages are retried. It never takes a message out of the inbox.
            scheduleFlush(for: controller.id)
            return .init()
        case "tool":
            guard let call = request.agentCall, let provider = source.provider,
                let place = location(of: controller.id)
            else { return .init(error: "Invalid Ensemble tool request.") }
            return await CanvasAgentActions.handle(
                call,
                caller: caller(
                    request, at: place, controllerID: controller.id, provider: provider,
                    peer: peer))
        case "receive":
            // The heartbeat also retries held messages.
            scheduleFlush(for: controller.id)
            guard Self.usesInbox(source.provider) else { return .init() }
            source.inbox = source.inbox.filter { message in
                guard let sender = liveTarget(from: controller.id, cardID: message.source) else {
                    return false
                }
                return hasLiveEndpoint(sender)
            }
            // One bounded message per IPC response. Retain the rest for later heartbeats.
            // While the user decides which session has the link, all of them wait.
            let messages =
                source.inbox.isEmpty || source.linkQuestion != nil
                ? [] : [source.inbox.removeFirst()]
            endpoints[request.token] = source
            guard messages.isEmpty, receiveAsksForWaiter(token: request.token, source: source)
            else { return .init(messages: messages) }
            return .init(code: CanvasBridgeMessageWait.armCode)
        case "send":
            guard let text = request.text, !text.isEmpty, text.utf8.count <= 16_384,
                let destination = request.destination, !destination.isEmpty,
                destination.utf8.count <= 256
            else { return .init(error: "Invalid destination or message size.") }
            let destinationID: String
            if destination.hasPrefix("@") {
                let matches = peers(for: controller.id).filter {
                    $0.connected && $0.provider != nil
                        && $0.mention?.lowercased() == destination.lowercased()
                }
                // A peer on a paused link is not connected, but a message to it
                // can wait for the resume.
                let ids =
                    matches.isEmpty
                    ? pausedPeerIDs(for: controller.id, mention: destination) : matches.map(\.id)
                guard !ids.isEmpty else {
                    if let linked = await linkAndSend(
                        text, to: destination, request, controllerID: controller.id, peer: peer)
                    {
                        return linked
                    }
                    return .init(
                        error: "No connected agent matches that mention. Use list_connections."
                            + startHint(from: controller.id, mention: destination))
                }
                guard ids.count == 1 else {
                    return .init(
                        error:
                            "More than one connected agent uses that mention. Use its peer ID from list_connections."
                    )
                }
                destinationID = ids[0]
            } else {
                destinationID = destination
            }
            let live = liveRoute(from: controller.id, cardID: destinationID)
            guard let route = live ?? messageRoute(from: controller.id, cardID: destinationID),
                let sourceCard = location(of: controller.id)?.card
            else {
                if let linked = await linkAndSend(
                    text, to: destinationID, request, controllerID: controller.id, peer: peer)
                {
                    return linked
                }
                return .init(
                    error: "Connect two live terminal nodes before sending a message."
                        + startHint(from: controller.id, cardID: destinationID))
            }
            let message = CanvasBridgeMessage(
                id: UUID().uuidString, source: sourceCard.id.rawValue.uuidString, text: text,
                sourceMention: CanvasBridgePeer.mention(for: sourceCard.title),
                sourceTitle: String(
                    String.UnicodeScalarView(sourceCard.title.unicodeScalars.prefix(40))))
            guard let encoded = try? JSONEncoder().encode(message), encoded.count <= 24 * 1_024
            else {
                return .init(error: "The message is too large after JSON encoding.")
            }
            let targetToken = endpoints.first(where: { $0.value.controller?.id == route.target })?
                .key
            if live == nil {
                guard
                    hasLiveEndpoint(route.target)
                        || peerIsStarting(route.targetCard, token: targetToken)
                else {
                    return .init(
                        error:
                            "This link is paused, and no agent is connected in that node. Call agents_resume to start its agent, or link_set_state live when an agent runs there."
                            + startHint(from: controller.id, cardID: destinationID)
                    )
                }
                return hold(message, route: route, source: controller.id, reason: .linkPaused)
            }
            guard let targetToken, hasLiveEndpoint(route.target) else {
                // Still starting: hold the message and send it when the peer connects.
                guard peerIsStarting(route.targetCard, token: targetToken) else {
                    return .init(
                        error: "Connect two live terminal nodes before sending a message."
                            + startHint(from: controller.id, cardID: destinationID))
                }
                return hold(message, route: route, source: controller.id, reason: .peerStarting)
            }
            // Messages already held for this peer go first, so the order stays. One
            // that waits on another, paused link holds nobody else back.
            if nextHeld(for: route.target) != nil {
                return hold(message, route: route, source: controller.id, reason: .orderedBehind)
            }
            let outcome = await deliver(
                message, sourceToken: request.token, targetToken: targetToken)
            switch outcome {
            case .accepted:
                logMessage(message, route: route, source: controller.id, state: .delivered)
                return accepted(route)
            case .rateLimited:
                recordFailure(route, "Message limit reached. Wait one minute.")
                return .init(error: "Message limit reached. Wait one minute.")
            case .inboxFull:
                recordFailure(route, "The destination inbox is full.")
                return .init(error: "The destination inbox is full.")
            case .notReady:
                return hold(message, route: route, source: controller.id, reason: .agentNotReady)
            case .refused(let retryable):
                if retryable, withinStartupGrace(targetToken) {
                    return hold(
                        message, route: route, source: controller.id, reason: .retrying,
                        notBefore: now().addingTimeInterval(Self.retryInterval))
                }
                notice = "Codex could not accept the message. Check its terminal."
                recordFailure(route, "Codex could not accept the message. Check its terminal.")
                lastDeliveryProblem[route.target] = "failed"
                return .init(error: notice)
            case .cancelled:
                return .init(
                    error: "Message delivery stopped because the session changed or closed.")
            }
        default: return .init(error: "Unsupported bridge request.")
        }
    }

    private func caller(
        _ request: CanvasBridgeRequest, at place: Location, controllerID: UUID, provider: String,
        peer: ProcessIdentity?
    ) -> CanvasAgentCaller {
        let token = request.token
        let clientID = request.clientID
        return CanvasAgentCaller(
            session: place.session, board: place.board, card: place.card,
            controllerID: controllerID, provider: provider, bridge: self
        ) { [weak self] destination, text in
            guard let self else { return .init(error: "Ensemble connection unavailable.") }
            return await self.handle(
                CanvasBridgeRequest(
                    token: token, operation: "send", clientID: clientID,
                    provider: provider, destination: destination, text: text),
                peer: peer)
        }
    }

    // MARK: A message to an agent with no link

    static let sendMakesLinkText = "No message link yet. send_message to this id makes it."
    static let userRemovedLinkText =
        "The user removed the link to that agent, so Rafu does not make it again. Ask the user. After a yes, call edge_create kind message and link_set_state live, then send again."

    /// The agents of the Ensemble that run, or start, with no message link to this
    /// terminal.
    private func unlinkedAgents(from controllerID: UUID) -> [(card: CanvasCard, provider: String?)]
    {
        guard let source = location(of: controllerID) else { return [] }
        return source.board.cards.compactMap { card in
            guard card.id != source.card.id, case .terminal(let groupID) = card.content,
                CanvasAgentActions.messageLinks(source.card.id, card.id, on: source.board).isEmpty,
                let target = source.session.terminal.terminalGroup(groupID)?.panes.first?.sessionID
            else { return nil }
            let place = endpoints.first { $0.value.controller?.id == target }
            guard hasLiveEndpoint(target) || peerIsStarting(card.id, token: place?.key) else {
                return nil
            }
            return (card, place?.value.provider)
        }
    }

    /// Links this agent to one agent of the Ensemble and sends the message, with
    /// the rules, the question and the undo of `edge_create` and `link_set_state`.
    /// Nil: no agent matches, so the usual answer goes.
    private func linkAndSend(
        _ text: String, to destination: String, _ request: CanvasBridgeRequest,
        controllerID: UUID, peer: ProcessIdentity?
    ) async -> CanvasBridgeResponse? {
        guard let place = location(of: controllerID),
            let provider = endpoints[request.token]?.provider
        else { return nil }
        let own = place.card.id
        func matches(_ card: CanvasCard) -> Bool {
            destination.hasPrefix("@")
                ? CanvasBridgePeer.mention(for: card.title) == destination.lowercased()
                : UUID(uuidString: destination) == card.id.rawValue
        }
        // A linked agent with this name counts too: it only does not run.
        guard
            !place.board.cards.contains(where: {
                matches($0)
                    && !CanvasAgentActions.messageLinks(own, $0.id, on: place.board).isEmpty
            })
        else { return nil }
        let agents = unlinkedAgents(from: controllerID).map(\.card).filter(matches)
        guard let target = agents.first else { return nil }
        guard agents.count == 1 else {
            let ids = agents.prefix(8).map(\.id.rawValue.uuidString).joined(separator: ", ")
            return .init(
                error: "More than one agent uses that mention. Use one of these node IDs: \(ids).")
        }
        guard !linksRemovedByUser.contains([own, target.id]) else {
            return .init(error: Self.userRemovedLinkText)
        }
        var call = CanvasAgentToolCall(tool: .edgeCreate)
        call.from = own.rawValue.uuidString
        call.to = target.id.rawValue.uuidString
        call.kind = "message"
        call.link = true
        call.text = text
        return await CanvasAgentActions.handle(
            call,
            caller: caller(
                request, at: place, controllerID: controllerID, provider: provider, peer: peer))
    }

    /// "Codex — Tests", or only the title when no agent is connected there.
    func agentName(of card: CanvasCard, in session: WorkspaceSession) -> String {
        let title = CanvasAgentText.singleLine(card.title, limit: 40)
        guard case .terminal(let groupID) = card.content,
            let target = session.terminal.terminalGroup(groupID)?.panes.first?.sessionID,
            let provider = connectedProvider(controllerID: target)
        else { return title }
        return "\(CanvasAgentNoticeText.vendor(provider: provider)) — \(title)"
    }

    // MARK: The conversation that the user opened with /resume

    private func isCurrent(_ endpoint: Endpoint) -> Bool {
        guard let controller = endpoint.controller else { return false }
        return endpoint.generation == controller.generation && location(of: controller.id) != nil
    }

    /// The token of the terminal that shows the conversation of this helper. Nil:
    /// the request counts as it is, with its own token.
    private func adoptedToken(for request: CanvasBridgeRequest, peer: ProcessIdentity?) async
        -> String?
    {
        let registers = request.operation == "register" && request.provider == "claude"
        guard registers || !adoptions.isEmpty else { return nil }
        let shown = linkPeers.shownConversations()
        endAdoptions(shown: shown)
        if let adoption = adoptions[request.clientID], adoption.sentToken == request.token {
            return adoption.helper == peer ? adoption.token : nil
        }
        guard registers, !shown.isEmpty, let peer, UUID(uuidString: request.clientID) != nil
        else { return nil }
        if let own = endpoints[request.token], own.clientID == request.clientID, isCurrent(own) {
            return nil
        }
        let date = now()
        adoptionChecks = adoptionChecks.filter {
            date.timeIntervalSince($0.value) < Self.adoptionCheckInterval
        }
        guard adoptionChecks[request.clientID] == nil else { return nil }
        adoptionChecks[request.clientID] = date
        guard let conversation = await linkPeers.conversation(peer) else { return nil }
        return adopt(request, peer: peer, conversation: conversation)
    }

    /// Gives the place of the one terminal that shows this conversation to its
    /// helper. It reads the state again, because the check of the process had a
    /// wait. It has no wait itself.
    private func adopt(
        _ request: CanvasBridgeRequest, peer: ProcessIdentity,
        conversation: CanvasLinkPeer.Conversation
    ) -> String? {
        let client = request.clientID
        let terminals = linkPeers.shownConversations().filter { $0.value == conversation.id }
        guard terminals.count == 1, let controllerID = terminals.keys.first,
            let (token, endpoint) = endpoints.first(where: {
                $0.value.controller?.id == controllerID && isCurrent($0.value)
            }), !endpoint.suspended,
            linkPeers.hookProcesses(conversation.id)?.contains(conversation.process.processID)
                ?? true
        else { return nil }
        var source = endpoint
        let holder = source.clientID == client ? nil : source.clientID
        if source.clientID != client, routeHeld(source) {
            // Another program, or another helper that has this conversation now.
            guard source.provider == "claude",
                holder.flatMap({ adoptions[$0] })?.conversationID != conversation.id
            else { return nil }
        }
        closeLinkQuestion(&source, controllerID: controllerID, word: "closed")
        source.inboxHeir = nil
        source.displaced.remove(client)
        if source.provider != "claude" {
            source.threadID = nil
            source.inbox = []
        }
        // The messages that wait stay: they are for the agent on the screen.
        source.provider = "claude"
        source.clientID = client
        source.connectedSince = now()
        source.lastSeen = now()
        let previous = holder.map { adoptions[$0]?.previousClientID ?? $0 }
        if let holder { adoptions[holder] = nil }
        adoptions[client] = Adoption(
            sentToken: request.token, token: token, conversationID: conversation.id, helper: peer,
            previousClientID: previous)
        adoptionChecks[client] = nil
        endpoints[token] = source
        linkLog("link_adoption \(controllerID.uuidString) started")
        return token
    }

    /// Ends each adoption whose terminal no longer shows the conversation, or
    /// when a second terminal shows it too. The place is then free for the
    /// session that started in the terminal.
    private func endAdoptions(shown: [UUID: String]) {
        for (client, adoption) in adoptions {
            let endpoint = endpoints[adoption.token]
            let holds = endpoint.map { isCurrent($0) && $0.clientID == client } ?? false
            let terminals = shown.filter { $0.value == adoption.conversationID }
            if holds, terminals.count == 1, terminals.keys.first == endpoint?.controller?.id {
                continue
            }
            adoptions[client] = nil
            guard holds, var source = endpoint, let controller = source.controller else { continue }
            source.clientID = nil
            source.connectedSince = nil
            source.inboxHeir = adoption.previousClientID
            endpoints[adoption.token] = source
            updateActivity()
            revision &+= 1
            linkLog("link_adoption \(controller.id.uuidString) ended")
            noteLinkChanges(.agentExited)
        }
    }

    // MARK: The question about the Ensemble link

    /// A second Claude Code session asks for a place that is in use. Opens one
    /// question for the terminal. Without an answer nothing changes.
    private func askForLink(
        _ request: CanvasBridgeRequest, source: Endpoint, controllerID: UUID
    ) -> CanvasBridgeResponse {
        var source = source
        if source.keepsLink { return .init(error: CanvasLinkQuestion.keptText) }
        if var question = source.linkQuestion {
            if question.clientID == request.clientID {
                question.lastAsked = now()
                source.linkQuestion = question
                endpoints[request.token] = source
            }
            return .init(error: CanvasLinkQuestion.waitingText)
        }
        let question = CanvasLinkQuestion.request()
        guard agentRequests.open(question, controllerID: controllerID) == .opened else {
            // Too many questions wait here. The next register tries again.
            return .init(error: "Another agent is already connected in this terminal.")
        }
        source.linkQuestion = LinkQuestion(
            request: question, clientID: request.clientID, lastAsked: now())
        endpoints[request.token] = source
        linkLog("link_question \(controllerID.uuidString) opened")
        watchLinkQuestion(token: request.token, key: question.key)
        return .init(error: CanvasLinkQuestion.waitingText)
    }

    /// Closes a question whose session no longer asks, or whose place is free. An
    /// answer also has no use when the terminal shows another conversation.
    private func watchLinkQuestion(token: String, key: UUID) {
        _ = schedule(Self.routeFreshness) { [weak self] in
            guard let self, var source = endpoints[token], let controller = source.controller,
                let question = source.linkQuestion, question.request.key == key
            else { return }
            let asks =
                now().timeIntervalSince(question.lastAsked) < Self.routeFreshness
                && linkPeers.shownConversations()[controller.id] == nil
            guard !asks || !routeHeld(source) else {
                watchLinkQuestion(token: token, key: key)
                return
            }
            closeLinkQuestion(&source, controllerID: controller.id, word: "closed")
            if !asks { source.inboxHeir = nil }
            endpoints[token] = source
        }
    }

    private func closeLinkQuestion(_ source: inout Endpoint, controllerID: UUID, word: String) {
        guard let question = source.linkQuestion else { return }
        source.linkQuestion = nil
        source.inboxHeir = question.clientID
        agentRequests.close(controllerID: controllerID, key: question.request.key)
        linkLog("link_question \(controllerID.uuidString) \(word)")
    }

    /// The answer of the user to `CanvasLinkQuestion`. Call it only from the
    /// two buttons: no tool of an agent, no voice command and no setting may
    /// come here. False when the question is gone.
    @discardableResult
    func answerLinkQuestion(controllerID: UUID, key: UUID, useNew: Bool) -> Bool {
        guard
            let (token, endpoint) = endpoints.first(where: {
                $0.value.controller?.id == controllerID
            }), let question = endpoint.linkQuestion, question.request.key == key,
            endpoint.controller?.generation == endpoint.generation
        else { return false }
        var source = endpoint
        closeLinkQuestion(&source, controllerID: controllerID, word: useNew ? "used_new" : "kept")
        source.inboxHeir = nil
        guard useNew else {
            source.keepsLink = true
            endpoints[token] = source
            return true
        }
        // The new session gets the place here, not at its next register, so no
        // other session can take it first. The messages that wait stay.
        if let old = source.clientID { source.displaced.insert(old) }
        source.clientID = question.clientID
        source.connectedSince = now()
        source.lastSeen = now()
        endpoints[token] = source
        updateActivity()
        revision &+= 1
        noteLinkChanges(.agentConnected)
        scheduleFlush(for: controllerID)
        return true
    }

    // MARK: Delivery and held messages

    private enum DeliveryOutcome: Equatable {
        case accepted
        case rateLimited
        case inboxFull
        /// A Codex peer that has no thread or route yet (it is still starting).
        case notReady
        case cancelled
        /// Codex's queue command failed. A timeout may still have delivered, so it
        /// is not retryable.
        case refused(retryable: Bool)
    }

    /// Hands one message to the target terminal's agent. It records no link
    /// state: callers decide what each outcome means.
    private func deliver(
        _ message: CanvasBridgeMessage, sourceToken: String, targetToken: String
    ) async -> DeliveryOutcome {
        guard var target = endpoints[targetToken] else { return .cancelled }
        sentAt.removeAll { now().timeIntervalSince($0) > 60 }
        guard sentAt.count < 20 else { return .rateLimited }
        if Self.usesInbox(target.provider) {
            guard target.inbox.count < 16 else { return .inboxFull }
            // An `agy` agent learns at its next turn end that a message
            // waits: one marker write for each message. The sync arms a
            // terminal whose first message this is; a later one is armed here.
            let wasArmed = armedTokens.contains(targetToken)
            target.inbox.append(message)
            endpoints[targetToken] = target
            sentAt.append(now())
            if Self.receivesTurnEndNote(target.provider), wasArmed,
                armedTokens.contains(targetToken)
            {
                messageNotes?.arm(targetToken)
            }
            return .accepted
        }
        guard let threadID = target.threadID, let endpoint = target.endpoint,
            let executable = target.executable, endpoint.hasPrefix("unix:///"),
            executable.hasPrefix("/")
        else { return .notReady }
        let reservation = now()
        sentAt.append(reservation)
        let deliveryID = UUID()
        let send = sendToCodex
        let text = message.framedText
        let task = Task { try await send(executable, endpoint, threadID, text) }
        deliveries[deliveryID] = Delivery(
            sourceToken: sourceToken, targetToken: targetToken, task: task)
        defer { deliveries.removeValue(forKey: deliveryID) }
        do {
            try await task.value
        } catch {
            if let index = sentAt.firstIndex(of: reservation) { sentAt.remove(at: index) }
            if task.isCancelled { return .cancelled }
            return .refused(
                retryable: (error as? CanvasCodexSession.SessionError) == .deliveryFailed)
        }
        return .accepted
    }

    private func noteAccepted(_ route: LiveRoute) {
        lastDeliveryProblem[route.target] = nil
        notice = "Message queued. The receiving agent has not acknowledged it."
        recordAccepted(route)
        revision &+= 1
    }

    private func accepted(_ route: LiveRoute) -> CanvasBridgeResponse {
        noteAccepted(route)
        var text = "Queued for the receiving agent. It has not acknowledged the message yet."
        if endpoints.values.contains(where: {
            $0.controller?.id == route.target && $0.provider == "codex"
        }) {
            // `codex queue` holds the message until the current turn ends. Whether it
            // also starts a turn for an agent that is already idle is not proven, so
            // the text covers both cases.
            text +=
                " Codex takes it as a new turn when its current turn ends. If Codex waits idle at its prompt and does not start, start it with terminal_send."
        } else if let peer = endpoints.values.first(where: {
            $0.controller?.id == route.target && Self.receivesTurnEndNote($0.provider)
        }) {
            let name = peer.provider == "grok" ? "A Grok Build" : "An Antigravity"
            text +=
                " \(name) peer is told at the end of its turn that a message waits, and reads it with receive_messages. If it waits idle at its prompt, the user can deliver it from Rafu, or tell it with terminal_send to read its Ensemble messages."
        }
        var delivery = CanvasAgentToolResult(message: text)
        delivery.delivered = true
        return .init(toolResult: delivery)
    }

    /// True while the peer terminal runs and an agent is expected in it, but no
    /// client has connected there yet. A quit agent, a suspended route and a
    /// plain shell are not starting: their senders get an error.
    private func peerIsStarting(_ card: CanvasCardID, token: String?) -> Bool {
        let endpoint = token.flatMap { endpoints[$0] }
        if endpoint?.suspended == true || endpoint?.everConnected == true { return false }
        return expectsAgent(card) || endpoint?.provider != nil
    }

    private func withinStartupGrace(_ token: String) -> Bool {
        guard let since = endpoints[token]?.connectedSince else { return false }
        return now().timeIntervalSince(since) < Self.codexStartupGrace
    }

    /// Queues a message behind the ones already waiting for the same peer.
    private func hold(
        _ message: CanvasBridgeMessage, route: LiveRoute, source: UUID, reason: HoldReason,
        notBefore: Date? = nil
    ) -> CanvasBridgeResponse {
        var queue = held[route.target] ?? []
        guard queue.count < Self.heldLimit else {
            if reason == .linkPaused {
                return .init(
                    error:
                        "\(Self.heldLimit) messages already wait for that peer. Call link_set_state live for that link, then send again."
                )
            }
            return .init(
                error:
                    "\(Self.heldLimit) messages already wait for that peer to connect. Wait until list_connections shows it connected, then send again."
            )
        }
        let current = now()
        queue.append(
            HeldMessage(
                message: message, sourceController: source,
                destination: route.targetCard.rawValue.uuidString, edge: route.edge.id,
                queuedAt: current, notBefore: notBefore ?? current))
        held[route.target] = queue
        logMessage(message, route: route, source: source, state: .held)
        scheduleExpiry()
        revision &+= 1
        // A connected peer with an older queue ahead of this message takes it at once.
        scheduleFlush(for: route.target)
        var result = CanvasAgentToolResult(message: Self.holdText(reason))
        result.delivered = false
        return .init(toolResult: result)
    }

    /// The words a sender sees for a held message. Each says what Rafu waits for.
    private static func holdText(_ reason: HoldReason) -> String {
        let minutes = Int(heldLifetime / 60)
        let tail =
            " If it is still held after \(minutes) minutes, Rafu drops it and the link shows Failed. Do not send it again."
        switch reason {
        case .peerStarting:
            return
                "Held: that peer is not connected yet. Rafu sends the message when it connects."
                + tail
        case .agentNotReady:
            return
                "Held: that peer is connected, but its agent cannot take messages yet. Rafu tries again when it can."
                + tail
        case .retrying:
            return
                "Held: the agent refused the message while it starts. Rafu tries again every few seconds."
                + tail
        case .orderedBehind:
            return "Held: earlier messages for that peer go first. Rafu sends them in order." + tail
        case .linkPaused:
            return
                "Held: the link is paused. Rafu sends it when the link is Live again: call link_set_state live when the user wants that."
                + " If it is still held after \(minutes) minutes, Rafu drops it and list_connections shows lastDelivery expired. Do not send it again."
        }
    }

    /// True while the message waits only because its link is paused.
    private func isOnPausedLink(_ message: HeldMessage) -> Bool {
        guard let route = route(of: message) else { return false }
        return !isEnabled(route.edge.id, in: route.board)
    }

    /// The oldest held message that its link lets through now, or one whose
    /// link is gone, for `flushHeld` to drop.
    private func nextHeld(for target: UUID) -> HeldMessage? {
        held[target]?.first { !isOnPausedLink($0) }
    }

    /// Adds a message to the logs of its two terminals, or marks it delivered
    /// there. A terminal that is gone gets no entry, because nothing would
    /// clear it.
    private func logMessage(
        _ message: CanvasBridgeMessage, route: LiveRoute, source: UUID,
        state: ChatPeerMessage.State
    ) {
        guard let id = UUID(uuidString: message.id) else { return }
        func party(_ controllerID: UUID, _ card: CanvasCardID) -> ChatPeerMessageLog.Party {
            let end = CanvasBridgeMessage(
                id: message.id, source: card.rawValue.uuidString, text: "",
                sourceMention: route.board.cards.first { $0.id == card }.map {
                    CanvasBridgePeer.mention(for: $0.title)
                })
            return .init(
                controllerID: controllerID, cardID: card,
                // The form of the message's first line: the session file readers
                // give the same name, and the chat matches the two by it.
                name: end.safeSourceMention ?? end.source,
                keepsLog: endpoints.values.contains { $0.controller?.id == controllerID })
        }
        peerLog.record(
            id: id, date: now(), text: message.text, state: state,
            from: party(source, route.sourceCard), to: party(route.target, route.targetCard))
    }

    private func scheduleFlush(for target: UUID) {
        guard let head = nextHeld(for: target), now() >= head.notBefore,
            !flushing.contains(target)
        else { return }
        flushing.insert(target)
        Task { [weak self] in await self?.flushHeld(target) }
    }

    /// Sends the held messages for `target` in order, stopping at the first one
    /// the peer cannot take yet. Never records a failure for a start-up wait.
    private func flushHeld(_ target: UUID) async {
        defer { flushing.remove(target) }
        while let next = nextHeld(for: target) {
            guard now() >= next.notBefore else { return }
            // The sender or the link can be gone since the message was held.
            guard let route = route(of: next), route.target == target,
                hasLiveEndpoint(next.sourceController),
                let sourceToken = endpoints.first(where: {
                    $0.value.controller?.id == next.sourceController
                })?.key
            else {
                dropHeld(next)
                continue
            }
            guard hasLiveEndpoint(target),
                let targetToken = endpoints.first(where: { $0.value.controller?.id == target })?.key
            else { return }
            let outcome = await deliver(
                next.message, sourceToken: sourceToken, targetToken: targetToken)
            switch outcome {
            case .accepted:
                removeHeld(next.message.id, from: target)
                logMessage(
                    next.message, route: route, source: next.sourceController, state: .delivered)
                noteAccepted(route)
            case .cancelled:
                dropHeld(next)
            case .rateLimited, .inboxFull, .notReady:
                return
            case .refused(let retryable):
                if retryable, withinStartupGrace(targetToken) {
                    retryHeld(next.message.id, in: target, after: Self.retryInterval)
                    return
                }
                dropHeld(next)
                notice = "Codex could not accept the message. Check its terminal."
                recordFailure(route, "Codex could not accept the message. Check its terminal.")
                lastDeliveryProblem[target] = "failed"
            }
        }
    }

    private func removeHeld(_ id: String, from target: UUID) {
        let kept = (held[target] ?? []).filter { $0.message.id != id }
        held[target] = kept.isEmpty ? nil : kept
        scheduleExpiry()
        revision &+= 1
    }

    private func retryHeld(_ id: String, in target: UUID, after delay: TimeInterval) {
        guard let index = held[target]?.firstIndex(where: { $0.message.id == id }) else { return }
        held[target]?[index].notBefore = now().addingTimeInterval(delay)
    }

    /// Drops held messages that no longer have a way to go, and their log
    /// entries: they were never delivered. The closure gets the target
    /// terminal and the message.
    private func dropHeld(where isDropped: (UUID, HeldMessage) -> Bool) {
        var dropped: Set<UUID> = []
        for (target, queue) in held {
            var kept: [HeldMessage] = []
            for message in queue {
                if isDropped(target, message) {
                    if let id = UUID(uuidString: message.message.id) { dropped.insert(id) }
                } else {
                    kept.append(message)
                }
            }
            held[target] = kept.isEmpty ? nil : kept
        }
        guard !dropped.isEmpty else { return }
        peerLog.discard(dropped)
        scheduleExpiry()
        revision &+= 1
    }

    private func dropHeld(_ message: HeldMessage) {
        dropHeld { $1.message.id == message.message.id }
    }

    /// Drops held messages whose link is gone (removed, or a card that left
    /// the board). A message on a paused link stays.
    private func purgeUnroutableHeld() {
        dropHeld { [self] _, message in route(of: message) == nil }
    }

    /// Number of messages waiting for the peer terminal. A count, never a body.
    func heldMessageCount(for controllerID: UUID) -> Int { held[controllerID]?.count ?? 0 }

    /// Drops held messages the peer never took in `heldLifetime`, and marks their
    /// links Failed: this is a real failure. One timer calls it; a test calls it
    /// after it moves the clock.
    func expireHeldMessages() {
        let current = now()
        for (target, queue) in held {
            let expired = queue.filter {
                current.timeIntervalSince($0.queuedAt) >= Self.heldLifetime
            }
            guard !expired.isEmpty else { continue }
            lastDeliveryProblem[target] = "expired"
            for message in expired {
                recordFailure(
                    liveRoute(from: message.sourceController, cardID: message.destination),
                    "The peer did not connect in time. Send the message again.")
            }
        }
        dropHeld { current.timeIntervalSince($1.queuedAt) >= Self.heldLifetime }
        scheduleExpiry()
        revision &+= 1
    }

    /// One timer, for the oldest held message. There is no polling.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        guard let oldest = held.values.flatMap({ $0 }).map(\.queuedAt).min() else { return }
        let wait = max(0, oldest.addingTimeInterval(Self.heldLifetime).timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.expireHeldMessages()
        }
    }

    // MARK: Agent tools (X4)

    /// Rafu's own `claude` launcher announces a start that carries the Rafu
    /// channel flag. This is the only trigger for `CanvasChannelPromptConfirmer`.
    /// The launcher sends no terminal content, and a launch announcement from any
    /// other provider is ignored.
    ///
    /// The wrapper sends this before `execve`, so no Claude client is registered
    /// yet. A `launch` while a Claude client is bound and fresh (the same
    /// freshness rule as `register`) is refused: an agent in the terminal can read
    /// the token and must not be able to open a new watch for its own Claude.
    /// The launcher asks before it starts Codex's server with full access.
    /// Yes only once per approved request for this terminal's node, with the
    /// Settings switch on and Agent control not Off.
    private func fullAccessGrant(
        _ request: CanvasBridgeRequest, controller: WorkspaceTerminalController
    ) -> CanvasBridgeResponse {
        let refusal = CanvasBridgeResponse(error: CanvasAgentFullAccess.noGrantNotice)
        guard request.provider == "codex", let place = location(of: controller.id) else {
            return refusal
        }
        // Consume first: a refused start never leaves a grant behind.
        let granted = CanvasFullAccessTerminals.shared.consumeGrant(place.card.id, now: now())
        guard granted, CanvasFullAccessPreference.isOn(), place.board.agentControlMode != .off
        else { return refusal }
        return .init()
    }

    /// The launcher asks, before each `claude` or `codex` start in this
    /// terminal, which account the node uses. Each refusal makes the launcher
    /// start nothing; only the `none` answer keeps today's environment.
    private func agentProfileAnswer(
        _ request: CanvasBridgeRequest, controller: WorkspaceTerminalController
    ) async -> CanvasBridgeResponse {
        guard let provider = request.provider, let kind = AgentProfileKind(rawValue: provider)
        else { return .init(error: "Only claude and codex have agent profiles.") }
        guard let place = location(of: controller.id) else {
            return .init(error: "This terminal session is no longer available.")
        }
        let answer = await CanvasAgentProfiles.current.answer(
            at: CanvasAgentProfilePlace(
                board: place.board.id, card: place.card.id,
                workspace: place.session.canvas.workspace),
            kind: kind, recordsUse: request.attached == true)
        return .init(agentProfile: answer)
    }

    private func recordClaudeLaunch(
        _ request: CanvasBridgeRequest, controller: WorkspaceTerminalController,
        source: Endpoint
    ) -> CanvasBridgeResponse {
        guard request.provider == "claude", location(of: controller.id) != nil else {
            return .init()
        }
        var source = source
        releaseEndedHolder(&source, token: request.token, controllerID: controller.id)
        if source.clientID != nil,
            now().timeIntervalSince(source.lastSeen) < Self.routeFreshness
        {
            channelPrompt.noteLaunchRefused()
            return .init(error: "Another agent is already connected in this terminal.")
        }
        let id = controller.id
        // The board is looked up at every sample, not once: the user may move
        // the terminal to another Ensemble, or switch its Agent control, after
        // the launch. A terminal with no board reads as Off.
        let io =
            terminalIO?(controller)
            ?? CanvasChannelPromptConfirmer.TerminalIO(
                read: { [weak controller] in CanvasChannelPromptConfirmer.rows(of: controller) },
                sendReturn: { [weak controller] in controller?.sendReturn() ?? false })
        channelPrompt.recordLaunch(
            controllerID: id,
            hooks: .init(
                mode: { [weak self] in self?.location(of: id)?.board.agentControlMode ?? .off },
                settingOn: { CanvasChannelPromptPreference.isOn() },
                read: io.read, sendReturn: io.sendReturn,
                notice: { [weak self] message, tone in
                    self?.location(of: id)?.board.showNotice(message, tone: tone)
                }
            ))
        return .init()
    }

    /// Remembers the Claude Code process of a client that has the place now. Not
    /// for a conversation that the terminal shows after `/resume`: the Claude Code
    /// that started in the terminal still runs then.
    private func noteHolder(_ request: CanvasBridgeRequest, peer: ProcessIdentity) async {
        func isHolder() -> Bool {
            endpoints[request.token]?.clientID == request.clientID
                && adoptions[request.clientID] == nil
        }
        guard request.provider == "claude", isHolder(),
            endpoints[request.token]?.holder?.clientID != request.clientID,
            let claude = await linkPeers.claude(peer), isHolder()
        else { return }
        endpoints[request.token]?.holder = Holder(clientID: request.clientID, claude: claude)
    }

    /// Frees the place at once when the Claude Code that has it ended with no
    /// `unregister`, so that a new one does not wait for `routeFreshness`. The
    /// kernel is the only proof. A Claude Code that runs keeps its place, so an
    /// agent cannot open a new watch for its own Claude.
    private func releaseEndedHolder(
        _ source: inout Endpoint, token: String, controllerID: UUID
    ) {
        guard let holder = source.holder, holder.clientID == source.clientID,
            source.provider == "claude", !linkPeers.isRunning(holder.claude)
        else { return }
        linkLog("link_holder \(controllerID.uuidString) ended")
        releaseClient(&source, token: token, controllerID: controllerID)
    }

    private func releaseClient(_ source: inout Endpoint, token: String, controllerID: UUID) {
        source.clientID = nil
        source.holder = nil
        source.connectedSince = nil
        if source.linkQuestion == nil {
            source.inbox = []
        } else {
            closeLinkQuestion(&source, controllerID: controllerID, word: "closed")
        }
        // The supervisor still runs: its bound thread stays until `release`.
        if !source.boundBySupervisor { source.threadID = nil }
        source.lastSeen = now()
        endpoints[token] = source
        updateActivity()
        revision &+= 1
        noteLinkChanges(.agentExited)
    }

    /// Rafu's own code started `agy` in this terminal: an Agent Terminal spec
    /// with provider Antigravity, or an `agy` launch line that an Ensemble
    /// tool typed. This is the only trigger for the `agy` folder-trust watch;
    /// a hand-typed `agy` never calls it. `remove(_:)` ends the watch when the
    /// terminal closes or its process ends.
    func recordAntigravityLaunch(_ controller: WorkspaceTerminalController) {
        let id = controller.id
        let io =
            terminalIO?(controller)
            ?? CanvasChannelPromptConfirmer.TerminalIO(
                read: { [weak controller] in CanvasChannelPromptConfirmer.rows(of: controller) },
                sendReturn: { [weak controller] in controller?.sendReturn() ?? false })
        channelPrompt.recordLaunch(
            controllerID: id,
            hooks: .init(
                // Looked up at every sample. `nil` (no board) is an Agent
                // Terminal tab; a released bridge reads as Off.
                mode: { [weak self] in
                    guard let self else { return .off }
                    return self.location(of: id)?.board.agentControlMode
                },
                settingOn: { AntigravityFolderTrustPreference.isOn() },
                read: io.read, sendReturn: io.sendReturn,
                // A terminal with no board has no notice surface; the
                // confirmer still logs the state.
                notice: { [weak self] message, tone in
                    self?.location(of: id)?.board.showNotice(message, tone: tone)
                },
                kind: .antigravityTrust))
    }

    /// True when a Live message link connects the caller's node to `cardID`.
    func hasLiveRoute(from controllerID: UUID, to cardID: String) -> Bool {
        guard let target = liveTarget(from: controllerID, cardID: cardID) else { return false }
        return hasLiveEndpoint(target)
    }

    /// True after the terminal's private bridge shell was prepared; the shell
    /// process starts in the same main-actor turn.
    func hasBootstrap(controllerID: UUID) -> Bool { directories[controllerID] != nil }

    /// True when the terminal is an Ensemble terminal node.
    func isEnsembleTerminal(_ controllerID: UUID) -> Bool { location(of: controllerID) != nil }

    /// The profile account of an Ensemble node for `kind`, or `nil` for the
    /// default account and for a terminal that is not a node.
    func agentProfileName(controllerID: UUID, kind: AgentProfileKind) -> String? {
        guard let place = location(of: controllerID) else { return nil }
        let profiles = CanvasAgentProfiles.current
        return profiles.agentName(
            profiles.account(
                at: CanvasAgentProfilePlace(
                    board: place.board.id, card: place.card.id,
                    workspace: place.session.canvas.workspace),
                kind: kind))
    }

    /// The agent CLI connected in a terminal, if any.
    func connectedProvider(controllerID: UUID) -> String? {
        guard hasLiveEndpoint(controllerID) else { return nil }
        return endpoints.values.first { $0.controller?.id == controllerID }?.provider
    }

    /// Since when the Codex relay of a terminal gives Rafu each request that a
    /// person must answer. Nil when it does not: no relay, a suspended route,
    /// a session that the relay did not bind, or another agent. It does not
    /// ask for a fresh client: the relay sends nothing while it is idle.
    func codexRequestsSince(controllerID: UUID) -> Date? {
        endpoints.values.first { endpoint in
            guard let controller = endpoint.controller else { return false }
            return controller.id == controllerID && controller.generation == endpoint.generation
                && endpoint.provider == "codex" && endpoint.boundBySupervisor
                && endpoint.threadID != nil && endpoint.endpoint != nil && !endpoint.suspended
        }?.requestsSince
    }

    /// The Codex thread id the bridge captured for the terminal, if a live
    /// Codex client registered there. `agent_configure` resumes it.
    func codexThreadID(controllerID: UUID) -> String? {
        guard hasLiveEndpoint(controllerID) else { return nil }
        let endpoint = endpoints.values.first { $0.controller?.id == controllerID }
        guard endpoint?.provider == "codex" else { return nil }
        return endpoint?.threadID
    }

    private func location(of controllerID: UUID) -> Location? {
        if let resolveLocation { return resolveLocation(controllerID) }
        for snapshot in WorkspaceWindowRegistry.shared.sessionSnapshots() {
            for board in snapshot.session.canvas.boards.values {
                for card in board.cards {
                    if case .terminal(let groupID) = card.content,
                        snapshot.session.terminal.terminalGroup(groupID)?.panes.first?.sessionID
                            == controllerID
                    {
                        return (snapshot.session, board, card)
                    }
                }
            }
        }
        return nil
    }

    /// `listsUnlinked` adds the agents that a `send_message` can link.
    private func peers(for controllerID: UUID, listsUnlinked: Bool = false) -> [CanvasBridgePeer] {
        guard let source = location(of: controllerID) else { return [] }
        let unlinked =
            listsUnlinked && source.board.agentControlMode != .off
            ? unlinkedAgents(from: controllerID).filter {
                !linksRemovedByUser.contains([source.card.id, $0.card.id])
            }.prefix(20) : []
        let states = linkStates(in: source.board)
        var seen = Set<CanvasCardID>()
        var peers: [CanvasBridgePeer] = source.board.connections.compactMap { edge in
            let other =
                edge.from == source.card.id ? edge.to : edge.to == source.card.id ? edge.from : nil
            guard let other, seen.insert(other).inserted,
                let card = source.board.cards.first(where: { $0.id == other })
            else { return nil }
            let targetID = liveTarget(from: controllerID, cardID: card.id.rawValue.uuidString)
            // Also for a paused link: the sender sees what waits or expired there.
            let queueID = messageRoute(from: controllerID, cardID: card.id.rawValue.uuidString)?
                .target
            let connected = targetID.map { hasLiveEndpoint($0) } ?? false
            let provider =
                connected
                ? endpoints.values.first(where: {
                    $0.controller?.id == targetID
                })?.provider : nil
            return CanvasBridgePeer(
                id: card.id.rawValue.uuidString,
                title: String(String.UnicodeScalarView(card.title.unicodeScalars.prefix(40))),
                kind: card.content.kindName,
                connected: connected, provider: provider,
                mention: connected && provider != nil
                    ? CanvasBridgePeer.mention(for: card.title) : nil,
                linkState: states[edge.id]?.word.lowercased() ?? "related",
                pending: queueID.map { heldMessageCount(for: $0) },
                lastDelivery: queueID.flatMap { lastDeliveryProblem[$0] },
                profile: provider.flatMap(AgentProfileKind.init(rawValue:)).flatMap { kind in
                    let profiles = CanvasAgentProfiles.current
                    return profiles.agentName(
                        profiles.account(
                            at: CanvasAgentProfilePlace(
                                board: source.board.id, card: card.id,
                                workspace: source.session.canvas.workspace),
                            kind: kind))
                },
                linkReason: states[edge.id]?.reasonCode,
                next: edge.isMessageLink
                    ? CanvasAgentActions.nextCall(
                        for: card, on: source.board, session: source.session)
                    : unlinked.contains { $0.card.id == card.id } ? Self.sendMakesLinkText : nil)
        }
        peers += unlinked.filter { !seen.contains($0.card.id) }.map { agent in
            CanvasBridgePeer(
                id: agent.card.id.rawValue.uuidString,
                title: String(String.UnicodeScalarView(agent.card.title.unicodeScalars.prefix(40))),
                kind: agent.card.content.kindName, connected: false, provider: agent.provider,
                mention: CanvasBridgePeer.mention(for: agent.card.title), linkState: "not_linked",
                next: Self.sendMakesLinkText)
        }
        // Bound both the launcher response and the MCP result's second JSON encoding.
        if let encoded = try? JSONEncoder().encode(CanvasBridgeResponse(peers: peers)),
            encoded.count > 24 * 1_024
        {
            peers = peers.map { peer in
                var bounded = peer
                bounded.title = String(
                    String.UnicodeScalarView(peer.title.unicodeScalars.prefix(16)))
                bounded.next = nil
                return bounded
            }
        }
        if let encoded = try? JSONEncoder().encode(CanvasBridgeResponse(peers: peers)),
            encoded.count > 24 * 1_024
        {
            peers = peers.map { peer in
                var bounded = peer
                bounded.title = String(
                    String.UnicodeScalarView(peer.title.unicodeScalars.prefix(8)))
                return bounded
            }
        }
        return peers
    }

    private func hasLiveEndpoint(_ controllerID: UUID) -> Bool {
        endpoints.values.contains { endpoint in
            guard let controller = endpoint.controller else { return false }
            return controller.id == controllerID && controller.generation == endpoint.generation
                && !endpoint.suspended && endpoint.clientID != nil
                && now().timeIntervalSince(endpoint.lastSeen) < 15
                && location(of: controllerID) != nil
        }
    }

    static let codexExecutableNames: Set<String> = ["codex", "codex.js"]

    private static func validCodexRoute(endpoint: String?, executable: String?) -> Bool {
        // The supervisor sends the resolved path (symlinks followed). The npm
        // package installs `codex` as a link to `@openai/codex/bin/codex.js`, so
        // that name must bind too; a Homebrew or standalone install ends in `codex`.
        guard let endpoint, let executable, executable.hasPrefix("/"),
            Self.codexExecutableNames.contains(URL(fileURLWithPath: executable).lastPathComponent),
            endpoint.hasPrefix("unix:///tmp/rafu-cdx-"), endpoint.hasSuffix("/socket")
        else { return false }
        let suffix = endpoint.dropFirst("unix:///tmp/rafu-cdx-".count).dropLast("/socket".count)
        return UUID(uuidString: String(suffix)) != nil
    }

    private struct LiveRoute {
        let edge: CanvasConnection
        let board: CanvasBoardState
        let sourceCard: CanvasCardID
        let targetCard: CanvasCardID
        let target: UUID
    }

    /// The route over a link that is not paused.
    private func liveRoute(from controllerID: UUID, cardID: String) -> LiveRoute? {
        messageRoute(from: controllerID, cardID: cardID) { [self] edge, board in
            isEnabled(edge.id, in: board)
        }
    }

    /// The route of a held message, on the link it was sent on. `nil` when
    /// that link is gone; it can be paused.
    private func route(of message: HeldMessage) -> LiveRoute? {
        messageRoute(from: message.sourceController, cardID: message.destination) { edge, _ in
            edge.id == message.edge
        }
    }

    /// The peers on a paused link whose name gives this mention.
    private func pausedPeerIDs(for controllerID: UUID, mention: String) -> [String] {
        guard let source = location(of: controllerID) else { return [] }
        return source.board.cards.compactMap { card in
            let id = card.id.rawValue.uuidString
            guard CanvasBridgePeer.mention(for: card.title) == mention.lowercased(),
                liveRoute(from: controllerID, cardID: id) == nil,
                messageRoute(from: controllerID, cardID: id) != nil
            else { return nil }
            return id
        }
    }

    /// The route over the first message link that `accepts` takes, paused or not.
    private func messageRoute(
        from controllerID: UUID, cardID: String,
        accepts: (CanvasConnection, CanvasBoardState) -> Bool = { _, _ in true }
    ) -> LiveRoute? {
        guard let source = location(of: controllerID), let uuid = UUID(uuidString: cardID),
            let edge = source.board.connections.first(where: {
                $0.behavior == .session && accepts($0, source.board)
                    && (($0.from == source.card.id && $0.to.rawValue == uuid)
                        || ($0.to == source.card.id && $0.from.rawValue == uuid))
            }),
            let card = source.board.cards.first(where: {
                $0.id == (edge.from == source.card.id ? edge.to : edge.from)
            }), case .terminal(let groupID) = card.content,
            let target = source.session.terminal.terminalGroup(groupID)?.panes.first?.sessionID
        else { return nil }
        return LiveRoute(
            edge: edge, board: source.board, sourceCard: source.card.id, targetCard: card.id,
            target: target)
    }

    /// The call that starts the peer again, when its terminal does not run.
    private func startHint(from controllerID: UUID, cardID: String) -> String {
        guard let source = location(of: controllerID),
            let id = UUID(uuidString: cardID),
            let card = source.board.cards.first(where: { $0.id.rawValue == id })
        else { return "" }
        return CanvasAgentActions.startHint(
            [card], on: source.board, session: source.session, own: source.card.id)
    }

    /// The same for the linked peers whose name gives this mention.
    private func startHint(from controllerID: UUID, mention: String) -> String {
        guard let source = location(of: controllerID) else { return "" }
        let linked = Set(
            source.board.connections.filter {
                $0.isMessageLink && ($0.from == source.card.id || $0.to == source.card.id)
            }
            .flatMap { [$0.from, $0.to] })
        let cards = source.board.cards.filter {
            $0.id != source.card.id && linked.contains($0.id)
                && CanvasBridgePeer.mention(for: $0.title) == mention.lowercased()
        }
        return CanvasAgentActions.startHint(
            cards, on: source.board, session: source.session, own: source.card.id)
    }

    private func liveTarget(from controllerID: UUID, cardID: String) -> UUID? {
        liveRoute(from: controllerID, cardID: cardID)?.target
    }

    // MARK: Antigravity messages that wait

    /// The number of Ensemble messages that wait for the `agy` agent of a
    /// terminal on a live link. `0` for every other terminal.
    func antigravityWaitingCount(for controllerID: UUID) -> Int {
        antigravityWaiting[controllerID] ?? 0
    }

    /// The Ensemble that shows a terminal node, or `nil`.
    func ensembleBoard(controllerID: UUID) -> CanvasBoardState? {
        location(of: controllerID)?.board
    }

    /// Recomputes which `agy` terminals have messages that wait, deletes the
    /// marker of each terminal that has none left (drained, paused link,
    /// route reset, terminal gone), and reports changed counts. Runs after
    /// each change of the terminal capabilities and of a link. Never reads
    /// or keeps message text.
    private func syncAntigravityMessages() {
        var waiting: [UUID: Int] = [:]
        var tokens: Set<String> = []
        let current = now()
        for (token, endpoint) in endpoints {
            guard Self.receivesTurnEndNote(endpoint.provider), !endpoint.inbox.isEmpty,
                !endpoint.suspended,
                endpoint.clientID != nil,
                current.timeIntervalSince(endpoint.lastSeen) < Self.routeFreshness,
                let controller = endpoint.controller,
                controller.generation == endpoint.generation
            else { continue }
            let id = controller.id
            let count = endpoint.inbox.count(where: { message in
                guard let sender = liveTarget(from: id, cardID: message.source) else {
                    return false
                }
                return hasLiveEndpoint(sender)
            })
            guard count > 0 else { continue }
            waiting[id] = count
            tokens.insert(token)
        }
        if let messageNotes {
            for token in armedTokens.subtracting(tokens) { messageNotes.clear(token) }
            // A first message, a resumed link or a sender that came back.
            for token in tokens.subtracting(armedTokens) { messageNotes.arm(token) }
        }
        armedTokens = tokens
        syncMessageWaiters(waiting: waiting)
        guard waiting != antigravityWaiting else { return }
        let changed = Set(waiting.keys).union(antigravityWaiting.keys).filter {
            waiting[$0] != antigravityWaiting[$0]
        }
        antigravityWaiting = waiting
        guard let report = onAntigravityWaitingChanged else { return }
        // The next turn: the caller may be in the middle of a request.
        Task { @MainActor in
            for id in changed { report(id) }
        }
    }
}

// MARK: - Antigravity message waiter

extension CanvasLiveBridge {
    private typealias WaitCode = CanvasBridgeMessageWait.Code

    /// True while a waiter is registered for the terminal: a request is
    /// held, or the last one came less than `freshSeconds` ago.
    func hasMessageWaiter(controllerID: UUID) -> Bool {
        messageWaiterControllers.contains(controllerID)
    }

    /// True while a waiter is registered, or the last one woke with
    /// `messages` less than `seconds` ago. The nudge holds its typed line
    /// back then.
    func messageWaiterHolds(controllerID: UUID, within seconds: TimeInterval) -> Bool {
        if hasMessageWaiter(controllerID: controllerID) { return true }
        guard let woke = waiterWoke[controllerID] else { return false }
        return now().timeIntervalSince(woke) < seconds
    }

    /// True while a waiter is registered, or the last one ended less than
    /// `freshSeconds` ago. The nudge then reads a leftover OSC `working` by
    /// the hook session.
    func messageWaiterRecent(controllerID: UUID) -> Bool {
        if hasMessageWaiter(controllerID: controllerID) { return true }
        guard let ended = waiterEnded[controllerID] else { return false }
        return now().timeIntervalSince(ended) < CanvasBridgeMessageWait.freshSeconds
    }

    private func isRegistered(_ waiter: MessageWaiter, at date: Date) -> Bool {
        waiter.final == nil
            && (waiter.pending != nil
                || date.timeIntervalSince(waiter.lastRequest) < CanvasBridgeMessageWait.freshSeconds)
    }

    private func hasRegisteredWaiter(token: String, at date: Date) -> Bool {
        messageWaiters[token].map { isRegistered($0, at: date) } ?? false
    }

    /// `stop_no_link` when the terminal has no message link, `stop_paused`
    /// when each of its links is paused, else `nil`.
    private func waitLinkStop(_ controllerID: UUID) -> WaitCode? {
        guard let place = location(of: controllerID) else { return .stopNoLink }
        let links = place.board.connections.filter {
            $0.behavior == .session && ($0.from == place.card.id || $0.to == place.card.id)
        }
        guard !links.isEmpty else { return .stopNoLink }
        guard links.contains(where: { isEnabled($0.id, in: place.board) }) else {
            return .stopPaused
        }
        return nil
    }

    /// One `wait_messages` request. The waiter may wait only on the route
    /// of its own token; the answer is a fixed word.
    private func handleMessageWait(
        _ request: CanvasBridgeRequest, source: Endpoint, controller: WorkspaceTerminalController
    ) async -> WaitCode {
        let token = request.token
        let current = now()
        // A waiter that the bridge ended between two requests gets its word.
        if let existing = messageWaiters[token], existing.clientID == request.clientID,
            let final = existing.final
        {
            dropWaiter(token)
            return final
        }
        guard source.provider == "agy", let agentClientID = source.clientID, !source.suspended,
            current.timeIntervalSince(source.lastSeen) < Self.routeFreshness
        else {
            // Fixed words only: which check refused the waiter.
            let detail =
                source.provider != "agy"
                ? "provider"
                : source.clientID == nil ? "no-client" : source.suspended ? "suspended" : "stale"
            linkLog("message_wait \(controller.id.uuidString) stop_not_agent \(detail)")
            return .stopNotAgent
        }
        if let stop = waitLinkStop(controller.id) {
            linkLog("message_wait \(controller.id.uuidString) \(stop.rawValue)")
            return stop
        }
        if let existing = messageWaiters[token], existing.clientID != request.clientID {
            guard !isRegistered(existing, at: current) else {
                linkLog("message_wait \(controller.id.uuidString) stop_other_waiter same-route")
                return .stopOtherWaiter
            }
            // The old waiter went quiet; its freshness timer did not run yet.
            expireWaiter(token)
            dropWaiter(token)
        }
        if let existing = messageWaiters[token], existing.agentClientID != agentClientID {
            // A new tool server owns the route: this waiter belongs to the old one.
            endWaiter(token, .stopNotAgent)
            dropWaiter(token)
            return .stopNotAgent
        }
        let isNew = messageWaiters[token] == nil
        if isNew {
            let others = messageWaiters.count {
                $0.key != token && isRegistered($0.value, at: current)
            }
            guard others < CanvasBridgeMessageWait.maximumWaiters else {
                linkLog("message_wait \(controller.id.uuidString) stop_other_waiter cap")
                return .stopOtherWaiter
            }
        }
        if antigravityWaiting[controller.id, default: 0] > 0 {
            if isNew {
                noteWaiterEnded(token: token, controllerID: controller.id, code: .messages)
            } else {
                endWaiter(token, .messages)
                dropWaiter(token)
            }
            syncAntigravityMessages()
            return .messages
        }
        // The same waiter never holds two requests: answer the older one.
        if let older = messageWaiters[token]?.pending {
            messageWaiters[token]?.pending = nil
            older.continuation.resume(returning: .none)
        }
        let holdID = UUID()
        let code = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<WaitCode, Never>) in
                var waiter =
                    messageWaiters[token]
                    ?? MessageWaiter(
                        clientID: request.clientID, agentClientID: agentClientID,
                        controllerID: controller.id, registeredAt: current, lastRequest: current)
                waiter.lastRequest = current
                waiter.pending = (holdID, continuation)
                waiter.timer?.cancel()
                waiter.timer = schedule(CanvasBridgeMessageWait.holdSeconds) { [weak self] in
                    self?.holdEnded(token, holdID)
                }
                messageWaiters[token] = waiter
                if isNew {
                    linkLog("message_wait \(controller.id.uuidString) waiter_registered")
                    noteWaiterChange(controller.id)
                    // The arm marker goes: a waiter is registered now.
                    syncAntigravityMessages()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.holdEnded(token, holdID) }
        }
        return code
    }

    /// Removes a waiter entry and its timer. It resumes nothing: callers
    /// end a held request first.
    private func dropWaiter(_ token: String) {
        messageWaiters.removeValue(forKey: token)?.timer?.cancel()
    }

    /// The hold of one request ended (its timer, or its task was cancelled):
    /// answer `none`. The waiter stays registered for `freshSeconds` after
    /// that request.
    private func holdEnded(_ token: String, _ holdID: UUID) {
        guard var waiter = messageWaiters[token], let pending = waiter.pending,
            pending.id == holdID
        else { return }
        waiter.pending = nil
        waiter.timer?.cancel()
        let left =
            CanvasBridgeMessageWait.freshSeconds - now().timeIntervalSince(waiter.lastRequest)
        waiter.timer = schedule(max(left, 0.5)) { [weak self] in self?.expireWaiter(token) }
        messageWaiters[token] = waiter
        pending.continuation.resume(returning: .none)
    }

    /// The freshness timer: a waiter that sent no request for
    /// `freshSeconds` is lost (a kill, `/clear`, a compaction). An entry
    /// that already has its final word is only removed.
    private func expireWaiter(_ token: String) {
        guard let waiter = messageWaiters[token], waiter.pending == nil else { return }
        if waiter.final != nil {
            messageWaiters[token] = nil
            return
        }
        let current = now()
        let quiet = current.timeIntervalSince(waiter.lastRequest)
        guard quiet >= CanvasBridgeMessageWait.freshSeconds else {
            messageWaiters[token]?.timer = schedule(CanvasBridgeMessageWait.freshSeconds - quiet) {
                [weak self] in self?.expireWaiter(token)
            }
            return
        }
        messageWaiters[token] = nil
        let id = waiter.controllerID
        waiterEnded[id] = current
        // A waiter that reached its own time limit ended normally.
        let age = current.timeIntervalSince(waiter.registeredAt)
        if age >= CanvasBridgeMessageWait.totalLimit - 60 {
            waitBudgets[token]?.noteNormalEnd()
            linkLog("message_wait \(id.uuidString) waiter_timeout")
        } else {
            var budget = waitBudgets[token] ?? .init()
            let typedOnly = budget.noteLoss(at: current, agentClientID: waiter.agentClientID)
            waitBudgets[token] = budget
            linkLog("message_wait \(id.uuidString) waiter_lost")
            if typedOnly { linkLog("message_wait \(id.uuidString) typed_line_only") }
        }
        noteWaiterChange(id)
        syncAntigravityMessages()
    }

    /// Gives a registered waiter its final word: at once when a request is
    /// held, else at its next request. The caller syncs.
    private func endWaiter(_ token: String, _ code: WaitCode) {
        guard var waiter = messageWaiters[token], waiter.final == nil else { return }
        waiter.timer?.cancel()
        if let pending = waiter.pending {
            messageWaiters[token] = nil
            pending.continuation.resume(returning: code)
        } else {
            waiter.final = code
            waiter.timer = schedule(CanvasBridgeMessageWait.freshSeconds) { [weak self] in
                self?.expireWaiter(token)
            }
            messageWaiters[token] = waiter
        }
        noteWaiterEnded(token: token, controllerID: waiter.controllerID, code: code)
    }

    /// Records a normal end: the times, the budget and one log word.
    private func noteWaiterEnded(token: String, controllerID: UUID, code: WaitCode) {
        let current = now()
        waiterEnded[controllerID] = current
        if code == .messages {
            waiterWoke[controllerID] = current
            waitBudgets[token]?.noteNormalEnd()
            linkLog("message_wait \(controllerID.uuidString) waiter_woke")
        } else {
            linkLog("message_wait \(controllerID.uuidString) waiter_stopped \(code.rawValue)")
        }
        noteWaiterChange(controllerID)
    }

    /// Updates the observed set and tells the nudge and the activity store
    /// on the next main-actor turn.
    private func noteWaiterChange(_ controllerID: UUID) {
        let current = now()
        let registered = Set(
            messageWaiters.values.filter { isRegistered($0, at: current) }.map(\.controllerID))
        if registered != messageWaiterControllers { messageWaiterControllers = registered }
        guard let report = onMessageWaiterChanged else { return }
        Task { @MainActor in report(controllerID) }
    }

    /// Part of `syncAntigravityMessages`: ends the waiters whose route
    /// changed (a message waits, a paused or removed link, a new or gone
    /// tool server), then writes or deletes the arm markers.
    private func syncMessageWaiters(waiting: [UUID: Int]) {
        for (token, waiter) in messageWaiters where waiter.final == nil {
            let endpoint = endpoints[token]
            var code: WaitCode?
            if let endpoint, let controller = endpoint.controller,
                controller.generation == endpoint.generation, !endpoint.suspended,
                endpoint.provider == "agy", endpoint.clientID == waiter.agentClientID
            {
                if let stop = waitLinkStop(controller.id) {
                    code = stop
                } else if waiter.pending != nil, waiting[controller.id, default: 0] > 0 {
                    code = .messages
                }
            } else {
                code = .stopNotAgent
            }
            if let code { endWaiter(token, code) }
        }
        syncWaitMarkers()
    }

    /// The `agy` routes that Rafu may ask for a waiter: a connected `agy`
    /// tool server on a live link, with no registered waiter.
    private func armableWaitRoutes(at date: Date) -> [String: String] {
        var routes: [String: String] = [:]
        for (token, endpoint) in endpoints {
            guard endpoint.provider == "agy", let client = endpoint.clientID,
                !endpoint.suspended,
                date.timeIntervalSince(endpoint.lastSeen) < Self.routeFreshness,
                let controller = endpoint.controller,
                controller.generation == endpoint.generation,
                !hasRegisteredWaiter(token: token, at: date),
                waitLinkStop(controller.id) == nil
            else { continue }
            routes[token] = client
        }
        return routes
    }

    /// Writes the arm marker of each armable route inside its budget, and
    /// deletes the marker of each route that is no longer armable (a
    /// waiter registered, a paused link, a gone agent).
    private func syncWaitMarkers() {
        waitBudgets = waitBudgets.filter { endpoints[$0.key] != nil }
        guard let messageNotes, CanvasBridgeMessageWait.armsWaiter else { return }
        let current = now()
        let routes = armableWaitRoutes(at: current)
        for token in waitMarkers where routes[token] == nil {
            messageNotes.clearWait(token)
            waitMarkers.remove(token)
        }
        armRefused = armRefused.filter { routes[$0] != nil }
        for (token, client) in routes {
            var budget = waitBudgets[token] ?? .init()
            budget.noteAgent(client)
            defer { waitBudgets[token] = budget }
            if budget.isTypedOnly(agentClientID: client), waitMarkers.remove(token) != nil {
                // Two early losses: this tool server gets the typed line only.
                messageNotes.clearWait(token)
            }
            guard budget.permitsArm(at: current, agentClientID: client) else {
                if !waitMarkers.contains(token), armRefused.insert(token).inserted,
                    let id = endpoints[token]?.controller?.id
                {
                    linkLog("message_wait \(id.uuidString) arm_refused_budget")
                }
                continue
            }
            budget.noteArm(at: current)
            waitMarkers.insert(token)
            armRefused.remove(token)
            messageNotes.armWait(token)
        }
    }

    /// Whether an empty `receive` of an `agy` route asks for a waiter (the
    /// `arm` code). A written arm marker moves to this answer (it is the same
    /// request, not a second one); else the budget decides.
    private func receiveAsksForWaiter(token: String, source: Endpoint) -> Bool {
        guard let messageNotes, CanvasBridgeMessageWait.armsWaiter, source.provider == "agy",
            let client = source.clientID
        else { return false }
        let current = now()
        guard armableWaitRoutes(at: current)[token] != nil else { return false }
        var budget = waitBudgets[token] ?? .init()
        budget.noteAgent(client)
        defer { waitBudgets[token] = budget }
        guard !budget.isTypedOnly(agentClientID: client) else { return false }
        if waitMarkers.remove(token) != nil {
            messageNotes.clearWait(token)
            return true
        }
        guard budget.permitsArm(at: current, agentClientID: client) else { return false }
        budget.noteArm(at: current)
        return true
    }
}

/// Writes and deletes the Antigravity message markers off the main actor,
/// in call order, on one serial queue. Each call is one bounded file-system
/// call (`AntigravityMessageNote`); the main actor never waits for it.
nonisolated struct CanvasMessageNoteWriter: Sendable {
    let arm: @Sendable (String) -> Void
    let clear: @Sendable (String) -> Void
    let clearAll: @Sendable () -> Void
    /// The arm marker that asks `agy` to start its message waiter.
    var armWait: @Sendable (String) -> Void = { _ in }
    var clearWait: @Sendable (String) -> Void = { _ in }

    static func live(_ note: AntigravityMessageNote) -> CanvasMessageNoteWriter {
        let queue = DispatchQueue(
            label: "dev.vatsalsaglani.rafu.antigravity-message-notes", qos: .utility)
        return CanvasMessageNoteWriter(
            arm: { token in queue.async { note.arm(token: token) } },
            clear: { token in queue.async { note.clear(token: token) } },
            clearAll: { queue.async { note.clearAll() } },
            armWait: { token in queue.async { note.armWait(token: token) } },
            clearWait: { token in queue.async { note.clearWait(token: token) } })
    }
}
