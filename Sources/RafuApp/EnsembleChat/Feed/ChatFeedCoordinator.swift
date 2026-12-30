import Foundation
import RafuCore

/// A source that knows how far it read its file.
nonisolated protocol ChatSourcePosition {
    var readOffset: Int64 { get }
    /// How many lines at the start of a large file it left out.
    var skippedLines: UInt64 { get }
    /// False while the file has more than the updates so far gave.
    var isAtEnd: Bool { get }
}

nonisolated extension ChatSourcePosition {
    var skippedLines: UInt64 { 0 }
    var isAtEnd: Bool { true }
}

extension ChatFileSource: ChatSourcePosition {}

/// The parts of a feed that a test replaces.
struct ChatFeedParts {
    var finder: any ChatSessionFinding
    var agentProcesses: @Sendable (Int32, ChatProgram) async -> [Int32] = {
        await ChatAgentProcesses.find(shellProcessID: $0, program: $1)
    }
    var sources: any ChatSourceMaking = ChatFileSourceFactory()
    /// For the last conversation of an agent that does not run. Its streams end.
    var history: any ChatSourceMaking = ChatFileSourceFactory(follows: false)
    /// The chat also works when the index cannot be used.
    var store: (any ChatIndexStore)?
    /// The model and the tokens of a Grok Build session, by its id.
    var grokFacts: @Sendable (String) -> AsyncStream<GrokSessionFacts?> = { _ in
        AsyncStream { $0.finish() }
    }
    /// The same facts, one time.
    var lastGrokFacts: @Sendable (String) async -> GrokSessionFacts? = { _ in nil }
    /// The title of a session, one time.
    var title: @Sendable (ChatSessionRef) async -> ChatSessionTitle? = { _ in nil }
    /// A program can write the title a moment after the end of its turn.
    var titleDelay: Duration = .seconds(1)
    /// The file of a subagent. Nil when it is not there.
    var subagentSource: ChatSubagentSteps.Source = { await ChatSubagentFile.source(for: $0) }
    /// When a process started.
    var processStart: @Sendable (Int32) -> Date? = { ProcessDescendants.startDate(of: $0) }
    /// Gets what still runs in a terminal, for the state of its agent. Nil when
    /// the conversation no longer reads that terminal.
    var reportWork: @MainActor (AgentChatWork?, UUID) -> Void = { _, _ in }
    /// Gets the title of the conversation of a card, for a view that has no
    /// conversation. Nil when there is none now.
    var reportTitle: @MainActor (String?, CanvasCardID) -> Void = { _, _ in }
    /// The conversation of a card ended: another one took its place, or the agent
    /// stopped. Its rich views then never change.
    var closeViews: @MainActor (CanvasCardID, CanvasID) -> Void = { _, _ in }
    var now: @MainActor () -> Date = { Date() }
    var retryDelay: @Sendable (Int) -> Duration = { .seconds(min(2 << min($0, 4), 30)) }
    var saveInterval: Duration = .seconds(1)
}

/// Keeps one conversation on the current session of its agent.
///
/// It looks for the session when the terminal signal changes and when the file
/// is replaced. While it does not know the session, or the program has not
/// written the file, it looks again after a growing delay.
@MainActor
final class ChatFeedCoordinator {
    /// How long an agent can run with no known session before the chat says so.
    /// Grok Build's file was once late by about 50 seconds.
    nonisolated static let sessionGrace: TimeInterval = 90
    /// The most sessions that the last conversation of a stopped agent shows.
    nonisolated static let historyChainLimit = 3

    /// How many working subagents of the open conversation show their last step.
    nonisolated static let workingSubagentLimit = 3

    let model: ChatConversationModel
    private let subagents: ChatSubagentSteps
    private let board: CanvasID
    private let card: CanvasCardID
    private let parts: ChatFeedParts

    private(set) var session: ChatSessionRef?
    /// Nil also when `session` is only an old conversation from the index, or the
    /// one of an agent that stopped.
    var liveSessionID: String? { isHistory || hasAgentEnded ? nil : session?.sessionID }
    /// The agent that had `session` stopped, and Rafu did not find the session of
    /// the next one yet.
    private var hasAgentEnded = false
    private var signal: ChatTerminalSignal?
    private var agentProcessID: Int32?
    private var isStopped = false
    /// `session` is a background conversation that the terminal shows.
    private var isShownInPlace = false

