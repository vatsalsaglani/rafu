import AppKit
import Foundation
import Observation
import RafuCore

/// The per-Ensemble "Agent control" setting. Saved with the board through one
/// optional `CanvasDocument.agentControl` property; a board without it uses
/// the default, Ask.
nonisolated struct CanvasAgentControl: Codable, Equatable, Sendable {
    var mode: CanvasAgentControlMode
    /// "Tell an idle agent when a message waits (Antigravity, Grok Build)";
    /// the stored name stays for older boards. Rafu may type
    /// one fixed line at an idle `agy` prompt of this Ensemble
    /// (`AntigravityMessageNudge`). Absent (older boards) means off.
    var tellsIdleAntigravity: Bool?

    init(mode: CanvasAgentControlMode = .ask, tellsIdleAntigravity: Bool? = nil) {
        self.mode = mode
        self.tellsIdleAntigravity = tellsIdleAntigravity
    }
}

/// The terminal node that called a tool. It never holds the bridge token.
struct CanvasAgentCaller {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let card: CanvasCard
    /// The terminal controller (runtime session) behind the caller's node.
    let controllerID: UUID
    let provider: String
    /// The user, from Rafu's own interface. Only the app sets it: `provider` comes
    /// from a connected program, so it does not prove this.
    var isUser = false
    /// The bridge that holds the links of the caller.
    var bridge = CanvasLiveBridge.shared
    /// The views that agents make for their replies in Ensemble Chat.
    var replyViews = ChatRichViews.shared
    /// Sends one message over the caller's live message link (like `send_message`).
    let sendMessage:
        @MainActor (_ destination: String, _ text: String) async -> CanvasBridgeResponse

    var agentName: String {
        if isUser { return "You" }
        // A voice call is the user speaking through Rafu, not a terminal agent.
        if provider == "voice" { return "Rafu (voice)" }
        let vendor = CanvasAgentNoticeText.vendor(provider: provider)
        return "\(vendor) — \(CanvasAgentText.singleLine(card.title, limit: 40))"
    }
}

enum CanvasAgentApprovalChoice: Equatable {
    case once
    case always
    case deny
}

/// One pending question. The approval panel shows it; nothing runs until the
/// user chooses.
@MainActor
final class CanvasAgentApproval: Identifiable {
    let id = UUID()
    let boardID: CanvasID
    let agentName: String
    let call: CanvasAgentToolCall
    let created: Date
    let controllerID: UUID
    fileprivate(set) var choice: CanvasAgentApprovalChoice?
    fileprivate var continuation: CheckedContinuation<Void, Never>?
    fileprivate let perform: @MainActor () async -> CanvasBridgeResponse

    var summary: [String] { call.approvalSummary }
    /// A full-access call asks every time; "Always" never covers it.
    var allowsAlways: Bool {
        call.risk == .edit && !call.grantsFullAccess && call.profileLines == nil
            && call.outsideAddress == nil
    }

    init(
        boardID: CanvasID, agentName: String, call: CanvasAgentToolCall, created: Date,
        controllerID: UUID, perform: @escaping @MainActor () async -> CanvasBridgeResponse
    ) {
        self.boardID = boardID
        self.agentName = agentName
        self.call = call
        self.created = created
        self.controllerID = controllerID
        self.perform = perform
    }
}

/// One line in the Ensemble's agent activity log. It names the agent, the
/// action and node titles; never note text, message bodies or commands' output.
struct CanvasAgentLogEntry: Identifiable, Equatable {
    let id = UUID()
    let boardID: CanvasID
    let date: Date
    let agent: String
    let action: String
    let outcome: String
}

/// Window-independent runtime state for agent actions. Nothing here is saved.
@Observable @MainActor
final class CanvasAgentCenter {
    static let shared = CanvasAgentCenter()

    private(set) var approvals: [CanvasAgentApproval] = []
    private(set) var log: [CanvasAgentLogEntry] = []
    @ObservationIgnored private var always: Set<String> = []
    @ObservationIgnored private var limiters: [UUID: CanvasAgentRateLimiter] = [:]
    @ObservationIgnored private var results:
        [UUID: (controllerID: UUID, date: Date, response: CanvasBridgeResponse)] = [:]
    /// Terminal nodes an agent created, so it may type into them later.
    @ObservationIgnored private var created: [CanvasCardID: (caller: UUID, agent: String?)] = [:]
    /// An agent CLI the caller typed into a terminal as a `command`. A hint for
    /// `ensemble_describe` only; it never allows `text` input.
    @ObservationIgnored private var launchedAgents: [CanvasCardID: String] = [:]
    /// New texts for a note that wait for the user in the note itself.
    @ObservationIgnored private var noteQuestions: [UUID: UUID] = [:]
    @ObservationIgnored let now: @MainActor () -> Date
    /// The diagrams, for the chat.
    @ObservationIgnored let boardChanges: ChatBoardChangeLog

    static let approvalWait: Duration = .seconds(12)
    static let maximumPendingPerBoard = 4
    static let retention: TimeInterval = 600

    init(
        now: @escaping @MainActor () -> Date = { Date() },
        boardChanges: ChatBoardChangeLog = .shared
    ) {
        self.now = now
        self.boardChanges = boardChanges
    }

    func approvals(for board: CanvasID) -> [CanvasAgentApproval] {
        approvals.filter { $0.boardID == board }
    }

    func log(for board: CanvasID) -> [CanvasAgentLogEntry] {
        log.filter { $0.boardID == board }
    }

    func isAlwaysAllowed(_ tool: CanvasAgentTool, on board: CanvasID) -> Bool {
        always.contains(Self.grantKey(tool, board))
    }

    func forgetGrants(on board: CanvasID) {
        always = always.filter { !$0.hasSuffix(board.rawValue.uuidString) }
    }

    func admit(_ controllerID: UUID) -> Bool {
        var limiter = limiters[controllerID] ?? CanvasAgentRateLimiter()
        let admitted = limiter.admit(at: now())
        limiters[controllerID] = limiter
        return admitted
    }

    func record(_ board: CanvasID, agent: String, action: String, outcome: String) {
        log.append(
            CanvasAgentLogEntry(
                boardID: board, date: now(), agent: agent,
                action: CanvasAgentText.singleLine(action, limit: 120),
                outcome: CanvasAgentText.singleLine(outcome, limit: 160)))
        if log.count > 100 { log.removeFirst(log.count - 100) }
    }

    func noteCreatedTerminal(_ card: CanvasCardID, caller: UUID, agent: String?) {
        if created.count > 200 { created.removeAll() }
        created[card] = (caller, agent)
    }

    func creator(of card: CanvasCardID) -> (caller: UUID, agent: String?)? { created[card] }

    func noteLaunchedAgent(_ card: CanvasCardID, agent: String) {
        if launchedAgents.count > 200 { launchedAgents.removeAll() }
        launchedAgents[card] = agent
    }

    func launchedAgent(of card: CanvasCardID) -> String? { launchedAgents[card] }

    /// Adds a question and waits briefly for the user. Returns the choice, or
    /// nil when the wait ended first; the question then stays open.
    func ask(
        board: CanvasID, caller: CanvasAgentCaller, call: CanvasAgentToolCall,
        perform: @escaping @MainActor () async -> CanvasBridgeResponse
    ) async -> (approval: CanvasAgentApproval?, choice: CanvasAgentApprovalChoice?) {
        prune()
        guard approvals(for: board).count < Self.maximumPendingPerBoard else {
            return (nil, nil)
        }
        let approval = CanvasAgentApproval(
            boardID: board, agentName: caller.agentName, call: call, created: now(),
            controllerID: caller.controllerID, perform: perform)
        approvals.append(approval)
        await withCheckedContinuation { continuation in
            approval.continuation = continuation
            Task { [weak approval] in
                try? await Task.sleep(for: Self.approvalWait)
                guard let approval, let waiting = approval.continuation else { return }
                approval.continuation = nil
                waiting.resume()
            }
        }
        return (approval, approval.choice)
    }

    /// The user's answer. A late answer runs the action now and keeps its
    /// result for `action_status`.
    func decide(_ id: UUID, _ choice: CanvasAgentApprovalChoice, isExpired: Bool = false) {
        guard let index = approvals.firstIndex(where: { $0.id == id }) else { return }
        let approval = approvals.remove(at: index)
        approval.choice = choice
        if choice == .deny {
            boardChanges.noteRefused(
                approval.call, isExpired ? .expired : .denied,
                controllerID: approval.controllerID, now: now())
        }
        if choice == .always, approval.allowsAlways {
            for tool in approval.call.grantTools {
                always.insert(Self.grantKey(tool, approval.boardID))
            }
        }
        if let waiting = approval.continuation {
            approval.continuation = nil
            waiting.resume()
            return
        }
        Task {
            let response =
                choice == .deny
                ? CanvasBridgeResponse(error: CanvasAgentActions.deniedMessage)
                : await approval.perform()
            store(response, for: approval.id, controllerID: approval.controllerID)
        }
    }

    func store(_ response: CanvasBridgeResponse, for id: UUID, controllerID: UUID) {
        results = results.filter { now().timeIntervalSince($0.value.date) < Self.retention }
        if results.count >= 32, let oldest = results.min(by: { $0.value.date < $1.value.date }) {
            results.removeValue(forKey: oldest.key)
        }
        results[id] = (controllerID, now(), response)
    }

