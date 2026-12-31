import Foundation
import OSLog
import RafuCore

/// Holds the messages that a terminal cannot take yet, and types each one time
/// when it can. In memory only: never saved and never logged.
///
/// These lines never go to `CanvasBoardState.pendingTerminalLines`: that queue
/// types as soon as the shell is quiet, so the shell would run the message.
@MainActor
final class ChatSendQueue {
    static let shared = ChatSendQueue()
    static let limit = CanvasBoardState.pendingTerminalLineLimit
    static let lifetime = CanvasBoardState.pendingTerminalLineLifetime
    /// A program can connect a moment before it draws its input field.
    static let settle: TimeInterval = 1
    /// How long the terminal can show a shell before the start counts as failed.
    static let shellGrace = ChatStartHealth.grace

    static let expiredReason = "The agent could not take it in 15 minutes."
    static let noAgentReason = "Rafu does not see the agent in its terminal."

    /// The parts that a test replaces.
    struct Parts {
        /// The second value: a message of the user waits, so the screen can be read.
        var readiness:
            @MainActor (WorkspaceTerminalController, Bool) -> ChatTerminalReadiness.State = {
                ChatTerminalReadiness.shared.state(of: $0, readsScreen: $1)
            }
        var owesReturn: @MainActor (WorkspaceTerminalController) -> Bool = { $0.isReturnPending }
        var isChangingSettings: @MainActor (CanvasCardID) -> Bool = {
            ChatAgentSettingsStore.shared.isChanging($0)
        }
        var type: @MainActor (WorkspaceTerminalController, String) -> Bool = {
            ChatTerminalReadiness.shared.type($1, into: $0)
        }
        var update:
            @MainActor (CanvasID, CanvasCardID, ChatPendingMessage.ID, ChatPendingMessage.State)
                -> Void = { board, card, id, state in
                    EnsembleChatServices.shared.conversations?
                        .conversation(board: board, card: card).updatePending(id: id, state: state)
                }
        var closeViews: @MainActor (CanvasCardID, CanvasID) -> Void = ChatRichViews.closeLive
        var records: ChatStartRecords = .shared
        var now: @MainActor () -> Date = { Date() }
        /// What Rafu knows about the terminal, for the log. States only.
        var facts: @MainActor (WorkspaceTerminalController) -> String = {
            ChatTerminalReadiness.shared.summary(of: $0)
        }
        /// States and seconds only, never a text of a message or a terminal.
        var log: @MainActor (String) -> Void = {
            ChatSendQueue.logger.notice("\($0, privacy: .public)")
        }
    }