    private var search: Task<Void, Never>?
    private var searchesAgain = false
    private var retry: Task<Void, Never>?
    private var attempt = 0
    private var unknownSince: Date?

    private var feed: Task<Void, Never>?
    private var facts: Task<Void, Never>?
    private var titleRead: Task<Void, Never>?
    private var hasFeedEnded = false
    /// The size of the file when the feed started. Lines before it are old.
    private var oldBytes: Int64 = 0

    /// The index rows of this card, by session id.
    private var rows: [String: ChatIndexSession] = [:]
    private var indexLoad: Task<Void, Never>?
    private var hasLoadedIndex = false
    private var wantsHistory = false
    /// The one read of the last conversation.
    private var history: Task<Void, Never>?
    /// `session` came from the index, and no agent runs it yet.
    private var isHistory = false
    /// How far each session was read since the app started.
    private var offsets: [String: Int64] = [:]
    private var changedRows: Set<String> = []
    private var hasMarkChanged = false
    private var save: Task<Void, Never>?

    init(
        board: CanvasID, card: CanvasCardID, parts: ChatFeedParts,
        limits: ChatConversationLimits = ChatConversationLimits()
    ) {
        self.board = board
        self.card = card
        self.parts = parts
        model = ChatConversationModel(limits: limits, now: parts.now)
        subagents = ChatSubagentSteps(source: parts.subagentSource, retryDelay: parts.retryDelay)
        model.subagentSteps = subagents
        model.onSubagentsChange = { [weak self] in self?.updateSubagents() }
        model.onTitleChange = { parts.reportTitle($0, card) }
        subagents.onEnd = { [weak self] in self?.model.finishSubagent($0) }
        model.onReadStateChange = { [weak self] in
            self?.hasMarkChanged = true
            self?.scheduleSave()
        }
    }

    /// Nil when the card has no terminal. The conversation then stays as it is.
    func update(_ signal: ChatTerminalSignal?) {
        guard !isStopped, signal != self.signal else { return }
        if let old = self.signal?.controllerID, old != signal?.controllerID {
            parts.reportWork(nil, old)
        }
        if let old = self.signal, old.runsAgent, !old.isSameRun(as: signal) {
            hasAgentEnded = true
            parts.closeViews(card, board)
        }
        let hasTurnEnded = self.signal.map { signal?.endsTurn(of: $0) ?? false } ?? false
        self.signal = signal
        // The file of Claude Code has the title, so the feed gives each new one.
        if hasTurnEnded, let session, session.program != .claudeCode {
            readTitle(of: session, after: parts.titleDelay)
        }
        model.setLive(signal?.shellProcessID != nil && signal?.program != nil)
        // Claude Code writes a line at once when it is idle. When it works, or
        // when no hook tells its state, the line can be in its queue.
        model.setIdle(signal?.program == .claudeCode && signal?.hookState == .finished)
        reportWork()
        attempt = 0
        retry?.cancel()
        guard signal?.shellProcessID != nil, signal?.program != nil else {
            unknownSince = nil
            if session == nil { model.show(nil) }
            startHistory()
            return
        }
        findSession()
    }

    func stop() {
        isStopped = true
        if let id = signal?.controllerID { parts.reportWork(nil, id) }
        if signal?.runsAgent == true { parts.closeViews(card, board) }
        search?.cancel()
        history?.cancel()
        retry?.cancel()
        feed?.cancel()
        facts?.cancel()
        titleRead?.cancel()
        parts.reportTitle(nil, card)
        subagents.stop()
        model.stop()
    }

    // MARK: Subagents

    private func reportWork() {
        guard let id = signal?.controllerID else { return }
        parts.reportWork(
            AgentChatWork(work: model.runningWork, endedSubagents: model.endedSubagents), id)
    }

    private func updateSubagents() {
        guard !isStopped else { return }
        reportWork()
        var wanted: [ChatSubagentKey: ChatSubagentRequest] = [:]
        for item in model.wantedSubagents(limit: Self.workingSubagentLimit) {
            guard let parent = parent(of: item.key),
                item.subagent.agentID != nil || item.subagent.promptDigest != nil
            else { continue }
            wanted[item.key] = ChatSubagentRequest(
                parent: parent, subagent: item.subagent, rank: item.rank,
                follows: item.subagent.state == .working)
        }
        subagents.update(wanted)
    }