    func status(of id: UUID, for controllerID: UUID) -> CanvasBridgeResponse {
        if let result = results[id], result.controllerID == controllerID {
            return result.response
        }
        let waitsInNote = noteQuestions[id] == controllerID
        if waitsInNote
            || approvals.contains(where: { $0.id == id && $0.controllerID == controllerID })
        {
            var pending = CanvasAgentToolResult(
                status: .pendingApproval,
                message: waitsInNote
                    ? CanvasAgentActions.notePendingMessage : CanvasAgentActions.pendingMessage)
            pending.requestID = id.uuidString
            return CanvasBridgeResponse(toolResult: pending)
        }
        return CanvasBridgeResponse(error: "No action matches that request_id.")
    }

    func beginNoteQuestion(_ id: UUID, controllerID: UUID) { noteQuestions[id] = controllerID }

    func endNoteQuestion(_ id: UUID, _ response: CanvasBridgeResponse, controllerID: UUID) {
        noteQuestions[id] = nil
        store(response, for: id, controllerID: controllerID)
    }

    /// Questions expire after ten minutes; an expired question is a denial.
    private func prune() {
        let current = now()
        let expired = approvals.filter {
            current.timeIntervalSince($0.created) > Self.retention
        }
        for approval in expired { decide(approval.id, .deny, isExpired: true) }
    }

    private static func grantKey(_ tool: CanvasAgentTool, _ board: CanvasID) -> String {
        "\(tool.rawValue)|\(board.rawValue.uuidString)"
    }
}

/// The app side of the orchestration tools. Every mutation goes through the
/// board's undoable `edit`, the note's own undo, or the existing terminal
/// machinery, and appears on the visible Ensemble.
@MainActor
enum CanvasAgentActions {
    static let deniedMessage = "The user denied this action in Rafu. Do not retry it."
    /// A start on another account has no question to show. Nothing was started.
    static let accountChangedReason =
        "This start uses another account than this node, and the user was not asked. Nothing started. Call terminal_create again."
    static let pendingMessage =
        "Waiting for the user to approve this action in Rafu. Call action_status with this request_id later."
    static let hiddenMessage =
        "This Ensemble is closed in Rafu, so nothing changed. Tell the user to open it (File > Open Ensemble); you cannot open it. Reading still works."
    static let resultBytes = 24 * 1_024

    /// An open Ensemble accepts changes whether or not its tab is selected, so
    /// agents can keep working while the window is hidden or the display sleeps.
    private static func isOpen(_ board: CanvasBoardState, in session: WorkspaceSession) -> Bool {
        session.canvas.boards[board.id] === board
    }

