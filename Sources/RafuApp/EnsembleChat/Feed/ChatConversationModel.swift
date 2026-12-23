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
    private(set) var droppedCount = 0
    var capabilities: ChatCapabilities?
    private(set) var unreadCount = 0

    /// Called when `readPoint` or `unreadCount` can have a new value.
    @ObservationIgnored var onReadStateChange: (@MainActor () -> Void)?
    @ObservationIgnored private(set) var readPoint: ReadPoint?

    @ObservationIgnored private var log: ChatConversationLog
    @ObservationIgnored private var bridgeEntries: [ChatPeerLogEntry] = []
    @ObservationIgnored private var sessionID: String?
    @ObservationIgnored private var lastLines: [String: Int64] = [:]
    /// The user never opened this agent before, so its old lines are not news.
    @ObservationIgnored private var isFirstVisit = true
    /// Bridge messages have no line, so they are read by time.
    @ObservationIgnored private var lastReadAt: Date
    @ObservationIgnored private var confirmation: Task<Void, Never>?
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
            pending.remove(at: pending.firstIndex(where: isRecorded) ?? 0)
        }
        scheduleConfirmation()
    }

    /// Gives a message that waited too long the state "not confirmed".
    func confirmPending(with events: [ChatEvent] = []) {
        guard !pending.isEmpty else { return }
        let updated = ChatPendingReconciler.reconcile(
            pending, with: events, now: now(), confirmationInterval: Self.confirmationInterval)
        if updated != pending { pending = updated }
    }

    private func scheduleConfirmation() {
        confirmation?.cancel()
        confirmation = nil
        guard let oldest = pending.first(where: { $0.state == .waiting }) else { return }
        let wait = oldest.sentAt.addingTimeInterval(Self.confirmationInterval)
            .timeIntervalSince(now())
        confirmation = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(wait, 0) + 1))
            guard !Task.isCancelled, let self else { return }
            confirmPending()
            scheduleConfirmation()
        }
    }

    // MARK: Updates

    /// - Parameter isOld: The lines were in the file before Rafu opened it.
    func apply(_ update: ChatSourceUpdate, isOld: Bool = false) {
        switch update {
        case .appended(let new): append(new, isOld: isOld)
        case .sessionChanged(let session, let change): begin(session, change)
        case .reset:
            if let sessionID { log.remove(sessionID: sessionID) }
            rebuild()
        case .problem(let problem): show(problem)
        }
    }

    func show(_ problem: ChatSourceProblem?) {
        if self.problem != problem { self.problem = problem }
    }

    func setBridgeEntries(_ entries: [ChatPeerLogEntry]) {
        guard entries != bridgeEntries else { return }
        bridgeEntries = entries
        rebuild()
    }

    func stop() {
        confirmation?.cancel()
        confirmation = nil
    }

    private func append(_ new: [ChatEvent], isOld: Bool) {
        show(nil)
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
        log.append(new, arrival: isOld ? nil : now(), isUnread: isUnread)
        confirmPending(with: new)
        rebuild()
    }

    private func begin(_ session: ChatSessionRef, _ change: ChatSessionChange) {
        let isFirst = sessionID == nil
        sessionID = session.sessionID
        show(nil)
        if isFirst {
            if isFirstVisit { readPoint = ReadPoint(sessionID: session.sessionID, line: -1) }
            return
        }
        isFirstVisit = false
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
        let content = log.content(with: bridgeEntries)
        events = content.events
        droppedCount = content.droppedCount
        let unreadBridge = events.count { event in
            guard event.id.sessionID.hasPrefix("bridge:"), let date = event.timestamp,
                case .peerMessage(let message) = event.kind
            else { return false }
            return message.direction == .received && date > lastReadAt
        }
        let unread = log.unreadCount + unreadBridge
        if unread != unreadCount { unreadCount = unread }
        onReadStateChange?()
    }
}