    private func parent(of key: ChatSubagentKey) -> ChatSessionRef? {
        if let session, session.sessionID == key.sessionID { return session }
        return rows[key.sessionID].map {
            ChatSessionRef(
                program: $0.program, sessionID: $0.sessionID, fileURL: URL(filePath: $0.filePath))
        }
    }

    // MARK: The session

    private func findSession() {
        guard !isStopped else { return }
        guard search == nil else {
            searchesAgain = true
            return
        }
        search = Task {
            repeat {
                searchesAgain = false
                await findSessionOnce()
            } while searchesAgain && !isStopped
            search = nil
            startHistory()
        }
    }

    private func findSessionOnce() async {
        // A session that is read in half would be read two times.
        await history?.value
        guard let signal, let shell = signal.shellProcessID, let program = signal.program else {
            return
        }
        if let session, !isHistory, !hasFeedEnded, session.program == program,
            session.sessionID == signal.knownSessionID
        {
            hasAgentEnded = false
            return
        }
        let processes = await parts.agentProcesses(shell, program)
        let result = await parts.finder.find(
            program, agentProcessIDs: processes, sessionID: signal.knownSessionID)
        // The terminal can be another one now. Its change asked for a new search.
        guard !isStopped, self.signal?.controllerID == signal.controllerID,
            self.signal?.generation == signal.generation, self.signal?.program == program
        else { return }

        switch result {
        case .found(let found):
            unknownSince = nil
            retry?.cancel()
            if isHistory, isShown(found) {
                await goLive(found, processID: processes.first)
            } else if found != session {
                await follow(found, processID: processes.first)
            } else {
                hasAgentEnded = false
                if hasFeedEnded { await startFeed(found) }
            }
        case .fileMissing:
            unknownSince = nil
            if session == nil { model.show(nil) }
            scheduleRetry()
        case .unknown:
            // An agent between two sessions keeps the conversation it had.
            guard session == nil || isHistory else {
                // The next agent of this terminal has no live session yet.
                if hasAgentEnded, !signal.hooksAreMissing { scheduleRetry() }
                return
            }
            if signal.hooksAreMissing {
                model.show(.claudeCodeHooksNotConnected)
                return
            }
            let since = unknownSince ?? parts.now()
            unknownSince = since
            let isLate = parts.now().timeIntervalSince(since) >= Self.sessionGrace
            model.show(isLate ? .sessionNotFound : nil)
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        retry?.cancel()
        let delay = parts.retryDelay(attempt)
        attempt += 1
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay, tolerance: delay / 4)
            guard !Task.isCancelled else { return }
            self?.findSession()
        }
    }

    /// The agent continues the conversation that the index gave.
    private func goLive(_ found: ChatSessionRef, processID: Int32?) async {
        isHistory = false
        hasAgentEnded = false
        session = found
        noteProgramStart(processID)
        agentProcessID = processID
        changedRows.insert(found.sessionID)
        startFacts(found)
        readTitle(of: found)
        await startFeed(found)
        scheduleSave()
    }

    /// A background conversation runs in another process than the one that shows
    /// it.
    private func noteProgramStart(_ processID: Int32?) {
        model.setProgramStart(isShownInPlace ? nil : processID.flatMap(parts.processStart))
    }

    private func isShown(_ found: ChatSessionRef) -> Bool {
        guard let session else { return false }
        return found.program == session.program && found.sessionID == session.sessionID
            && found.fileURL.path(percentEncoded: false)
                == session.fileURL.path(percentEncoded: false)
    }

    private func follow(_ new: ChatSessionRef, processID: Int32?) async {
        feed?.cancel()
        facts?.cancel()
        await loadIndex()
        guard !isStopped else { return }
        // With no live session before, an open view is from the new one.
        if let old = liveSessionID, old != new.sessionID { parts.closeViews(card, board) }
        isHistory = false
        hasAgentEnded = false

        let previous = session
        let wasShownInPlace = isShownInPlace
        isShownInPlace = signal?.shownSessionID == new.sessionID
        let change: ChatSessionChange =
            if previous?.sessionID != new.sessionID,
                rows[new.sessionID] != nil || isShownInPlace || wasShownInPlace
            {
                .resumed
            } else if previous?.program == new.program, processID != nil,
                processID == agentProcessID
            {
                // The new file does not name the old session.
                .cleared(previous: nil)
            } else {
                .started
            }
        let time = parts.now()
        if let previous, previous.sessionID != new.sessionID {
            rows[previous.sessionID]?.supersededBy = new.sessionID
            changedRows.insert(previous.sessionID)
        }
        if let previous, previous.sessionID == new.sessionID {
            // The same session in another file: read that file from the start.
            offsets[new.sessionID] = nil
            session = new
            model.apply(.reset)
        } else {
            session = new
            model.apply(.sessionChanged(new, change))
        }
        agentProcessID = processID
        noteProgramStart(processID)
        rows[new.sessionID] = ChatIndexSession(
            boardID: board.rawValue, cardID: card.rawValue, program: new.program,
            sessionID: new.sessionID, filePath: new.fileURL.path(percentEncoded: false),
            readOffset: offsets[new.sessionID] ?? 0, fileSize: 0, modifiedAt: time,
            firstSeenAt: rows[new.sessionID]?.firstSeenAt ?? time, lastSeenAt: time)
        changedRows.insert(new.sessionID)
        startFacts(new)
        readTitle(of: new)
        await startFeed(new)
        scheduleSave()
    }

    // MARK: The feed

    private func startFeed(_ session: ChatSessionRef) async {
        feed?.cancel()
        oldBytes = await Self.stamp(session.fileURL)?.size ?? 0
        guard !isStopped, self.session == session else { return }
        hasFeedEnded = false
        // A session that comes back in this run continues after its last line.
        let source = parts.sources.source(
            for: session, startOffset: offsets[session.sessionID] ?? 0)
        model.capabilities = source.capabilities
        feed = Task { [weak self] in
            for await update in source.updates() {
                // `stop()` and a new feed cancel on this actor, so an update of
                // an old session never passes here.
                guard !Task.isCancelled else { return }
                self?.receive(update, from: source, of: session)
            }
            if !Task.isCancelled { self?.hasFeedEnded = true }
        }
    }

    private func startFacts(_ session: ChatSessionRef) {
        facts?.cancel()
        guard session.program == .grokBuild else { return }
        let updates = parts.grokFacts(session.sessionID)
        facts = Task { [weak self] in
            for await facts in updates {
                guard !Task.isCancelled else { return }
                self?.model.setFacts(facts)
            }
        }
    }

    /// Reads the title off the main actor. A new call takes the place of one that
    /// still waits.
    private func readTitle(of session: ChatSessionRef, after delay: Duration = .zero) {
        titleRead?.cancel()
        titleRead = Task { [weak self, title = parts.title] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let found = await title(session), !Task.isCancelled,
                let self, self.session == session
            else { return }
            model.setTitle(found, isNewest: session.program != .claudeCode)
        }
    }

    private func receive(
        _ update: ChatSourceUpdate, from source: any ChatSource, of session: ChatSessionRef
    ) {
        let position = source as? any ChatSourcePosition
        let offset = position?.readOffset
        model.noteSkippedLines(position?.skippedLines ?? 0)
        model.apply(
            update, isOld: offset.map { $0 <= oldBytes } ?? false,
            isAtEnd: position?.isAtEnd ?? true)
        if let offset {
            offsets[session.sessionID] = offset
            rows[session.sessionID]?.readOffset = offset
            changedRows.insert(session.sessionID)
            scheduleSave()
        }
        if update == .reset { findSession() }
    }

    // MARK: The last conversation

    /// The user looks at this agent. If it does not run, the chat shows its last
    /// conversation from the index. The files are read one time and not watched.
    func loadHistory() {
        wantsHistory = true
        startHistory()
    }

    private func startHistory() {
        let runs = signal?.shellProcessID != nil && signal?.program != nil
        guard wantsHistory, !isStopped, !runs, session == nil, search == nil, history == nil
        else { return }
        history = Task { await readHistory() }
    }

    private func readHistory() async {
        await loadIndex()
        let chain = await Self.lastSessions(Array(rows.values))
        guard !isStopped, !Task.isCancelled else { return }
        if chain.isEmpty, !rows.isEmpty { model.show(.fileUnreadable) }
        for row in chain {
            let session = ChatSessionRef(
                program: row.program, sessionID: row.sessionID, fileURL: URL(filePath: row.filePath)
            )
            self.session = session
            isHistory = true
            // The index does not say if it was `/clear` or a new start.
            model.apply(.sessionChanged(session, .started))
            let source = parts.history.source(for: session, startOffset: 0)
            model.capabilities = source.capabilities
            for await update in source.updates() {
                guard !isStopped, !Task.isCancelled else { return }
                let position = source as? any ChatSourcePosition
                model.noteSkippedLines(position?.skippedLines ?? 0)
                model.apply(update, isOld: true)
                guard let offset = position?.readOffset else { continue }
                offsets[row.sessionID] = offset
                rows[row.sessionID]?.readOffset = offset
            }
            guard !isStopped, !Task.isCancelled else { return }
            // Not `scheduleSave()`: a look must not make a session the newest one.
            if let read = rows[row.sessionID], read != row { try? await parts.store?.save(read) }
        }
        if let session { readTitle(of: session) }
        guard let session, session.program == .grokBuild else { return }
        let facts = await parts.lastGrokFacts(session.sessionID)
        guard !isStopped, !Task.isCancelled else { return }
        model.setFacts(facts)
    }

    /// The newest session and the ones before it, the oldest first. A session
    /// with no file is left out.
    @concurrent
    private nonisolated static func lastSessions(_ rows: [ChatIndexSession]) async
        -> [ChatIndexSession]
    {
        var next = rows.filter { $0.supersededBy == nil }.max { $0.lastSeenAt < $1.lastSeenAt }
        var seen: Set<String> = []
        var chain: [ChatIndexSession] = []
        while let row = next, chain.count < historyChainLimit, seen.insert(row.sessionID).inserted {
            if ChatFileStamp.read(URL(filePath: row.filePath)) != nil { chain.append(row) }
            next = rows.filter { $0.supersededBy == row.sessionID }
                .max { $0.lastSeenAt < $1.lastSeenAt }
        }
        return chain.reversed()
    }

    // MARK: The index

    private func loadIndex() async {
        let load = indexLoad ?? Task { await readIndex() }
        indexLoad = load
        await load.value
    }

    private func readIndex() async {
        defer { hasLoadedIndex = true }
        guard let store = parts.store else { return }
        let saved = try? await store.sessions(boardID: board.rawValue, cardID: card.rawValue)
        for row in saved ?? [] { rows[row.sessionID] = row }
        if let mark = try? await store.readMark(boardID: board.rawValue, cardID: card.rawValue) {
            model.restore(.init(sessionID: mark.sessionID, line: mark.lastReadOrdinal))
        }
    }

    /// One save at a time, and at most one for each interval.
    private func scheduleSave() {
        guard parts.store != nil, hasLoadedIndex, save == nil else { return }
        save = Task {
            while !changedRows.isEmpty || hasMarkChanged {
                await saveChanges()
                try? await Task.sleep(for: parts.saveInterval)
            }
            save = nil
        }
    }

    private func saveChanges() async {
        guard let store = parts.store else { return }
        let changed = changedRows
        changedRows = []
        for id in changed {
            guard let path = rows[id]?.filePath else { continue }
            let stamp = await Self.stamp(URL(filePath: path))
            guard var row = rows[id] else { continue }
            if let stamp {
                row.fileSize = stamp.size
                row.modifiedAt = stamp.modifiedAt
            }
            row.lastSeenAt = parts.now()
            rows[id] = row
            try? await store.save(row)
        }
        guard hasMarkChanged else { return }
        hasMarkChanged = false
        guard let point = model.readPoint else { return }
        try? await store.save(
            ChatIndexReadMark(
                boardID: board.rawValue, cardID: card.rawValue, sessionID: point.sessionID,
                lastReadOrdinal: point.line, unreadCount: model.unreadCount))
    }

    @concurrent
    private nonisolated static func stamp(_ url: URL) async -> ChatFileStamp? {
        ChatFileStamp.read(url)
    }
}