    /// A message to a terminal that a Live link reaches is the user's consent.
    private static func isRoutedByLink(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        -> Bool
    {
        guard call.tool == .terminalSend, call.text != nil, let node = call.nodeID else {
            return false
        }
        return CanvasLiveBridge.shared.hasLiveRoute(from: caller.controllerID, to: node)
    }

    /// `offered` is not the standard list only in a test of a tool that Rafu does
    /// not offer yet.
    static func handle(
        _ original: CanvasAgentToolCall, caller: CanvasAgentCaller,
        offered: [CanvasAgentTool] = CanvasAgentTool.offered
    ) async -> CanvasBridgeResponse {
        var call = original
        // Set only by the app below; never trusted from a request.
        call.clearAppFields()
        do { try call.validate(offered: offered) } catch { return .init(error: error.message) }
        let center = CanvasAgentCenter.shared
        if call.tool == .actionStatus, let id = call.requestID.flatMap(UUID.init(uuidString:)) {
            return center.status(of: id, for: caller.controllerID)
        }
        let board = caller.board
        var risk = call.risk
        let routedByLink = isRoutedByLink(call, caller: caller)
        if routedByLink { risk = .edit }
        if risk != .read {
            guard isOpen(board, in: caller.session) else { return .init(error: hiddenMessage) }
            guard center.admit(caller.controllerID) else {
                return .init(error: "Too many Ensemble changes. Wait one minute.")
            }
        }
        var decision = CanvasAgentPolicy.decide(
            mode: board.agentControlMode, risk: risk,
            alwaysAllowed: call.grantTools.allSatisfy { center.isAlwaysAllowed($0, on: board.id) })
        // A Live message link is the user's consent for messages, like send_message.
        if routedByLink, decision == .ask { decision = .allow }
        // Full access needs the user's Settings switch and always asks.
        if call.grantsFullAccess {
            decision = CanvasAgentFullAccess.decide(
                mode: board.agentControlMode, switchIsOn: CanvasFullAccessPreference.isOn())
        }
        // agent_configure: refuse a busy or unknown agent before asking, and
        // name the strategy in the question. A resume always asks.
        let denied: Bool
        if case .deny = decision { denied = true } else { denied = false }
        // Before the question, so that the user never answers for a wrong ID.
        if !denied {
            do {
                try nameFrame(&call, on: board)
                // One question for all the agents, by name.
                if try await prepareResume(&call, caller: caller)
                    || prepareBoardChange(&call, caller: caller), decision == .ask
                {
                    decision = .allow
                }
                // The user looks at each address outside this Mac.
                if call.outsideAddress != nil, decision == .allow { decision = .ask }
            } catch { return .init(error: Self.failureText(error)) }
        }
        // A start on another account always asks, also in Allow, and the
        // question names the profile. Off still refuses.
        if !denied,
            let planned = await CanvasAgentProfiles.current.createPlan(
                for: call, caller: caller)
        {
            switch planned {
            case .failure(let error): return .init(error: error.message)
            case .success(let plan) where plan.crossesAccounts:
                call.profileLines = await CanvasAgentProfiles.current.questionLines(
                    plan, caller: caller)
                if decision == .allow { decision = .ask }
            case .success: break
            }
        }
        if call.tool == .agentConfigure, !denied {
            switch prepareConfigure(call, caller: caller) {
            case .failure(let failure): return .init(error: failure.agentText)
            case .success(let prepared):
                call = prepared.call
                // A resume after a profile change would carry the old
                // session id to the new account.
                if prepared.plan.restartsAgent,
                    CanvasAgentProfiles.current.hasPendingChange(
                        card: prepared.card, agent: prepared.plan.agent.rawValue,
                        board: board, session: caller.session)
                {
                    return .init(error: CanvasAgentProfiles.pendingResumeMessage)
                }
                if prepared.plan.restartsAgent || prepared.asksUser, decision == .allow {
                    decision = .ask
                }
                if prepared.plan.agent == .codex,
                    let refused = await codexRefusal(call, terminal: prepared.terminal)
                {
                    return .init(error: refused.agentText)
                }
            }
        } else if !denied, call.agent == CanvasAgentConfigureAgent.codex.rawValue,
            let refused = await codexRefusal(call)
        {
            return .init(error: refused.agentText)
        }
        switch decision {
        case .deny(let reason):
            center.record(
                board.id, agent: caller.agentName, action: call.actionTitle,
                outcome: reason == CanvasAgentFullAccess.switchOffMessage
                    ? "Blocked: \(CanvasAgentFullAccess.switchName) is off"
                    : "Blocked: Agent control is Off")
            center.boardChanges.noteRefused(
                call, .blocked, controllerID: caller.controllerID, now: center.now())
            return .init(error: reason)
        case .allow:
            return await perform(call, caller: caller)
        case .ask:
            let (approval, choice) = await center.ask(board: board.id, caller: caller, call: call) {
                await perform(call, caller: caller)
            }
            guard let approval else {
                return .init(error: "Too many actions are waiting for approval in Rafu.")
            }
            switch choice {
            case .once, .always: return await approval.perform()
            case .deny:
                center.record(
                    board.id, agent: caller.agentName, action: call.actionTitle,
                    outcome: "Denied by the user")
                return .init(error: deniedMessage)
            case nil:
                var pending = CanvasAgentToolResult(
                    status: .pendingApproval, message: pendingMessage)
                pending.requestID = approval.id.uuidString
                return .init(toolResult: pending)
            }
        }
    }

    /// Runs an allowed call and records it in the activity log.
    static func perform(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) async
        -> CanvasBridgeResponse
    {
        // A late approval can arrive after the user closed the board, hid it for a
        // tool that needs it shown, or turned Agent control off. Check again right
        // before the change.
        if call.risk != .read {
            guard isOpen(caller.board, in: caller.session) else {
                return .init(error: hiddenMessage)
            }
            guard caller.board.agentControlMode != .off else {
                return .init(error: CanvasAgentPolicy.offMessage)
            }
        }
        // The user may have turned the switch off while the question waited.
        if call.grantsFullAccess, !CanvasFullAccessPreference.isOn() {
            return .init(error: CanvasAgentFullAccess.switchOffMessage)
        }
        let before = CanvasAgentProvenanceStore.Before(caller.board)
        let response: CanvasBridgeResponse
        // Each Undo step of this call knows its agent.
        let author = CanvasEditAuthor(
            controllerID: caller.controllerID, action: call.actionTitle)
        defer { author.close() }
        do {
            response = try await CanvasEditAuthor.$current.withValue(author) {
                try await execute(call, caller: caller)
            }
        } catch {
            response = .init(error: Self.failureText(error))
        }
        if call.tool == .replyView {
            // The board did not change: only the activity log gets a line.
            CanvasAgentCenter.shared.record(
                caller.board.id, agent: caller.agentName, action: call.actionTitle,
                outcome: replyViewOutcome(call, response))
        } else if call.risk != .read {
            CanvasAgentCenter.shared.record(
                caller.board.id, agent: caller.agentName, action: call.actionTitle,
                outcome: response.error.map { "Failed: \($0)" } ?? response.toolResult?.message
                    ?? "Done")
            CanvasAgentCenter.shared.boardChanges.noteRun(
                call, response: response, caller: caller, before: before)
            // Round B (B9): an 8 s agent badge on the card and an "· Undo" notice.
            // Nothing is written while the user decides in the note.
            if response.toolResult?.status != .pendingApproval {
                CanvasAgentProvenanceStore.shared.noteEdit(
                    call, response: response, caller: caller, before: before)
            }
        }
        return response
    }

    /// The text an agent sees for a failed action: the tool's own words, else
    /// the error's description.
    static func failureText(_ error: Error) -> String {
        if let error = error as? CanvasAgentToolError { return error.message }
        return (error as? LocalizedError)?.errorDescription ?? "The Ensemble action failed."
    }

    // MARK: Dispatch

    private static func execute(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let board = caller.board
        switch call.tool {
        case .ensembleDescribe: return .init(toolResult: describe(caller, call: call))
        case .ensembleShow: return try ensembleShow(call, caller: caller)
        case .ensembleEdit: return try ensembleEdit(call, caller: caller)
        case .noteRead: return try noteRead(call, board: board)
        case .noteWrite: return try await noteWrite(call, caller: caller)
        case .noteCreate:
            var create = call
            create.kind = "note"
            return try await nodeCreate(create, caller: caller)
        case .nodeCreate: return try await nodeCreate(call, caller: caller)
        case .nodeUpdate: return try await nodeUpdate(call, caller: caller)
        case .nodeRemove: return try nodeRemove(call, caller: caller)
        case .terminalCreate: return try await terminalCreate(call, caller: caller)
        case .terminalStart: return try await terminalStart(call, caller: caller)
        case .agentsResume: return await agentsResume(call, caller: caller)
        case .agentsStop: return try await agentsStop(call, caller: caller)
        case .agentRead: return try await agentRead(call, caller: caller)
        case .terminalSend: return try await terminalSend(call, caller: caller)
        case .edgeCreate where call.linksAndSends:
            return try await linkAndSend(call, caller: caller)
        case .edgeCreate: return try edgeCreate(call, board: board)
        case .edgeRemove: return try edgeRemove(call, board: board)
        case .linkSetState where call.all == true: return setAllLinks(call, caller: caller)
        case .linkSetState: return try linkSetState(call, caller: caller)
        case .mermaidSet: return try mermaidSet(call, board: board)
        case .iconSearch: return iconSearch(call)
        case .frameCreate: return try frameCreate(call, caller: caller)
        case .export: return try await export(call, caller: caller)
        case .diagramBuild: return try diagramBuild(call, caller: caller)
        case .viewRender: return try viewRender(call, caller: caller)
        case .viewUpdate: return try await viewUpdate(call, caller: caller)
        case .replyView: return try await replyView(call, caller: caller)
        case .agentConfigure: return await agentConfigure(call, caller: caller)
        case .actionStatus: return .init(error: "No action matches that request_id.")
        case .meetingAccess, .meetingSearch, .meetingRead:
            // Voice does not read meetings in version 1. The tools are hidden
            // from voice; this also refuses a voice call that names one.
            guard caller.provider != CanvasAgentCaller.voiceProvider else {
                return .init(error: Self.meetingsVoiceMessage)
            }
            // A meeting tool needs no board state.
            return await MeetingAgentToolService.shared.perform(call)
        }
    }

    static let meetingsVoiceMessage = "Voice cannot read meetings."

    static func ok(
        _ message: String, node: CanvasCardID? = nil, edge: UUID? = nil, state: String? = nil
    ) -> CanvasBridgeResponse {
        var result = CanvasAgentToolResult(message: message)
        result.nodeID = node?.rawValue.uuidString
        result.edgeID = edge?.uuidString
        result.state = state
        return .init(toolResult: result)
    }

    /// The frame that `diagram_build` adds to. It must be on the caller's board.
    private static func findFrame(_ id: String?, in board: CanvasBoardState) throws -> CanvasCard {
        guard let card = try? findCard(id, in: board), card.content.diagramFrame != nil else {
            throw CanvasAgentToolError.invalidArgumentReason(
                key: "frame_id", reason: "it is not a frame in this Ensemble")
        }
        return card
    }

    /// Gives a `diagram_build` with `frame_id` the title that the frame has on
    /// the board, for the question to the user. A call from an agent cannot set it.
    static func nameFrame(_ call: inout CanvasAgentToolCall, on board: CanvasBoardState) throws {
        call.frameTitle = nil
        guard call.tool == .diagramBuild, call.frameID != nil else { return }
        call.frameTitle = ChatFrameLine.plainTitle(try findFrame(call.frameID, in: board).title)
    }

    static func findCard(_ id: String?, in board: CanvasBoardState) throws -> CanvasCard {
        guard let id, let uuid = UUID(uuidString: id),
            let card = board.cards.first(where: { $0.id.rawValue == uuid })
        else { throw CanvasAgentToolError.invalidArgument("node_id") }
        return card
    }

    // MARK: Describe

    static func describe(_ caller: CanvasAgentCaller, call: CanvasAgentToolCall? = nil)
        -> CanvasAgentToolResult
    {
        let board = caller.board
        let session = caller.session
        let bridge = CanvasLiveBridge.shared
        var result = CanvasAgentToolResult()
        result.ensemble = board.title
        result.agentControl = board.agentControlMode.rawValue
        result.callerNodeID = caller.card.id.rawValue.uuidString
        // Profile names only: never a folder, an email or an icon.
        let profiles = CanvasAgentProfiles.current
        let summaries = profiles.profileSummaries()
        result.profiles = summaries.isEmpty ? nil : summaries
        if caller.provider != CanvasAgentCaller.voiceProvider {
            result.callerProfile = profiles.agentNodeProfile(
                at: CanvasAgentProfilePlace(board: board, card: caller.card.id, session: session),
                runningKind: AgentProfileKind(rawValue: caller.provider))
        }
        var stoppedAgents = 0
        result.nodes = board.cards.map { card in
            var state: String?
            var agent: String?
            var path: String?
            var profile: String?
            var members: [String]?
            switch card.content {
            case .terminal(let groupID):
                defer {
                    profile = profiles.agentNodeProfile(
                        at: CanvasAgentProfilePlace(board: board, card: card.id, session: session),
                        runningKind: agent.flatMap(AgentProfileKind.init(rawValue:)))
                }
                let pane = session.terminal.terminalGroup(groupID)?.panes.first
                // A terminal that Rafu closed: `terminal_start` opens it again.
                state = pane.map { terminalState($0.status) } ?? "stopped"
                agent = pane?.sessionID.flatMap { bridge.connectedProvider(controllerID: $0) }
                if agent == nil, let creator = CanvasAgentCenter.shared.creator(of: card.id) {
                    agent = creator.agent
                }
                if agent == nil { agent = CanvasAgentCenter.shared.launchedAgent(of: card.id) }
                // The agent that a start brings back.
                if pane?.status != .live,
                    let known = ChatBoardAgentDirectory().agent(card, on: board, session: session)
                {
                    if agent == nil {
                        agent = CanvasAgentStartLine.agentName(ChatAgentActions.program(known))
                    }
                    if ChatAgentActions.offersStart(known) { stoppedAgents += 1 }
                }
            case .file(let value), .image(let value): path = value
            case .web(let destination): path = destination.sharedAddress
            case .frame(let frame): members = frame.memberIDs.map(\.rawValue.uuidString)
            default: break
            }
            var summary = CanvasAgentNodeSummary(
                id: card.id.rawValue.uuidString, kind: CanvasAgentKinds.kind(of: card.content),
                title: card.title, x: card.rect.x, y: card.rect.y, width: card.rect.width,
                height: card.rect.height, state: state, agent: agent, path: path,
                profile: profile)
            if board.selection.contains(card.id) { summary.selected = true }
            summary.cover = CanvasNoteCoverChoice(card: card).map {
                if case .picture(let path) = $0 { path } else { $0.value }
            }
            summary.icon = card.noteIcon
            summary.memberIDs = members
            return summary
        }
        if stoppedAgents > 0 {
            result.message =
                "\(stoppedAgents) \(stoppedAgents == 1 ? "agent is" : "agents are") stopped. agents_resume starts them again with their conversations when the user wants them."
        }
        let states = bridge.linkStates(in: board)
        result.edges = board.connections.map { edge in
            CanvasAgentEdgeSummary(
                id: edge.id.uuidString, from: edge.from.rawValue.uuidString,
                to: edge.to.rawValue.uuidString,
                kind: edge.isMessageLink ? "message" : "relationship", label: edge.customLabel,
                state: edge.isMessageLink
                    ? (states[edge.id]?.word.lowercased() ?? "paused") : "related")
        }
        addView(to: &result, call: call, caller: caller)
        return result.bounded(maximumBytes: resultBytes)
    }

    private static func terminalState(_ status: TerminalPaneStatus) -> String {
        switch status {
        case .idle: "idle"
        case .live: "running"
        case .exited: "exited"
        case .stopped: "stopped"
        case .unavailable: "unavailable"
        }
    }

    // MARK: Notes

    static func noteText(_ card: CanvasCard, board: CanvasBoardState) throws -> String {
        guard case .note(let snapshot) = card.content else {
            throw CanvasAgentToolError.invalidArgument("node_id")
        }
        if let live = board.noteSnapshots[card.id] { return try live() }
        return snapshot
    }

    private static func noteRead(_ call: CanvasAgentToolCall, board: CanvasBoardState) throws
        -> CanvasBridgeResponse
    {
        let card = try findCard(call.nodeID, in: board)
        let text = try noteText(card, board: board)
        let slice = CanvasAgentNoteEditor.slice(
            text, offset: call.offset ?? 0,
            length: call.length ?? CanvasAgentToolCall.maximumNoteSliceScalars)
        var result = CanvasAgentToolResult()
        result.nodeID = card.id.rawValue.uuidString
        result.text = slice.text
        result.offset = call.offset ?? 0
        result.totalLength = slice.total
        result.truncated = slice.truncated
        return .init(toolResult: result.bounded(maximumBytes: resultBytes))
    }

    static func noteAgent(_ caller: CanvasAgentCaller) -> CanvasNoteAgent {
        CanvasNoteAgent(
            name: CanvasAgentNoticeText.vendor(provider: caller.provider),
            cli: caller.provider == CanvasAgentCaller.voiceProvider
                ? nil : caller.session.canvasNoteProgram(of: caller.card))
    }

    private static func noteWrite(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let board = caller.board
        let card = try findCard(call.nodeID, in: board)
        guard let text = call.text,
            let mode = call.mode.flatMap(CanvasAgentNoteMode.init(rawValue:))
        else {
            throw CanvasAgentToolError.missingArgument("text")
        }
        let open = caller.session.canvasResources[board.id]?.note(for: card)
        // The text is read after this wait.
        await open?.undoStepEnds()
        let existing = try noteText(card, board: board)
        let edit = try CanvasAgentNoteEditor.edit(
            existing, mode: mode, text: text, heading: call.heading,
            limit: CanvasLimits.noteBytes)
        if let buffer = open {
            guard !buffer.textView.hasMarkedText() else { return .init(error: noteBusyMessage) }
            let agent = noteAgent(caller)
            // An addition takes nothing away. A new text for the whole note
            // waits for the user while the user writes in it.
            if edit.length > 0, edit.result != existing, buffer.model.isEditing {
                return await askInNote(
                    edit.result, agent: agent, buffer: buffer, card: card, caller)
            }
            // The note's own undo manager records the change, like typing.
            guard buffer.agentChanges.write(edit.result, by: agent) else {
                throw CanvasAgentToolError.noteTooLarge
            }
            if let mark = buffer.agentChanges.mark, edit.result != existing {
                board.noteAgentText(in: card.id, mark: mark.id)
            }
        } else {
            try board.edit { document in
                guard let index = document.cards.firstIndex(where: { $0.id == card.id }) else {
                    return
                }
                document.cards[index].content = .note(snapshot: edit.result)
            }
        }
        board.select([card.id])
        return noteWritten(card, bytes: edit.result.utf8.count)
    }

    static let noteBusyMessage =
        "The user is typing in this note. Nothing changed. Call note_write again in a few seconds."
    static let noteKeptMessage =
        "The user kept their own text. The note has changed since you read it: call note_read before you write again."
    static let noteDroppedMessage =
        "This change was not applied: a newer change of the same agent came, or the note closed. Call note_read before you write again."
    static let notePendingMessage =
        "The user is editing this note and decides in Rafu. Call action_status with this request_id later."
    static let noteWaitingLimitMessage =
        "Too many changes wait for the user in this note. Nothing changed. Wait for the user."
    /// With the wait for an approval it stays below the 20 s of the bridge.
    static let noteWait: Duration = .seconds(5)

    private static func noteWritten(_ card: CanvasCard, bytes: Int) -> CanvasBridgeResponse {
        ok("Note \"\(card.title)\" updated (\(bytes) bytes).", node: card.id)
    }

    /// Shows the new text in the note, with Keep mine and Apply. The agent gets
    /// the answer now, or a `request_id` for `action_status`, as for each other
    /// action that waits for the user.
    private static func askInNote(
        _ text: String, agent: CanvasNoteAgent, buffer: CanvasNoteBuffer, card: CanvasCard,
        _ caller: CanvasAgentCaller
    ) async -> CanvasBridgeResponse {
        let id = UUID()
        let center = CanvasAgentCenter.shared
        let bytes = text.utf8.count
        let controllerID = caller.controllerID
        let boardID = caller.board.id
        let (answers, answered) = AsyncStream.makeStream(of: Void.self)
        let proposal = CanvasNoteAgentChanges.Proposal(agent: agent, text: text) { answer in
            center.record(
                boardID, agent: caller.agentName, action: CanvasAgentTool.noteWrite.actionTitle,
                outcome: answer == .applied
                    ? "Applied by the user"
                    : (answer == .kept ? "The user kept their text" : "Not applied"))
            center.endNoteQuestion(
                id,
                answer == .applied
                    ? noteWritten(card, bytes: bytes)
                    : .init(error: answer == .kept ? noteKeptMessage : noteDroppedMessage),
                controllerID: controllerID)
            answered.finish()
        }
        guard buffer.agentChanges.hold(proposal) else {
            return .init(error: noteWaitingLimitMessage)
        }
        center.beginNoteQuestion(id, controllerID: controllerID)
        let limit = Task {
            try? await Task.sleep(for: noteWait)
            answered.finish()
        }
        for await _ in answers {}
        limit.cancel()
        return center.status(of: id, for: controllerID)
    }

    // MARK: Nodes

    private static func defaultSize(for kind: String) -> (Double, Double) {
        switch kind {
        case "terminal", "web": (640, 420)
        case "service_icon": (160, 128)
        case "text": (200, 80)
        case "shape": (200, 140)
        case "frame": (520, 360)
        default: (380, 260)
        }
    }

    /// A free rect: at (x, y) when given, to the right of `near` (default: the
    /// caller's node), stepping down past other nodes.
    static func placement(
        _ call: CanvasAgentToolCall, kind: String, caller: CanvasAgentCaller
    ) -> CanvasRect {
        let board = caller.board
        let (width, height) = defaultSize(for: kind)
        var rect = CanvasRect(
            x: 40, y: 40, width: call.width ?? width, height: call.height ?? height)
        if let x = call.x, let y = call.y {
            rect.x = x - rect.width / 2
            rect.y = y - rect.height / 2
        } else {
            let anchor =
                call.near.flatMap(UUID.init(uuidString:)).flatMap { id in
                    board.cards.first { $0.id.rawValue == id }
                }
                ?? board.cards.first { $0.id == caller.card.id }
            if let anchor {
                rect.x = anchor.rect.x + anchor.rect.width + 48
                rect.y = anchor.rect.y
            }
            for _ in 0..<12 {
                let blocked = board.cards.contains { other in
                    rect.x < other.rect.x + other.rect.width && other.rect.x < rect.x + rect.width
                        && rect.y < other.rect.y + other.rect.height
                        && other.rect.y < rect.y + rect.height
                }
                guard blocked else { break }
                rect.y += 48 + min(rect.height, 400)
            }
        }
        rect.x = min(50_000 - rect.width, max(-50_000, rect.x.rounded()))
        rect.y = min(50_000 - rect.height, max(-50_000, rect.y.rounded()))
        return rect
    }

    private static func insert(_ card: CanvasCard, into board: CanvasBoardState) throws {
        guard board.cards.count < CanvasLimits.cards else { throw CanvasError.capacity }
        try board.edit { $0.cards.append(card) }
        board.select([card.id])
    }

    private static func nodeCreate(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        guard let kind = call.kind else { throw CanvasAgentToolError.missingArgument("kind") }
        let session = caller.session
        let content: CanvasCardContent
        var title = call.title
        switch kind {
        case "terminal":
            return try await terminalCreate(call, caller: caller)
        case "frame":
            return try frameCreate(call, caller: caller)
        case "note":
            content = .note(snapshot: call.text ?? "")
        case "file", "image":
            guard let root = session.rootURL,
                let path = call.path.flatMap({
                    CanvasAgentPaths.normalizedRelative($0, allowRoot: false)
                })
            else { throw CanvasAgentToolError.invalidArgument("path") }
            let checked = try await workspaceFile(path, root: root)
            content = kind == "file" ? .file(path: checked) : .image(path: checked)
            title = title ?? URL(fileURLWithPath: checked).lastPathComponent
        case "web":
            guard let url = call.url else { throw CanvasAgentToolError.missingArgument("url") }
            let destination: CanvasWebDestination
            if let outside = try CanvasAgentWebAddress.outside(url) {
                // Only the address that the question showed.
                guard call.outsideAddress == url, outside.address == url else {
                    throw CanvasAgentRefusal(message: outsideNotAskedMessage)
                }
                destination = try CanvasWebDestination(approved: outside)
            } else {
                destination = try CanvasWebDestination(url)
            }
            content = .web(destination: destination)
            title = title ?? destination.address
        case "service_icon":
            guard let packID = call.packID, let iconID = call.iconID else {
                throw CanvasAgentToolError.missingArgument("icon_id")
            }
            let label = call.label ?? call.title ?? iconID
            content = CanvasAgentKinds.serviceIcon(packID: packID, iconID: iconID, label: label)
            title = title ?? label
        default:
            let text = call.text ?? call.title
            if let limit = CanvasAgentKinds.textLimit(kind: kind),
                let text, text.utf8.count > limit
            {
                throw CanvasAgentToolError.textTooLarge(kilobytes: limit / 1_024)
            }
            content = CanvasAgentKinds.whiteboard(kind: kind, text: text, shape: call.shape)
        }
        let name = String((title ?? defaultTitle(kind, board: caller.board)).prefix(120))
        let card = CanvasCard(
            title: name, rect: placement(call, kind: kind, caller: caller), content: content)
        try insert(card, into: caller.board)
        var message = "Added \(kind) \"\(name)\"."
        if kind == "web" {
            session.connectApprovedCanvasWeb(card.id, board: caller.board.id)
            message += pageAdvice(card, session, caller.board)
        }
        return ok(message, node: card.id)
    }

    private static func defaultTitle(_ kind: String, board: CanvasBoardState) -> String {
        let label =
            switch kind {
            case "mermaid": "Diagram"
            case "shape": "Shape"
            case "text": "Text"
            default: "Note"
            }
        return "\(label) \(board.cards.count + 1)"
    }

    static let outsideNotAskedMessage =
        "The user was not asked about this address, so Rafu did not add it. Call node_create again."

    @concurrent
    static func workspaceFile(_ path: String, root: URL) async throws -> String {
        let checked = try await CanvasPreviewLoader.relativePath(
            for: root.appending(path: path), root: root)
        let values = try root.appending(path: checked).resourceValues(forKeys: [
            .isRegularFileKey
        ])
        guard values.isRegularFile == true else { throw CanvasError.invalidPath }
        return checked
    }

    // MARK: Terminals

    private static func terminalCreate(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let session = caller.session
        let board = caller.board
        guard board.cards.count < CanvasLimits.cards else { throw CanvasError.capacity }
        if call.link == true {
            guard board.connections.count < CanvasLimits.connections else {
                throw CanvasError.capacity
            }
        }
        // Build and check the typed line before anything exists, so a refused
        // prompt or command leaves no node behind.
        let line = try launchLine(for: call)
        // The account of the new agent, checked again before the node exists.
        let profiles = CanvasAgentProfiles.current
        var profilePlan: CanvasAgentProfileCreatePlan?
        switch await profiles.createPlan(for: call, caller: caller) {
        case .failure(let error): throw error
        case .success(let plan):
            // A start on another account runs only after the question that
            // names the profile (`handle`, or the voice Confirm card). This
            // also stops a selection change made while an approval waits.
            guard !plan.crossesAccounts || call.profileLines != nil else {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: "profile", reason: Self.accountChangedReason)
            }
            profilePlan = plan
        case nil: break
        }
        let folder = try await startingFolder(call.cwd, session: session)
        let agent = call.agent ?? call.command.flatMap(CanvasAgentLaunch.agent(forCommand:))
        let vendor = agent.map { CanvasAgentKinds.displayName(agent: $0) }
        let requested = call.title ?? vendor ?? "Terminal"
        guard
            let name = TerminalGroupName(String(requested.prefix(80)))
                ?? TerminalGroupName("Terminal")
        else { throw CanvasAgentToolError.invalidArgument("title") }
        let paneID = SavedTerminalPaneID()
        let pane = try SavedTerminalPaneRecord(
            id: paneID, explicitUserName: nil, themeColor: nil, kind: .ordinaryShell,
            launchProfile: .init(shell: .preferredShell, startingFolder: folder))
        let record = try SavedTerminalGroupRecord(
            id: SavedTerminalGroupID(), name: name, root: .pane(paneID), focusedPaneID: paneID,
            panes: [pane])
        let snapshot = try session.terminal.insertStoppedSavedGroup(record, ensemble: true)
        _ = try session.terminal.perform(.detachDeletedSavedLayout(record.id))
        _ = try session.terminal.perform(.parkGroup(snapshot.id))
        var placed = call
        placed.width = placed.width ?? 640
        placed.height = placed.height ?? 420
        let program = agent.flatMap(CanvasAgentStartLine.cli(forAgent:))
        let card = CanvasCard(
            title: snapshot.name.rawValue,
            rect: placement(placed, kind: "terminal", caller: caller),
            content: .terminal(groupID: snapshot.id),
            fullAccess: call.grantsFullAccess ? true : nil,
            // Voice acts for the user (ADR 0035).
            startedBy: caller.provider == CanvasAgentCaller.voiceProvider
                ? .user(program) : .agent(caller.card.title, card: caller.card.id, program))
        try insert(card, into: board)
        if let profilePlan, let choice = profilePlan.choice {
            // A node choice of its own: a later board default never moves
            // this agent to another account.
            profiles.assignments.setNodeChoice(
                choice, board: board.id, card: card.id, kind: profilePlan.kind)
        }
        defer {
            // An approved cross-account link starts Live; only the words
            // "Different accounts" show it.
            profiles.refreshLinks(in: board, session: session)
        }
        if call.grantsFullAccess {
            // The user approved this request: one grant for the node's next
            // Codex start, which the launcher asks for over the private token.
            CanvasFullAccessTerminals.shared.insert(snapshot.id)
            CanvasFullAccessTerminals.shared.grant(card.id)
        }
        CanvasAgentCenter.shared.noteCreatedTerminal(
            card.id, caller: caller.controllerID, agent: call.agent)
        if let command = call.command, let launched = CanvasAgentLaunch.agent(forCommand: command) {
            CanvasAgentCenter.shared.noteLaunchedAgent(card.id, agent: launched)
        }
        guard let line else {
            return linked(
                "Added a stopped terminal \"\(card.title)\".", state: "stopped", card: card,
                call: call, caller: caller)
        }
        let startsAntigravity = CanvasAgentLaunch.startsAntigravity(
            agent: call.agent, command: call.command)
        let report = try await start(
            card, line: line, caller: caller, startsAntigravity: startsAntigravity,
            chatPrompt: chatPrompt(
                call.agent == nil
                    ? call.command.flatMap(CanvasAgentLaunch.prompt(inCommand:)) : call.prompt,
                from: caller))
        // A fresh node holds no lines, so its first line is always queued. If that
        // ever changed, the node exists: report it instead of an error that
        // would promise "no node behind".
        guard !report.queueFull else {
            return linked(
                queueFullMessage(card.title), state: report.running ? "running" : "stopped",
                card: card, call: call, caller: caller)
        }
        let isVoice = caller.provider == CanvasAgentCaller.voiceProvider
        var message = startMessage(
            report, title: card.title, kind: .create, lineBytes: line.utf8.count,
            isVoice: isVoice)
        // Voice has no node to link from (ADR 0035).
        if !isVoice, call.link != true, call.agent.map(CanvasAgentLaunch.attachesToBridge) == true {
            message += " Next: edge_create kind message to it, then link_set_state live."
        }
        if call.grantsFullAccess {
            message +=
                " Codex starts with full access: no approval prompts and no sandbox. The node shows a Full access badge."
        }
        if startsAntigravity,
            let warning = antigravityToolsWarning(await currentAntigravityToolsStatus())
        {
            message += " " + warning
        }
        if call.agent == CanvasAgentLaunch.grokExecutable,
            let warning = grokToolsWarning(await currentGrokToolsStatus())
        {
            message += " " + warning
        }
        return linked(
            message, state: report.running ? "running" : "stopped", card: card, call: call,
            caller: caller)
    }

