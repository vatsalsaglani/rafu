import AppKit
import Observation
import RafuCore
import SwiftUI

/// The replies above the message field of one board. It gives the rules
/// (`CanvasReplyBoard`) what the agents say, the time and the pointer, and does
/// what the rules ask for. The text is in memory only: never saved, never logged.
///
/// It reads the conversations only between `start()` and `stop()`. One timer runs
/// while something must happen later, and none at rest.
@Observable
@MainActor
final class CanvasReplyStore {
    /// What a test replaces.
    struct Parts {
        var services: EnsembleChatServices = .shared
        var requests: AgentRequestStore = .shared
        var clock: any RafuActivityClock = RafuActivitySystemClock()
        /// A prompt before this time does not address an agent.
        var appStart: Date = NSRunningApplication.current.launchDate ?? Date()
        var actions = Actions()
    }

    /// What the rules ask for outside this store.
    struct Actions {
        /// The tick on the card. The store itself marks the conversation read.
        var markReplyRead: @MainActor (CanvasCardID, CanvasBoardState, WorkspaceSession) -> Void = {
            guard let controller = ChatSendQueue.controller(of: $0, on: $1, session: $2)
            else { return }
            AgentActivityStore.shared.markReplyRead(for: controller)
        }
        var announce: @MainActor (_ text: String, _ isUrgent: Bool) -> Void = {
            var words = AttributedString($0)
            words.accessibilitySpeechAnnouncementPriority = $1 ? .high : .default
            AccessibilityNotification.Announcement(words).post()
        }
        var address: @MainActor (CanvasCardID, CanvasBoardState) -> Void = {
            EnsembleChatViewStates.shared.state(for: $1).screen.open($0)
            CanvasMessageFieldStates.shared.state(for: $1).address($0)
        }
        var showCard: @MainActor (CanvasCardID, CanvasBoardState) -> Void = {
            $1.showAboveMessageField($0)
        }
        var openChat: @MainActor (CanvasCardID, CanvasBoardState) -> Void = {
            EnsembleChatViewStates.shared.state(for: $1).screen.open($0)
            EnsembleViewSwitching.set(.chat, for: $1, in: .ensemble)
        }
    }

    private(set) var replies = CanvasReplyBoard()
    /// The agents that the board has now.
    private(set) var agents: [CanvasCardID: CanvasReplyAgent] = [:]
    /// The last change came from a key, so it shows at once. A view reads it only
    /// when `replies` changed.
    @ObservationIgnored private(set) var isInstant = false

    /// Set it so that the first request of a conversation runs the observation again.
    private var conversations: [CanvasCardID: any ChatConversationViewing] = [:]

    @ObservationIgnored private weak var board: CanvasBoardState?
    @ObservationIgnored private weak var session: WorkspaceSession?
    @ObservationIgnored private let parts: Parts
    @ObservationIgnored private var readers: [CanvasCardID: CanvasReplyReader] = [:]
    /// The count of the last look. A change to zero is a look in another place.
    @ObservationIgnored private var unread: [CanvasCardID: Int] = [:]
    @ObservationIgnored private var messages = CanvasReplyMessageReader()
    @ObservationIgnored private var knownProblems: Set<ChatPendingMessage.ID> = []
    @ObservationIgnored private var context: CanvasReplyBoard.Context

    @ObservationIgnored private var feed: LiveActivityObservation<CanvasReplyFeed.Reading>?
    @ObservationIgnored private var draft: LiveActivityObservation<Bool>?
    @ObservationIgnored private var isRunning = false
    /// The first look after `start()`: the user can have read the replies in Chat.
    @ObservationIgnored private var isReturning = false
    @ObservationIgnored private var windowIsKey = true

    @ObservationIgnored private var wake: (at: Date, timer: RafuActivityTimer)?
    /// Counts the looks at the movement of the board. An old one does nothing.
    @ObservationIgnored private var boardWatch: (id: Int, isOn: Bool) = (0, false)
    @ObservationIgnored private var restTimer: RafuActivityTimer?