    private static let logger = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "ChatSend")

    private struct Entry {
        weak var board: CanvasBoardState?
        weak var session: WorkspaceSession?
        var messages: [ChatPendingMessage] = []
        var readySince: Date?
        var shellSince: Date?
        /// Nil until the first look.
        var readiness: ChatTerminalReadiness.State?
    }

    private struct Look {
        let controller: WorkspaceTerminalController?
        let readiness: ChatTerminalReadiness.State
        /// Another line of Rafu waits for this terminal, or its result does.
        let hasOtherLine: Bool
        let isStarting: Bool
        let giveUpReason: String?
        let isResumeFailure: Bool
    }

    private let parts: Parts
    private var entries: [CanvasCardID: Entry] = [:]
    private var observation: LiveActivityObservation<[CanvasCardID: Look]>?
    private var nextLook: Task<Void, Never>?

    init(parts: Parts = Parts()) { self.parts = parts }

    func count(for card: CanvasCardID) -> Int { entries[card]?.messages.count ?? 0 }

    /// The files of the messages that wait here.
    var attachmentPaths: Set<String> {
        Set(
            entries.values.flatMap(\.messages).flatMap {
                $0.attachments.map(\.path) + $0.quotes.compactMap(\.filePath)
            })
    }

    /// The caller checks `limit` first, because it can start the agent only
    /// for a message that the queue takes.
    func add(
        _ message: ChatPendingMessage, to card: CanvasCardID, on board: CanvasBoardState,
        session: WorkspaceSession
    ) {
        entries[card, default: Entry(board: board, session: session)].messages.append(message)
        if case .held(let reason) = message.state {
            let facts =
                Self.controller(of: card, on: board, session: session).map(parts.facts)
                ?? "no terminal"
            parts.log(
                "\(card.rawValue.uuidString.prefix(8)) message \(message.id.uuidString.prefix(8)) waits: \(reason); \(facts), 0 s"
            )
        }
        // In a later turn, so that the chat has the message before its state changes.
        Task { [weak self] in self?.look() }
    }

    /// Reads each terminal now, and again after each change.
    func look() {
        let observation =
            observation
            ?? LiveActivityObservation(
                read: { [weak self] in self?.read() ?? [:] },
                apply: { [weak self] in self?.apply($0) })
        self.observation = observation
        observation.start()
    }

    /// The terminal of a card. Nil when it has none now.
    static func controller(
        of card: CanvasCardID, on board: CanvasBoardState, session: WorkspaceSession
    ) -> WorkspaceTerminalController? {
        guard case .terminal(let groupID)? = board.cards.first(where: { $0.id == card })?.content
        else { return nil }
        return session.terminal.terminalGroup(groupID)?.panes.first
            .flatMap { session.terminal.terminalController(for: $0.id) }
    }

    // MARK: Steps

    /// A card that is no longer on an open board has no value.
    private func read() -> [CanvasCardID: Look] {
        var looks: [CanvasCardID: Look] = [:]
        for (card, entry) in entries {
            guard let board = entry.board, let session = entry.session,
                session.canvas.boards[board.id] != nil,
                board.cards.contains(where: { $0.id == card })
            else { continue }
            let controller = Self.controller(of: card, on: board, session: session)
            let isFromUser = entry.messages.contains { $0.author == .user }
            looks[card] = Look(
                controller: controller,
                readiness: controller.map { parts.readiness($0, isFromUser) } ?? .stopped,
                hasOtherLine: board.pendingTerminalLineCount(for: card) > 0
                    || parts.isChangingSettings(card),
                isStarting: parts.records.isStarting(card),
                giveUpReason: parts.records[card]?.giveUpReason,
                isResumeFailure: parts.records[card]?.isResumeFailure == true)
        }
        return looks
    }

    /// Runs in the same turn as `read`, so what it read is still true.
    private func apply(_ looks: [CanvasCardID: Look]) {
        for card in Array(entries.keys) {
            guard var entry = entries[card], let look = looks[card], let board = entry.board
            else {
                entries[card] = nil
                continue
            }
            advance(&entry, look, card: card, board: board)
            entries[card] = entry.messages.isEmpty ? nil : entry
        }
        scheduleNextLook()
    }

    private func advance(
        _ entry: inout Entry, _ look: Look, card: CanvasCardID, board: CanvasBoardState
    ) {
        let now = parts.now()
        let terminal = card.rawValue.uuidString.prefix(8)
        func log(_ message: ChatPendingMessage, _ words: String) {
            let seconds = Int(now.timeIntervalSince(message.sentAt).rounded())
            parts.log(
                "\(terminal) message \(message.id.uuidString.prefix(8)) \(words), \(seconds) s")
        }
        func setState(_ message: ChatPendingMessage, _ state: ChatPendingMessage.State) {
            parts.update(board.id, card, message.id, state)
            switch state {
            case .held(let reason):
                log(
                    message,
                    "waits: \(reason); " + (look.controller.map(parts.facts) ?? "no terminal"))
            case .waiting: log(message, "typed")
            case .notSent: log(message, "not sent, agent \(look.readiness)")
            case .recorded, .unconfirmed: break
            }
        }
        entry.messages.removeAll { message in
            guard now.timeIntervalSince(message.sentAt) >= Self.lifetime else { return false }
            setState(message, .notSent(Self.expiredReason))
            return true
        }

        entry.readiness = look.readiness
        entry.shellSince = look.readiness == .noAgent ? entry.shellSince ?? now : nil
        // The settle time starts again after the other line.
        entry.readySince =
            look.readiness == .ready && !look.hasOtherLine ? entry.readySince ?? now : nil
        var hold: ChatPendingMessage.HoldReason
        var failure: String?
        switch look.readiness {
        case .ready where look.hasOtherLine: hold = .otherLine
        case .ready:
            guard let readySince = entry.readySince, let controller = look.controller,
                now.timeIntervalSince(readySince) >= Self.settle,
                !parts.owesReturn(controller), let next = entry.messages.first
            else { return }
            // One line for each look: its Return must go before the next line.
            guard parts.type(controller, next.text) else { return }
            entry.messages.removeFirst()
            setState(next, .waiting)
            if next.author == .user { parts.closeViews(card, board.id) }
            return
        case .starting: hold = .starting
        case .question: hold = .question
        case .approval: hold = .approval
        case .stopped:
            hold = .stopped
            if !look.isStarting {
                failure = look.giveUpReason ?? ChatStartHealth.notRunning
            }
        case .noAgent:
            hold = .starting
            let wait = entry.shellSince.map(now.timeIntervalSince) ?? 0
            let isLate = wait >= Self.shellGrace && board.pendingTerminalLineCount(for: card) == 0
            failure = look.giveUpReason ?? (isLate ? Self.noAgentReason : nil)
        }
        // The user decides: a new conversation gets the messages.
        if failure != nil, look.isResumeFailure {
            hold = .notResumed
            failure = nil
        }
        if let failure {
            for message in entry.messages { setState(message, .notSent(failure)) }
            entry.messages = []
            return
        }
        for index in entry.messages.indices where entry.messages[index].state != .held(hold) {
            entry.messages[index].setState(.held(hold), at: now)
            setState(entry.messages[index], .held(hold))
        }
    }

    /// A few values are not observable: the owed Return, the age of a bridge
    /// connection, the watch for a start question, the rows of the terminal. So
    /// one later look waits, and only while a message is held.
    private func scheduleNextLook() {
        nextLook?.cancel()
        nextLook = nil
        guard !entries.isEmpty else {
            observation?.stop()
            return
        }
        let delay =
            entries.values.map {
                Self.lookInterval(isReady: $0.readySince != nil, readiness: $0.readiness)
            }.min() ?? .seconds(5)
        nextLook = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.look()
        }
    }

    static func lookInterval(isReady: Bool, readiness: ChatTerminalReadiness.State?) -> Duration {
        if isReady { return .milliseconds(300) }
        switch readiness {
        case .starting, .question: return .milliseconds(500)
        case .ready, .stopped, .noAgent, .approval, nil: return .seconds(5)
        }
    }
}