    /// The sentence `terminal_create` adds when it starts Antigravity while
    /// Rafu's tool entry is not connected (or names another copy of Rafu).
    /// `nil` when the entry is connected or its state is not known.
    static func antigravityToolsWarning(_ status: AntigravityToolServerSetupModel.Status)
        -> String?
    {
        switch status {
        case .notConnected, .stale: antigravityToolsWarningText
        case .connected, .unknown: nil
        }
    }

    static let antigravityToolsWarningText =
        "Antigravity starts without Rafu's tools: the user did not connect them. It cannot answer through send_message. Tell the user to select Connect in Rafu's Agents pane."

    /// The cached tool entry state; one read of the tool file when it was
    /// never read in this run. Writes nothing.
    private static func currentAntigravityToolsStatus() async
        -> AntigravityToolServerSetupModel.Status
    {
        let tools = AgentIntegrationStatusStore.shared.tools
        if tools.status == .unknown { await tools.refresh() }
        return tools.status
    }

    /// The sentence `terminal_create` adds when it starts Grok Build while
    /// Rafu's tool entry is not connected (or names another copy of Rafu).
    static func grokToolsWarning(_ status: AntigravityToolServerSetupModel.Status) -> String? {
        switch status {
        case .notConnected, .stale: grokToolsWarningText
        case .connected, .unknown: nil
        }
    }