    init(board: CanvasBoardState, session: WorkspaceSession, parts: Parts = Parts()) {
        self.board = board
        self.session = session
        self.parts = parts
        context = CanvasReplyBoard.Context(now: parts.clock.now)
    }

    isolated deinit {
        wake?.timer.cancel()
        restTimer?.cancel()
    }

    /// Sample replies for the live preview. Never with `start()`.
    func show(_ replies: CanvasReplyBoard, agents: [CanvasCardID: CanvasReplyAgent]) {
        guard !isRunning else { return }
        self.replies = replies
        self.agents = agents
    }

    /// The place of the answers, for the view of a question.
    var requests: AgentRequestStore { parts.requests }

    // MARK: Life

    /// The reply stack shows. It installs the chat parts itself, because the
    /// message field can be hidden.
    func start() {
        guard !isRunning, let board else { return }
        isRunning = true
        isReturning = true
        parts.services.installOnce()

        let screen = EnsembleChatViewStates.shared.state(for: board).screen
        context.draftIsEmpty = screen.isDraftEmpty
        var isFirst = true
        let draft = LiveActivityObservation(
            read: { [weak screen] in screen?.isDraftEmpty ?? true },
            apply: { [weak self] isEmpty in
                // The first call is not a key.
                if !isFirst { self?.typed(draftIsEmpty: isEmpty) }
                isFirst = false
            })
        self.draft = draft
        draft.start()

        let source = CanvasReplyFeed(services: parts.services, requests: parts.requests)
        let feed = LiveActivityObservation(
            read: { [weak self] in self?.read(source) ?? .init() },
            apply: { [weak self] in self?.apply($0) })
        self.feed = feed
        feed.start()
    }

