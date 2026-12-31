import Foundation
import Observation
import RafuCore

/// The live conversation of one agent card. The text is in memory only and has
/// a hard limit. `ChatFeedCoordinator` gives it the updates.
@Observable
@MainActor
final class ChatConversationModel: ChatConversationViewing {
    /// How long a sent message waits before it reads "not confirmed".
    static let confirmationInterval: TimeInterval = 90
    /// The same for an agent that is idle and writes a line at once.
    static let idleConfirmationInterval: TimeInterval = 30
    /// The sent messages that stay. The recorded ones stay too, so that a file
    /// that is read again does not confirm a later message with an old line.
    static let pendingLimit = 100

    /// The last line that the user has seen.
    struct ReadPoint: Equatable {
        var sessionID: String
        var line: Int64
    }

    private(set) var events: [ChatEvent] = []
    private(set) var pending: [ChatPendingMessage] = []
    private(set) var problem: ChatSourceProblem?
    /// The file is read, and `events` are the ones from before: a program that
    /// replaces its file for each line (Grok Build) must not empty the chat each
    /// time, and a large file must not show in parts.
    private(set) var isCatchingUp = false
    private(set) var droppedCount = 0
    var capabilities: ChatCapabilities?
    private(set) var unreadCount = 0
    private(set) var settings: ChatAgentSettings?
    private(set) var title: String?
    private(set) var sessionUsage: ChatUsage?
    private(set) var runningWork = AgentBackgroundWork()
    private(set) var workEvents: [ChatEvent] = []
    /// The ids of the subagents that surely ended.
    @ObservationIgnored private(set) var endedSubagents: Set<String> = []

    /// Called when `wantedSubagents(limit:)` or `runningWork` can have a new
    /// value.
    @ObservationIgnored var onSubagentsChange: (@MainActor () -> Void)?
    /// Set by the coordinator, which owns it.
    @ObservationIgnored var subagentSteps: ChatSubagentSteps?
    /// The open subagent rows of each view that shows the conversation.
    @ObservationIgnored private var subagentViewers: [UUID: Set<ChatSubagentKey>] = [:]
    /// The agent runs, so that a report of a subagent can still come.
    @ObservationIgnored private var isLive = false
    /// When the program of the agent started. What an earlier one ran is gone.
    @ObservationIgnored private var programStart: Date?

    /// Called when `readPoint` or `unreadCount` can have a new value.
    @ObservationIgnored var onReadStateChange: (@MainActor () -> Void)?
    @ObservationIgnored private(set) var readPoint: ReadPoint?

    /// Called when `title` has a new value.
    @ObservationIgnored var onTitleChange: (@MainActor (String?) -> Void)?
    @ObservationIgnored private var sessionTitle = ChatSessionTitle() {
        didSet {
            guard sessionTitle.text != title else { return }
            title = sessionTitle.text
            onTitleChange?(title)
        }
    }

    @ObservationIgnored private var log: ChatConversationLog
    @ObservationIgnored private var bridgeEntries: [ChatPeerLogEntry] = []
    @ObservationIgnored private var boardChanges: [ChatBoardChangeLog.Entry] = []
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var lastLines: [String: Int64] = [:]
    /// The user never opened this agent before, so its old lines are not news.
    @ObservationIgnored private var isFirstVisit = true
    /// Bridge messages have no line, so they are read by time.
    @ObservationIgnored private var lastReadAt: Date
    @ObservationIgnored private var confirmation: Task<Void, Never>?
    /// Waits for the time limit of a monitor.
    @ObservationIgnored private var monitorEnd: (date: Date, task: Task<Void, Never>)?
    /// Since when the agent is idle. Nil when it works, or when Rafu cannot tell.
    @ObservationIgnored private var idleSince: Date?
    /// The lines at the start of a large file that its source left out.
    @ObservationIgnored private var skippedLines: [String: UInt64] = [:]
    @ObservationIgnored private let now: @MainActor () -> Date