    static let grokToolsWarningText =
        "Grok Build starts without Rafu's tools: the user did not connect them. It cannot answer through send_message. Tell the user to select Connect in Rafu's Agents pane."

    /// The cached Grok Build tool entry state; one read of the file when it
    /// was never read in this run. Writes nothing.
    private static func currentGrokToolsStatus() async -> AntigravityToolServerSetupModel.Status {
        let tools = AgentIntegrationStatusStore.shared.grokTools
        if tools.status == .unknown { await tools.refresh() }
        return tools.status
    }

    /// The shell line a `terminal_create` call types, or nil when it starts no
    /// process. Throws the reason when the prompt or command is refused. An
    /// `agent` start uses the same line source as the user's starts
    /// (`CanvasAgentStartLine`), so Cline gets `--tui` on every path.
    private static func launchLine(for call: CanvasAgentToolCall) throws -> String? {
        guard call.startsProcess else { return nil }
        let argv =
            call.command
            ?? call.agent.flatMap {
                CanvasAgentStartLine.argv(
                    agent: $0, prompt: call.prompt, model: call.model, effort: call.effort,
                    speed: call.speed.flatMap(CodexSpeed.init(rawValue:)),
                    fullAccess: call.grantsFullAccess)
            }
        guard let argv else { throw CanvasAgentToolError.invalidArgument("command") }
        if let refusal = CanvasAgentShell.refusal(for: argv) {
            let isPrompt = call.command == nil && call.prompt != nil
            throw CanvasAgentToolError.invalidArgumentReason(
                key: isPrompt ? "prompt" : "command", reason: refusal.reason(isPrompt: isPrompt))
        }
        return CanvasAgentShell.commandLine(argv)
    }