    /// The board view goes. What comes from now on is new at the next `start()`.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        feed?.stop()
        feed = nil
        draft?.stop()
        draft = nil
        context.pointerGroup = nil
        send([.presence(false)])
        wake?.timer.cancel()
        wake = nil
        stopWatchingBoard()
    }

    // MARK: What the views tell

    func setWindowIsKey(_ isKey: Bool) {
        guard windowIsKey != isKey else { return }
        windowIsKey = isKey
        if isRunning { send([.presence(isKey)]) }
    }

    func setMode(_ mode: CanvasReplyMode) {
        guard context.mode != mode else { return }
        context.mode = mode
        send([.refresh])
    }

    /// The object below the pointer, or nil.
    func setPointer(_ group: CanvasReplyGroup.ID?) {
        guard isRunning, context.pointerGroup != group else { return }
        context.pointerGroup = group
        send([.refresh])
    }

    /// The pointer came to `group`, or it left. It can come to the next object
    /// before it leaves this one.
    func pointer(isOn: Bool, _ group: CanvasReplyGroup.ID) {
        if isOn { setPointer(group) } else if context.pointerGroup == group { setPointer(nil) }
    }

    /// Nothing for a sample, and nothing while the stack does not show.
    func perform(_ event: CanvasReplyBoard.Event) {
        guard isRunning else { return }
        send([event], isInstant: NSApp?.currentEvent?.type == .keyDown)
    }

    /// The same for the object that the keys are for. Nothing without one.
    func performFront(_ event: (CanvasReplyGroup.ID) -> CanvasReplyBoard.Event) {
        if let front = replies.front { perform(event(front)) }
    }

    /// Escape. False when there is no reply, so that the key does what it did.
    func dismissFront() -> Bool {
        guard isRunning, replies.takesEscape else { return false }
        send([.escape], isInstant: true)
        return true
    }

    private func typed(draftIsEmpty: Bool) {
        context.draftIsEmpty = draftIsEmpty
        context.lastKeyAt = parts.clock.now
        send([.refresh])
    }

    // MARK: What the agents say

    private func read(_ source: CanvasReplyFeed) -> CanvasReplyFeed.Reading {
        guard let board, let session else { return .init() }
        return source.read(board, session, conversations)
    }

    private func apply(_ reading: CanvasReplyFeed.Reading) {
        guard isRunning else { return }
        let hasAll = updateConversations(reading.agents)
        let cards = Set(reading.agents.map(\.card))
        readers = readers.filter { cards.contains($0.key) }
        unread = unread.filter { cards.contains($0.key) }
        let shown = Dictionary(
            reading.agents.map { ($0.card, $0.shown) }, uniquingKeysWith: { first, _ in first })
        if agents != shown { agents = shown }
        context.workingCards = Set(shown.filter(\.value.isWorking).keys)
        context.names = shown.mapValues(\.shownName)
        if let board, let last = context.keyboardCard, last != reading.keyboardCard {
            context.cardLeftBehind = Self.isReadable(last, on: board) ? nil : last
        }
        context.keyboardCard = reading.keyboardCard
        lookAtBoard()

        var events: [CanvasReplyBoard.Event] = [.cards(cards)]
        var items: [CanvasReplyItem] = []
        for agent in reading.agents {
            guard let conversation = agent.conversation else { continue }
            if unread[agent.card, default: 0] > 0, conversation.unreadCount == 0 {
                events.append(.readElsewhere(agent.card))
            }
            unread[agent.card] = conversation.unreadCount
            let isFirstLook = readers[agent.card] == nil
            items += newItems(of: agent, conversation)
            for problem in conversation.problems
            where knownProblems.insert(problem.id).inserted && !isFirstLook {
                events.append(.problem(problem, agent.card))
            }
        }
        events += items.sorted { $0.date < $1.date }.map { .replied($0) }
        // Nobody wants the messages from before the user came to the board.
        let new = messages.read(reading)
        if !isReturning { events += new.map { .message($0) } }
        events.append(
            .requests(
                Dictionary(
                    reading.agents.compactMap { agent in agent.request.map { (agent.card, $0) } },
                    uniquingKeysWith: { first, _ in first })))
        // The user is back only when what came in between is here.
        if hasAll {
            isReturning = false
            events.append(.presence(windowIsKey))
        }
        send(events)
    }

    /// Asks for the conversation of each agent, outside the tracked read.
    ///
    /// - Returns: False when the reading does not have all of them. The change of
    ///   `conversations` then gives another reading.
    private func updateConversations(_ agents: [CanvasReplyFeed.Agent]) -> Bool {
        guard let board, let provider = parts.services.conversations else { return true }
        var updated: [CanvasCardID: any ChatConversationViewing] = [:]
        var hasChanged = conversations.count != agents.count
        for agent in agents {
            let conversation = provider.conversation(board: board.id, card: agent.card)
            updated[agent.card] = conversation
            guard conversation !== conversations[agent.card] else { continue }
            hasChanged = true
            readers[agent.card]?.conversationChanged()
        }
        if hasChanged { conversations = updated }
        return !hasChanged
    }

    private func newItems(
        of agent: CanvasReplyFeed.Agent, _ conversation: CanvasReplyFeed.Conversation
    ) -> [CanvasReplyItem] {
        let now = parts.clock.now
        var reader =
            readers[agent.card] ?? CanvasReplyReader(firstLook: now, appStart: parts.appStart)
        var items = reader.read(
            conversation.events, pending: conversation.pending, program: agent.program,
            card: agent.card, now: now)
        readers[agent.card] = reader
        if isReturning, !items.isEmpty {
            let unread = CanvasReplyReader.unread(
                conversation.events, count: conversation.unreadCount)
            for index in items.indices { items[index].isSeen = !unread.contains(items[index].id) }
        }
        return items
    }

    // MARK: The rules

    private func send(_ events: [CanvasReplyBoard.Event], isInstant: Bool = false) {
        var next = replies
        var effects: [CanvasReplyBoard.Effect] = []
        context.now = parts.clock.now
        for event in events { effects += next.apply(event, context) }
        // Observation tells each view about every write.
        if next != replies {
            self.isInstant = isInstant
            replies = next
        }
        for effect in effects { perform(effect) }
        scheduleWake()
        watchBoard()
    }

    // MARK: The place of the terminal

    /// The user can read the terminal that has the keyboard: the middle of its card
    /// is in view, and the board is not so small that a card shows its short form.
    static func isReadable(_ card: CanvasCardID, on board: CanvasBoardState) -> Bool {
        let viewport = board.viewport
        guard viewport.scale >= CanvasTerminalLiveRule.readableScale,
            let rect = board.cards.first(where: { $0.id == card })?.rect
        else { return false }
        let middle = CGPoint(
            x: (rect.x + rect.width / 2) * viewport.scale + viewport.x,
            y: (rect.y + rect.height / 2) * viewport.scale + viewport.y)
        return CGRect(origin: .zero, size: board.visibleSize).contains(middle)
    }

    /// Never in a tracked read: a step of a board move must not run the feed.
    private func lookAtBoard() {
        guard let board, let card = context.keyboardCard else { return }
        context.isKeyboardCardReadable = Self.isReadable(card, on: board)
    }

    /// Looks again when the board rests after its next move, and only while that
    /// can change what shows. The first step of a move gives one call, and then a
    /// timer waits for the end.
    private func watchBoard() {
        guard isRunning, let board, replies.dependsOnBoard(context) else {
            stopWatchingBoard()
            return
        }
        guard !boardWatch.isOn else { return }
        boardWatch = (boardWatch.id + 1, true)
        let id = boardWatch.id
        withObservationTracking {
            _ = board.viewport
        } onChange: { [weak self] in
            Task { @MainActor in self?.boardMoved(id) }
        }
    }

    private func boardMoved(_ id: Int) {
        guard let board, boardWatch.isOn, boardWatch.id == id else { return }
        let seen = board.stamp
        restTimer?.cancel()
        restTimer = parts.clock.schedule(after: CanvasBoardMotion.restSeconds) { [weak self] in
            guard let self, boardWatch.id == id else { return }
            guard self.board?.stamp == seen else { return boardMoved(id) }
            stopWatchingBoard()
            lookAtBoard()
            send([.refresh])
        }
    }

    private func stopWatchingBoard() {
        restTimer?.cancel()
        restTimer = nil
        boardWatch.isOn = false
    }

    private func perform(_ effect: CanvasReplyBoard.Effect) {
        guard let board, let session else { return }
        switch effect {
        case .markRead(let card):
            // Before the change, so that it is not a look in another place.
            unread[card] = 0
            conversations[card]?.markRead()
            parts.actions.markReplyRead(card, board, session)
        case .announce(let text, let isUrgent): parts.actions.announce(text, isUrgent)
        case .address(let card): parts.actions.address(card, board)
        case .showCard(let card): parts.actions.showCard(card, board)
        case .openChat(let card): parts.actions.openChat(card, board)
        }
    }

    private func scheduleWake() {
        guard isRunning, let next = replies.nextWake(context) else {
            wake?.timer.cancel()
            wake = nil
            return
        }
        // A key moves the time to a later one. The early call then looks again, so
        // that no key starts a timer.
        if let wake, wake.at <= next { return }
        wake?.timer.cancel()
        let delay = max(0, next.timeIntervalSince(parts.clock.now))
        let timer = parts.clock.schedule(after: delay) { [weak self] in
            guard let self else { return }
            wake = nil
            send([.refresh])
        }
        wake = (next, timer)
    }
}

extension CanvasReplyStore: ChatRedactedDescription {
    nonisolated var redactedSummary: String { "CanvasReplyStore" }
}

/// One store for each open board. It goes with its board.
@MainActor
final class CanvasReplyStores {
    static let shared = CanvasReplyStores()

    private struct Entry {
        weak var board: CanvasBoardState?
        let store: CanvasReplyStore
    }

    private var entries: [Entry] = []

    /// Nil until a view of the board asked for it with `store(for:session:)`.
    func existing(for board: CanvasBoardState) -> CanvasReplyStore? {
        entries.first { $0.board === board }?.store
    }

    func store(
        for board: CanvasBoardState, session: WorkspaceSession,
        services: EnsembleChatServices = .shared
    ) -> CanvasReplyStore {
        if let store = existing(for: board) { return store }
        entries.removeAll { $0.board == nil }
        let store = CanvasReplyStore(
            board: board, session: session, parts: .init(services: services))
        entries.append(Entry(board: board, store: store))
        return store
    }
}