    init(
        limits: ChatConversationLimits = ChatConversationLimits(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        log = ChatConversationLog(limits: limits)
        self.now = now
        lastReadAt = now()
    }

    // MARK: Reading

    func markRead() {
        lastReadAt = now()
        if let sessionID {
            readPoint = ReadPoint(sessionID: sessionID, line: lastLines[sessionID] ?? -1)
        }
        log.markRead()
        unreadCount = 0
        onReadStateChange?()
    }

    /// The mark of an earlier run of Rafu. Call it before the first update.
    func restore(_ point: ReadPoint) {
        readPoint = point
        isFirstVisit = false
    }

    private func isUnread(_ event: ChatEvent) -> Bool {
        switch event.kind {
        case .agentReply: break
        case .peerMessage(let message) where message.direction == .received: break
        default: return false
        }
        guard let readPoint, readPoint.sessionID == event.id.sessionID else { return true }
        return Int64(clamping: event.id.line) > readPoint.line
    }

    // MARK: Sent messages

    func addPending(_ message: ChatPendingMessage) {
        pending.append(message)
        if pending.count > Self.pendingLimit {
            let isRecorded: (ChatPendingMessage) -> Bool = {
                if case .recorded = $0.state { true } else { false }
            }
            let isHeld: (ChatPendingMessage) -> Bool = {
                if case .held = $0.state { true } else { false }
            }
            pending.remove(
                at: pending.firstIndex(where: isRecorded)
                    ?? pending.firstIndex { !isHeld($0) } ?? 0)
        }
        scheduleConfirmation()
    }

    func updatePending(id: ChatPendingMessage.ID, state: ChatPendingMessage.State) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].setState(state, at: now())
        scheduleConfirmation()
    }

    func removePending(id: ChatPendingMessage.ID) {
        pending.removeAll { $0.id == id }
        scheduleConfirmation()
    }

    /// Gives a message that waited too long the state "not confirmed".
    func confirmPending(with events: [ChatEvent] = []) {
        guard !pending.isEmpty else { return }
        let time = now()
        // A message from before the end of the turn can still be in the queue of
        // the agent, so the short time starts when the agent is idle.
        let isIdle =
            idleSince.map {
                time.timeIntervalSince($0) >= Self.idleConfirmationInterval
            } ?? false
        let updated = ChatPendingReconciler.reconcile(
            pending, with: events, now: time,
            confirmationInterval: isIdle
                ? Self.idleConfirmationInterval : Self.confirmationInterval)
        if updated != pending { pending = updated }
    }

    /// - Parameter isIdle: The agent surely waits at its prompt.
    func setIdle(_ isIdle: Bool) {
        guard isIdle != (idleSince != nil) else { return }
        idleSince = isIdle ? now() : nil
        scheduleConfirmation()
    }

    private func scheduleConfirmation() {
        confirmation?.cancel()
        confirmation = nil
        guard
            let oldest = pending.lazy.filter({ $0.state == .waiting }).map(\.typingDate).min()
        else { return }
        var end = oldest.addingTimeInterval(Self.confirmationInterval)
        if let idleSince {
            end = min(
                end, max(oldest, idleSince).addingTimeInterval(Self.idleConfirmationInterval))
        }
        let wait = end.timeIntervalSince(now())
        confirmation = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(wait, 0) + 1))
            guard !Task.isCancelled, let self else { return }
            confirmPending()
            scheduleConfirmation()
        }
    }

    // MARK: Subagents

    struct WantedSubagent {
        let key: ChatSubagentKey
        let subagent: ChatSubagent
        /// See `ChatSubagentRequest.rank`.
        let rank: Int
    }

    func subagentActivity(_ key: ChatSubagentKey) -> ChatSubagentActivity? {
        subagentSteps?.activities[key]
    }

    func followSubagents(open: Set<ChatSubagentKey>?, viewer: UUID) {
        guard subagentViewers[viewer] != open else { return }
        subagentViewers[viewer] = open
        onSubagentsChange?()
    }

    /// The subagents whose file a view needs: the open rows, and the newest
    /// `limit` that work.
    func wantedSubagents(limit: Int) -> [WantedSubagent] {
        guard !subagentViewers.isEmpty else { return [] }
        let open = subagentViewers.values.reduce(into: Set()) { $0.formUnion($1) }
        var ranks: [[String]: Int] = [:]
        var found: [WantedSubagent] = []
        for event in events {
            guard case .subagent(let subagent) = event.kind else { continue }
            var rank = 0
            if let digest = subagent.promptDigest {
                rank = ranks[[event.id.sessionID, digest], default: 0]
                ranks[[event.id.sessionID, digest]] = rank + 1
            }
            found.append(
                WantedSubagent(
                    key: .init(sessionID: event.id.sessionID, callID: subagent.callID),
                    subagent: subagent, rank: rank))
        }
        let working = Set(
            found.filter { $0.subagent.state == .working }.suffix(limit).map(\.key))
        return found.filter { open.contains($0.key) || working.contains($0.key) }
    }

    func finishSubagent(_ key: ChatSubagentKey) {
        let isWorking = events.contains { event in
            guard event.id.sessionID == key.sessionID, case .subagent(let subagent) = event.kind
            else { return false }
            return subagent.callID == key.callID && subagent.state == .working
        }
        guard isWorking else { return }
        log.finishSubagent(key)
        rebuild()
    }

    /// - Parameter isLive: False when the agent stopped, and for a conversation
    ///   from the index.
    func setLive(_ isLive: Bool) {
        guard isLive != self.isLive else { return }
        self.isLive = isLive
        guard !isLive, !runningWork.isEmpty else { return }
        log.cutOffWork()
        rebuild()
    }

    /// - Parameter date: Nil when Rafu cannot tell it.
    func setProgramStart(_ date: Date?) {
        guard date != programStart else { return }
        programStart = date
        guard let date, !runningWork.isEmpty else { return }
        log.cutOffWork(startedBefore: date)
        rebuild()
    }

    // MARK: Monitors

    /// Ends the monitors whose time limit is over.
    func endMonitors() {
        log.endMonitors(at: now())
        rebuild()
    }

    private func scheduleMonitorEnd() {
        let next = log.nextMonitorEnd
        guard next != monitorEnd?.date else { return }
        monitorEnd?.task.cancel()
        monitorEnd = next.map { date in
            let wait = date.timeIntervalSince(now())
            let task = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(wait, 0) + 0.5))
                guard !Task.isCancelled else { return }
                self?.monitorEnd = nil
                self?.endMonitors()
            }
            return (date, task)
        }
    }

    // MARK: Updates

    /// - Parameters:
    ///   - isOld: The lines were in the file before Rafu opened it.
    ///   - isAtEnd: False when the file has more lines, which come next.
    func apply(_ update: ChatSourceUpdate, isOld: Bool = false, isAtEnd: Bool = true) {
        switch update {
        case .appended(let new):
            setCatchingUp(!isAtEnd)
            append(new, isOld: isOld)
        case .sessionChanged(let session, let change):
            setCatchingUp(false)
            begin(session, change)
        case .reset:
            if let sessionID {
                log.remove(sessionID: sessionID)
                skippedLines[sessionID] = nil
            }
            // The old events stay until the new file is read.
            setCatchingUp(true)
        case .problem(let problem):
            show(problem)
            guard isCatchingUp else { return }
            setCatchingUp(false)
            rebuild()
        }
    }

    private func setCatchingUp(_ value: Bool) {
        if isCatchingUp != value { isCatchingUp = value }
    }

    /// Call it before `apply`, with what the source of this session left out.
    func noteSkippedLines(_ count: UInt64) {
        guard count > 0, let sessionID else { return }
        skippedLines[sessionID] = count
    }

    /// What Grok Build keeps next to its transcript. Nil: Rafu cannot tell it.
    func setFacts(_ facts: GrokSessionFacts?) {
        settings = facts?.settings
        sessionUsage = facts?.usage
    }

    /// What a read beside the feed found.
    ///
    /// - Parameter isNewest: False when the feed gives the titles too: its title
    ///   can be newer than the one of the read.
    func setTitle(_ found: ChatSessionTitle, isNewest: Bool) {
        var title = isNewest ? sessionTitle : found
        title.update(with: isNewest ? found : sessionTitle)
        sessionTitle = title
    }

    func show(_ problem: ChatSourceProblem?) {
        if self.problem != problem { self.problem = problem }
    }

    func setBridgeEntries(_ entries: [ChatPeerLogEntry]) {
        guard entries != bridgeEntries else { return }
        bridgeEntries = entries
        rebuild()
    }

    func setBoardChanges(_ entries: [ChatBoardChangeLog.Entry]) {
        guard entries != boardChanges else { return }
        boardChanges = entries
        rebuild()
    }

    func stop() {
        confirmation?.cancel()
        confirmation = nil
        monitorEnd?.task.cancel()
        monitorEnd = nil
    }

    private func append(_ new: [ChatEvent], isOld: Bool) {
        show(nil)
        let seen = sessionID.flatMap { lastLines[$0] } ?? -1
        if let sessionID, let line = new.map(\.id.line).max() {
            let last = max(lastLines[sessionID] ?? -1, Int64(clamping: line))
            lastLines[sessionID] = last
            if isFirstVisit {
                if isOld {
                    readPoint = ReadPoint(sessionID: sessionID, line: last)
                } else {
                    isFirstVisit = false
                }
            }
        }
        // Kept apart from the events: in the log, the item limit removes them.
        let new = new.filter { event in
            switch event.kind {
            case .settings(let settings): self.settings = settings
            case .title(let title): sessionTitle.update(with: title)
            default: return true
            }
            return false
        }
        log.append(new, arrival: isOld ? nil : now(), isUnread: isUnread)
        if !isLive {
            log.cutOffWork()
        } else if let programStart {
            log.cutOffWork(startedBefore: programStart)
        }
        log.endMonitors(at: now())
        // A line with no time that is read again could confirm a later message.
        confirmPending(
            with: new.filter { $0.timestamp != nil || Int64(clamping: $0.id.line) > seen })
        rebuild()
    }

    private func begin(_ session: ChatSessionRef, _ change: ChatSessionChange) {
        let isFirst = sessionID == nil
        sessionID = session.sessionID
        settings = nil
        sessionTitle = ChatSessionTitle()
        sessionUsage = nil
        show(nil)
        if isFirst {
            if isFirstVisit { readPoint = ReadPoint(sessionID: session.sessionID, line: -1) }
            return
        }
        isFirstVisit = false
        log.cutOffWork()
        // No time: the new file can have lines from before Rafu saw the change.
        log.append(
            [
                ChatEvent(
                    id: .init(sessionID: "boundary:\(UUID().uuidString)", line: 0), order: 0,
                    timestamp: nil, kind: .sessionBoundary(change))
            ], arrival: nil)
        rebuild()
    }

    private func rebuild() {
        guard !isCatchingUp else { return }
        let content = log.content(with: bridgeEntries, changes: boardChanges)
        events = ChatViewCorrection.applied(to: content.events)
        // A corrected view is a part of the reply before it, and no new message.
        let corrections =
            events.count == content.events.count
            ? [] : Set(content.events.map(\.id)).subtracting(events.map(\.id))
        droppedCount =
            content.droppedCount
            + skippedLines.values.reduce(0) { $0 + Int(clamping: $1) }
        let unreadBridge = events.count { event in
            guard event.id.sessionID.hasPrefix("bridge:"), let date = event.timestamp,
                case .peerMessage(let message) = event.kind
            else { return false }
            return message.direction == .received && date > lastReadAt
        }
        let unread = log.unreadCount(except: corrections) + unreadBridge
        if unread != unreadCount { unreadCount = unread }
        var ended: Set<String> = []
        let workEvents = ChatRunningWork.events(in: events)
        if workEvents != self.workEvents { self.workEvents = workEvents }
        for case .subagent(let subagent) in workEvents.map(\.kind) {
            if subagent.state != .working, !subagent.isCutOff, let id = subagent.agentID {
                ended.insert(id)
            }
        }
        let work = ChatRunningWork.count(in: workEvents)
        if work != runningWork { runningWork = work }
        endedSubagents = ended
        scheduleMonitorEnd()
        onSubagentsChange?()
        onReadStateChange?()
    }
}