    /// Adds the message link `terminal_create` asked for with `link`: from the
    /// caller's node to the new one, then Live. The reply names the edge and the
    /// new peer's mention. The node already exists by now, so a link that fails
    /// is reported in the message and the node stays.
    private static func linked(
        _ message: String, state: String, card: CanvasCard, call: CanvasAgentToolCall,
        caller: CanvasAgentCaller
    ) -> CanvasBridgeResponse {
        var result = CanvasAgentToolResult(message: message)
        result.nodeID = card.id.rawValue.uuidString
        result.state = state
        guard call.link == true else { return .init(toolResult: result) }
        result.mention = CanvasBridgePeer.mention(for: card.title)
        let byHand =
            "To link it by hand: edge_create kind message from your node to this node, then link_set_state live."
        var edge = CanvasAgentToolCall(tool: .edgeCreate)
        edge.from = caller.card.id.rawValue.uuidString
        edge.to = card.id.rawValue.uuidString
        edge.kind = "message"
        let created: CanvasBridgeResponse
        do {
            created = try edgeCreate(edge, board: caller.board)
        } catch {
            result.message =
                "\(message) The node exists, but the message link was not made: \(failureText(error)) \(byHand)"
            return .init(toolResult: result)
        }
        result.edgeID = created.toolResult?.edgeID
        var live = CanvasAgentToolCall(tool: .linkSetState)
        live.edgeID = created.toolResult?.edgeID
        live.state = "live"
        do {
            let linkState = try linkSetState(live, caller: caller)
            let connects =
                call.agent.map(CanvasAgentLaunch.attachesToBridge) == true
                ? "Its agent needs a few seconds to connect: wait until list_connections shows it connected, then send_message."
                : nil
            result.message = [
                message, "Linked from your node.", linkState.toolResult?.message, connects,
            ].compactMap { $0 }.joined(separator: " ")
        } catch {
            result.message =
                "\(message) The node exists and the message link was added, but it was not set live: \(failureText(error)) Call link_set_state live with the edge_id."
        }
        return .init(toolResult: result)
    }

    /// Validates a starting folder inside the workspace after resolving links.
    private static func startingFolder(_ cwd: String?, session: WorkspaceSession) async throws
        -> TerminalWorkspaceRelativePath
    {
        guard let cwd, let path = CanvasAgentPaths.normalizedRelative(cwd, allowRoot: true),
            path != "."
        else { return .root }
        guard let root = session.rootURL else { throw CanvasError.invalidPath }
        let checked = try await workspaceDirectory(path, root: root)
        guard let folder = TerminalWorkspaceRelativePath(checked) else {
            throw CanvasAgentToolError.invalidArgument("cwd")
        }
        return folder
    }

    @concurrent
    private static func workspaceDirectory(_ path: String, root: URL) async throws -> String {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let target = base.appending(path: path).resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(base.path + "/") else { throw CanvasError.invalidPath }
        let values = try target.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw CanvasError.invalidPath }
        return String(target.path.dropFirst(base.path.count + 1))
    }

    private static func terminalStart(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let found = try findCard(call.nodeID, in: caller.board)
        if let response = await startAgent(found, call.startChoice, caller: caller) {
            return response
        }
        let card = try openShell(found, caller: caller)
        let report = try await start(card, line: nil, caller: caller)
        var message = startMessage(
            report, title: card.title, kind: .start, lineBytes: nil,
            isVoice: caller.provider == CanvasAgentCaller.voiceProvider)
        if call.startChoice == .shell, report.running, report.queuedLines == 0 {
            message += " No agent was started."
        }
        return ok(message, node: card.id, state: report.running ? "running" : "stopped")
    }

    /// Starts the visible terminal node through its own Start path and queues the
    /// line, if any, on the board. The wait for the shell stays short so the
    /// agent's bridge call never outlasts its IPC timeout; typing continues
    /// after the reply (`CanvasTerminalStarter`).
    static func start(
        _ card: CanvasCard, line: String?, caller: CanvasAgentCaller,
        startsAntigravity: Bool = false, chatPrompt: ChatTypedPrompt? = nil
    ) async throws -> CanvasTerminalStartReport {
        guard case .terminal(let groupID) = card.content else {
            throw CanvasAgentToolError.invalidArgument("node_id")
        }
        let boardID = caller.board.id
        let agent = caller.agentName
        let title = card.title
        return try await CanvasTerminalStarter.start(
            card: card, groupID: groupID, line: line, board: caller.board,
            session: caller.session, lineStartsAntigravity: startsAntigravity,
            chatPrompt: chatPrompt
        ) {
            CanvasAgentCenter.shared.record(
                boardID, agent: agent, action: "Type into a terminal",
                outcome: "Failed: \"\(title)\" did not start in time; the line stays queued")
        }
    }

    /// What the chat shows for the text of an agent. Voice acts for the user
    /// (ADR 0035). Nil when there is no text.
    static func chatPrompt(_ text: String?, from caller: CanvasAgentCaller) -> ChatTypedPrompt? {
        guard let text, !text.allSatisfy(\.isWhitespace) else { return nil }
        guard caller.provider != CanvasAgentCaller.voiceProvider else {
            return ChatTypedPrompt(author: .user, text: text)
        }
        let title = caller.card.title
        let name =
            CanvasAgentStartLine.cli(forAgent: caller.provider)
            .map { ChatAgentText.displayName(title: title, cli: $0) } ?? title
        return ChatTypedPrompt(
            author: .agent(cardID: caller.card.id.rawValue, name: name), text: text)
    }

    enum StartMessageKind { case create, start, send }

    /// What an agent is told after a start. It names states and byte counts, never
    /// the line itself: this text also goes to the activity log. `isVoice` is
    /// kept for callers; no advice depends on it now.
    static func startMessage(
        _ report: CanvasTerminalStartReport, title: String, kind: StartMessageKind,
        lineBytes: Int?, isVoice: Bool = false
    ) -> String {
        let moved = report.viewMoved ? " Rafu moved your view to this node." : ""
        let size = lineBytes.map { "\($0)-byte " } ?? ""
        let lines =
            report.queuedLines == 1 ? "1 queued line" : "\(report.queuedLines) queued lines"
        let check = " Read ensemble_describe (state, agent) before you tell the user an agent runs."
        if report.running {
            switch kind {
            case .create:
                return
                    "Started \"\(title)\". Its shell is running and Rafu is typing the \(size)launch line into it.\(moved)\(check)"
            case .start:
                let typing =
                    report.queuedLines > 0 ? " Rafu is typing \(lines) into it." : ""
                return "The shell in \"\(title)\" is running.\(typing)\(moved)"
            case .send:
                return "Typing a \(size)line into \"\(title)\".\(moved)"
            }
        }
        let lead: String
        switch kind {
        case .create: lead = "Created \"\(title)\", but its shell is stopped."
        case .start: lead = "The shell in \"\(title)\" is still stopped."
        case .send: lead = "\"\(title)\" is stopped."
        }
        let queued: String
        switch kind {
        case .create, .send:
            queued = " The \(size)line is queued, not typed (\(lines) in all)."
        case .start:
            queued =
                report.queuedLines == 0
                ? ""
                : (report.queuedLines == 1
                    ? " 1 line stays queued." : " \(report.queuedLines) lines stay queued.")
        }
        let advice: String
        switch report.hold {
        case .unavailable:
            advice =
                " This node cannot start a shell now (it has no saved shell profile). Tell the user the reason shown on the card. Then call terminal_start with this node_id."
        case .refused:
            advice =
                " Rafu tried to start it and the terminal manager refused. Tell the user the reason shown on the card. Then call terminal_start with this node_id."
        case nil:
            advice =
                " Rafu asked the node to start and it did not start within 2.5 seconds. Call terminal_start, then ensemble_describe to check state."
        }
        let typing = kind == .start ? "" : " Rafu types the queued lines when the shell starts."
        return lead + queued + advice + typing + moved
    }

    static func queueFullMessage(_ title: String) -> String {
        "\"\(title)\" already has \(CanvasBoardState.pendingTerminalLineLimit) queued lines and its shell is not ready. Wait for it to start, or call terminal_start, then send again."
    }

    static let noAgentTextMessage =
        "This node has no connected agent for text input. Send command as an argument array, or, if an agent is running here, create a message link (edge_create kind message) and set it live with link_set_state."

    private static func terminalSend(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let card = try findCard(call.nodeID, in: caller.board)
        guard case .terminal(let groupID) = card.content else {
            throw CanvasAgentToolError.invalidArgument("node_id")
        }
        if let text = call.text,
            CanvasLiveBridge.shared.hasLiveRoute(
                from: caller.controllerID, to: card.id.rawValue.uuidString)
        {
            let response = await caller.sendMessage(card.id.rawValue.uuidString, text)
            if let error = response.error { return .init(error: error) }
            return ok("Message sent over the Live link to \"\(card.title)\".", node: card.id)
        }
        // Rafu voice acts for the user, who may type into any terminal card;
        // its call was confirmed (Ask) or allowed (Allow) before it got here
        // (ADR 0035). MCP agents keep the creator rule.
        let creator = CanvasAgentCenter.shared.creator(of: card.id)
        let isVoice = caller.provider == "voice"
        guard isVoice || creator?.caller == caller.controllerID else {
            return .init(
                error:
                    "Rafu types only into terminals you created. For this one, call edge_create kind message from your node_id to it, then link_set_state live, then send_message."
                    + startHint(
                        [card], on: caller.board, session: caller.session, own: caller.card.id)
            )
        }
        let line: String
        var prompt: ChatTypedPrompt?
        if let command = call.command {
            if let refusal = CanvasAgentShell.refusal(for: command) {
                throw CanvasAgentToolError.invalidArgumentReason(
                    key: "command", reason: refusal.reason())
            }
            guard let quoted = CanvasAgentShell.commandLine(command) else {
                throw CanvasAgentToolError.invalidArgument("command")
            }
            line = quoted
            if let launched = CanvasAgentLaunch.agent(forCommand: command) {
                CanvasAgentCenter.shared.noteLaunchedAgent(card.id, agent: launched)
            }
            prompt = chatPrompt(CanvasAgentLaunch.prompt(inCommand: command), from: caller)
        } else {
            // Text needs an agent the app knows about: one Rafu created, or one
            // that registered with the bridge in this node. A launched-agent hint
            // from an earlier command is not enough.
            let pane = caller.session.terminal.terminalGroup(groupID)?.panes.first
            let connected = pane?.sessionID.flatMap {
                CanvasLiveBridge.shared.connectedProvider(controllerID: $0)
            }
            guard creator?.agent != nil || connected != nil, let text = call.text else {
                return .init(
                    error: Self.noAgentTextMessage
                        + startHint(
                            [card], on: caller.board, session: caller.session,
                            own: caller.card.id, agentsOnly: true))
            }
            // The agent ended, so the text would go to a bare shell. A line that
            // waits is its launch line, and the text comes after it.
            if connected == nil, caller.board.pendingTerminalLineCount(for: card.id) == 0,
                let agent = ChatBoardAgentDirectory().agent(
                    card, on: caller.board, session: caller.session),
                agent.startedProgram != nil, ChatAgentActions.offersStart(agent)
            {
                return .init(
                    error: "No agent runs in that node, so nothing was typed."
                        + startHint(
                            [card], on: caller.board, session: caller.session,
                            own: caller.card.id))
            }
            line = CanvasAgentText.singleLine(
                text, maxBytes: CanvasAgentToolCall.maximumPromptBytes)
            prompt = chatPrompt(line, from: caller)
        }
        let report = try await start(
            card, line: line, caller: caller,
            startsAntigravity: CanvasAgentLaunch.startsAntigravity(
                agent: nil, command: call.command),
            chatPrompt: prompt)
        guard !report.queueFull else { return .init(error: queueFullMessage(card.title)) }
        return ok(
            startMessage(
                report, title: card.title, kind: .send, lineBytes: line.utf8.count,
                isVoice: isVoice),
            node: card.id, state: report.running ? "running" : "stopped")
    }

    // MARK: Edges

    private static func edgeCreate(_ call: CanvasAgentToolCall, board: CanvasBoardState) throws
        -> CanvasBridgeResponse
    {
        let from = try findCard(call.from, in: board)
        let to = try findCard(call.to, in: board)
        let message = call.kind == "message"
        if message {
            guard case .terminal = from.content, case .terminal = to.content else {
                throw CanvasAgentToolError.invalidArgument("kind")
            }
        }
        if let existing = board.connections.first(where: {
            ($0.from == from.id && $0.to == to.id || $0.from == to.id && $0.to == from.id)
                && $0.isMessageLink == message
        }) {
            return ok("That link already exists.", edge: existing.id)
        }
        let behavior: CanvasConnectionBehavior = message ? .session : .related
        let connection = CanvasConnection(
            from: from.id, to: to.id,
            label: call.label ?? CanvasConnection.placeholderLabel(for: behavior),
            behavior: behavior)
        guard board.connections.count < CanvasLimits.connections else {
            throw CanvasError.capacity
        }
        try board.edit { $0.connections.append(connection) }
        return ok(
            message
                ? "Added a Paused message link. Call link_set_state live to deliver messages."
                : "Added a relationship link.", edge: connection.id)
    }

    /// A `send_message` to an agent with no link: `edge_create`, `link_set_state`
    /// live, and then the message.
    private static func linkAndSend(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let board = caller.board
        let to = try findCard(call.to, in: board)
        // The user can make a link while the question waits. Its state stays.
        let isNew = messageLinks(caller.card.id, to.id, on: board).isEmpty
        let edgeID = try edgeCreate(call, board: board).toolResult?.edgeID
        if isNew {
            var live = CanvasAgentToolCall(tool: .linkSetState)
            live.edgeID = edgeID
            live.state = "live"
            _ = try linkSetState(live, caller: caller)
        }
        var response = await caller.sendMessage(to.id.rawValue.uuidString, call.text ?? "")
        guard isNew else { return response }
        if var result = response.toolResult {
            result.edgeID = edgeID
            result.message = "Rafu made a live link to that agent. \(result.message ?? "")"
            response.toolResult = result
        }
        response.error = response.error.map {
            "Rafu made a live link to that agent, but the message did not go. \($0)"
        }
        return response
    }

    private static func findEdge(_ id: String?, in board: CanvasBoardState) throws
        -> CanvasConnection
    {
        guard let id, let uuid = UUID(uuidString: id), let edge = board.connection(uuid) else {
            throw CanvasAgentToolError.invalidArgument("edge_id")
        }
        return edge
    }

    private static func edgeRemove(_ call: CanvasAgentToolCall, board: CanvasBoardState) throws
        -> CanvasBridgeResponse
    {
        let edge = try findEdge(call.edgeID, in: board)
        try board.edit { $0.connections.removeAll { $0.id == edge.id } }
        return ok("Removed the link. \(undoAdvice)", edge: edge.id)
    }

    private static func linkSetState(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        let edge = try findEdge(call.edgeID, in: board)
        guard edge.isMessageLink else { throw CanvasAgentToolError.invalidArgument("edge_id") }
        if call.state == "live" {
            caller.bridge.resume(edge.id, in: board, cause: .agentTool)
        } else {
            caller.bridge.pause(edge.id, in: board, cause: .agentTool)
        }
        let state = caller.bridge.linkState(of: edge, in: board)
        var message = linkStateMessage(requested: call.state, state: state)
        if call.state == "live", state.kind == .disconnected {
            message += startHint(
                for: edge, on: board, session: caller.session, own: caller.card.id)
        }
        return ok(message, edge: edge.id)
    }

    /// The `link_set_state` answer. A link that does not turn Live names the
    /// real reason; the general advice is only for an agent that does not run.
    static func linkStateMessage(requested: String?, state: CanvasLinkState) -> String {
        var message = "The link is \(state.word.lowercased())."
        guard requested == "live", state.kind != .live else { return message }
        switch state {
        case .disconnected(.agentNotRunning):
            message += " It turns Live when both terminals run claude, codex, agy or grok."
        case .disconnected(let reason):
            message += " \(reason.message) Reason: \(reason.code)."
        case .failed(let text):
            message += " \(text)"
        case .live, .paused:
            break
        }
        return message
    }

    // MARK: Diagrams

    private static func mermaidSet(_ call: CanvasAgentToolCall, board: CanvasBoardState) throws
        -> CanvasBridgeResponse
    {
        let card = try findCard(call.nodeID, in: board)
        guard CanvasAgentKinds.isMermaid(card.content), let source = call.text else {
            throw CanvasAgentToolError.invalidArgument("node_id")
        }
        try board.edit { document in
            guard let index = document.cards.firstIndex(where: { $0.id == card.id }) else {
                return
            }
            document.cards[index].content = CanvasAgentKinds.mermaid(source)
        }
        board.select([card.id])
        return ok("Diagram \"\(card.title)\" updated.", node: card.id)
    }

    private static func iconSearch(_ call: CanvasAgentToolCall) -> CanvasBridgeResponse {
        var result = CanvasAgentToolResult()
        result.icons = CanvasAgentKinds.searchIcons(call.query ?? "", limit: call.limit ?? 20)
        if result.icons?.isEmpty != false {
            result.message =
                "No icon matches. Try a shorter word, or a built-in shape with node_create kind shape. Only the user can import an icon pack (Ensemble menu)."
        }
        return .init(toolResult: result.bounded(maximumBytes: resultBytes))
    }

    private static func frameCreate(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        let board = caller.board
        let members = try (call.memberIDs ?? []).map { try findCard($0, in: board).id }
        guard let title = call.title,
            let frame = CanvasAgentKinds.createFrame(
                title: title, members: members, board: board, session: caller.session)
        else { throw CanvasError.capacity }
        return ok("Added frame \"\(title)\".", node: frame)
    }

    private static func export(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller)
        async throws -> CanvasBridgeResponse
    {
        let board = caller.board
        var frame: CanvasCardID?
        if call.target == "frame" { frame = try findCard(call.frameID, in: board).id }
        let url = try await CanvasAgentKinds.export(
            board: board.id, target: call.target ?? "board", frame: frame,
            format: call.format ?? "png", scale: call.scale ?? 2, seconds: call.seconds ?? 3,
            fps: call.fps ?? 12, session: caller.session)
        guard let root = caller.session.rootURL else { throw CanvasError.invalidPath }
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard target.hasPrefix(base) else { throw CanvasError.invalidPath }
        var result = CanvasAgentToolResult(message: "Exported.")
        result.path = String(target.dropFirst(base.count))
        return .init(toolResult: result)
    }

    /// Adds every node and link of the spec in one undoable edit, with the new
    /// frame when the spec has one. With `frame_id` they go into that frame,
    /// beside what it has: no card that was there changes, and no selection.
    private static func diagramBuild(_ call: CanvasAgentToolCall, caller: CanvasAgentCaller) throws
        -> CanvasBridgeResponse
    {
        guard let spec = call.diagram else { throw CanvasAgentToolError.missingArgument("spec") }
        let board = caller.board
        let frame = call.frameID == nil ? nil : try findFrame(call.frameID, in: board)
        let newCount = spec.nodes.count + (spec.frame == nil ? 0 : 1)
        guard board.cards.count + newCount <= CanvasLimits.cards,
            board.connections.count + spec.edges.count <= CanvasLimits.connections
        else { throw CanvasError.capacity }
        var anchor = call
        anchor.width = 160
        anchor.height = 128
        let place = placement(anchor, kind: "service_icon", caller: caller)
        let origin =
            frame.map { diagramOrigin(of: spec, in: $0, on: board) }
            ?? CGPoint(x: place.x, y: place.y)
        let rects = CanvasAgentDiagramLayout.rects(
            for: spec, originX: origin.x, originY: origin.y)
        var ids: [String: CanvasCardID] = [:]
        var cards: [CanvasCard] = []
        for node in spec.nodes {
            guard let rect = rects[node.id] else { continue }
            let content: CanvasCardContent =
                switch node.kind {
                case "service_icon":
                    CanvasAgentKinds.serviceIcon(
                        packID: node.packID ?? "common", iconID: node.iconID ?? "server",
                        label: node.label)
                case "note": .note(snapshot: node.label)
                default:
                    CanvasAgentKinds.whiteboard(
                        kind: node.kind, text: node.label, shape: node.shape)
                }
            let card = CanvasCard(
                title: node.label,
                rect: CanvasRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                content: content)
            ids[node.id] = card.id
            cards.append(card)
        }
        let connections = spec.edges.compactMap { edge -> CanvasConnection? in
            guard let from = ids[edge.from], let to = ids[edge.to] else { return nil }
            return CanvasConnection(
                from: from, to: to,
                label: edge.label ?? CanvasConnection.relationshipPlaceholderLabel,
                behavior: .related)
        }
        var newFrame: CanvasCard?
        if let frame {
            try board.appendToFrame(frame.id, cards: cards, connections: connections)
        } else {
            if let title = spec.frame?.trimmingCharacters(in: .whitespacesAndNewlines),
                let rect = CanvasFrameLayout.enclosingRect(cards.map(\.rect))
            {
                newFrame = CanvasCard(
                    title: title, rect: rect,
                    content: .frame(CanvasFrame(title: title, memberIDs: cards.map(\.id))))
            }
            try board.edit { document in
                document.cards += [newFrame].compactMap(\.self) + cards
                document.connections += connections
            }
            board.select(newFrame.map { [$0.id] } ?? Set(cards.map(\.id)))
        }
        var result = CanvasAgentToolResult(
            message: "Built a diagram with \(cards.count) nodes and \(connections.count) links.")
        result.createdNodes = ids.mapValues { $0.rawValue.uuidString }
        result.nodeID = (frame ?? newFrame)?.id.rawValue.uuidString
        return .init(toolResult: result.bounded(maximumBytes: resultBytes))
    }

    /// Where a diagram starts in a frame: at the top left of an empty one, else
    /// at the right of what is there, or below it when the frame gets too wide.
    private static func diagramOrigin(
        of spec: CanvasAgentDiagramSpec, in frame: CanvasCard, on board: CanvasBoardState
    ) -> CGPoint {
        let members = Set(frame.content.diagramFrame?.memberIDs ?? [])
        let rects = board.cards.filter { members.contains($0.id) }.map(\.rect.cgRect)
        guard let first = rects.first else {
            return CGPoint(
                x: frame.rect.x + CanvasFrameLayout.padding,
                y: frame.rect.y + CanvasFrameLayout.padding + CanvasFrameLayout.titleBand)
        }
        let used = rects.dropFirst().reduce(first) { $0.union($1) }
        let gap = CanvasAgentDiagramLayout.rowGap
        let width = CanvasAgentDiagramLayout.rects(for: spec).values.map { $0.x + $0.width }.max()
        let whole = used.width + gap + (width ?? 0) + 2 * CanvasFrameLayout.padding
        return whole > CanvasLayoutMath.maximumDimension
            ? CGPoint(x: used.minX, y: used.maxY + gap)
            : CGPoint(x: used.maxX + gap, y: used.minY)
    }
}

// MARK: Cross-workstream kinds (X5 whiteboard, X9 diagrams)

/// The only place that names card kinds and services from other workstreams.
/// If one of their contracts changes, only this enum changes.
@MainActor
enum CanvasAgentKinds {
    static func kind(of content: CanvasCardContent) -> String {
        if case .note = content { return "note" }
        if case .terminal = content { return "terminal" }
        if case .file = content { return "file" }
        if case .image = content { return "image" }
        if case .web = content { return "web" }
        if case .mermaid = content { return "mermaid" }
        if case .shape = content { return "shape" }
        if case .stroke = content { return "stroke" }
        if case .text = content { return "text" }
        if case .frame = content { return "frame" }
        if case .serviceIcon = content { return "service_icon" }
        if case .generatedView = content { return "view" }
        return "other"
    }

    static func isMermaid(_ content: CanvasCardContent) -> Bool {
        if case .mermaid = content { return true }
        return false
    }

    static func mermaid(_ source: String) -> CanvasCardContent { .mermaid(source: source) }

    /// The board's own byte bound for the text of a whiteboard kind, so an
    /// agent gets a clear limit error instead of a generic "invalid data".
    static func textLimit(kind: String) -> Int? {
        switch kind {
        case "mermaid": CanvasLimits.mermaidSourceBytes
        case "text": CanvasLimits.whiteboardTextBytes
        case "view": CanvasLimits.generatedViewSpecBytes
        default: nil
        }
    }

    static func whiteboard(kind: String, text: String?, shape: String?) -> CanvasCardContent {
        switch kind {
        case "mermaid": return .mermaid(source: text ?? "flowchart LR\n  A --> B")
        case "shape":
            return .shape(
                CanvasShape(
                    kind: CanvasShapeKind(rawValue: shape ?? "") ?? .rectangle,
                    label: text.map {
                        String($0.utf8.count <= CanvasLimits.shapeLabelBytes ? $0 : "")
                    }.flatMap { $0.isEmpty ? nil : $0 }))
        case "text": return .text(CanvasText(text: text ?? "Text"))
        default: return .note(snapshot: text ?? "")
        }
    }

    static func serviceIcon(packID: String, iconID: String, label: String) -> CanvasCardContent {
        .serviceIcon(CanvasServiceIcon(packID: packID, iconID: iconID, label: label))
    }

    static func searchIcons(_ query: String, limit: Int) -> [CanvasAgentIconSummary] {
        CanvasDiagramService.searchIcons(query: query, limit: limit).map {
            CanvasAgentIconSummary(packID: $0.packID, iconID: $0.iconID, label: $0.label)
        }
    }

    static func createFrame(
        title: String, members: [CanvasCardID], board: CanvasBoardState,
        session: WorkspaceSession
    ) -> CanvasCardID? {
        CanvasDiagramService.createFrame(
            title: title, memberIDs: members, in: board, session: session)
    }

    static func export(
        board: CanvasID, target: String, frame: CanvasCardID?, format: String, scale: Double,
        seconds: Double, fps: Int, session: WorkspaceSession
    ) async throws -> URL {
        switch (target, format) {
        case ("frame", "png"):
            guard let frame else { throw CanvasAgentToolError.missingArgument("frame_id") }
            return try await CanvasDiagramService.export(
                boardID: board, target: .frame(frame), format: .png(scale: .init(scale)),
                session: session)
        case ("frame", "pdf"):
            guard let frame else { throw CanvasAgentToolError.missingArgument("frame_id") }
            return try await CanvasDiagramService.export(
                boardID: board, target: .frame(frame), format: .pdf, session: session)
        case ("frame", _):
            guard let frame else { throw CanvasAgentToolError.missingArgument("frame_id") }
            return try await CanvasDiagramService.export(
                boardID: board, target: .frame(frame),
                format: .gif(seconds: .init(seconds), fps: .init(fps)), session: session)
        case ("selection", "png"):
            return try await CanvasDiagramService.export(
                boardID: board, target: .selection, format: .png(scale: .init(scale)),
                session: session)
        case ("selection", "pdf"):
            return try await CanvasDiagramService.export(
                boardID: board, target: .selection, format: .pdf, session: session)
        case ("selection", _):
            return try await CanvasDiagramService.export(
                boardID: board, target: .selection,
                format: .gif(seconds: .init(seconds), fps: .init(fps)), session: session)
        case (_, "png"):
            return try await CanvasDiagramService.export(
                boardID: board, target: .board, format: .png(scale: .init(scale)),
                session: session)
        case (_, "pdf"):
            return try await CanvasDiagramService.export(
                boardID: board, target: .board, format: .pdf, session: session)
        default:
            return try await CanvasDiagramService.export(
                boardID: board, target: .board,
                format: .gif(seconds: .init(seconds), fps: .init(fps)), session: session)
        }
    }

    static func displayName(agent: String) -> String {
        switch agent {
        case "claude": "Claude Code"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        case "gemini": "Gemini CLI"
        case "grok": "Grok Build"
        case "kimi": "Kimi CLI"
        case "cline": "Cline"
        case "agy", "antigravity": "Antigravity"
        default: "Terminal"
        }
    }
}
