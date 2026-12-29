import Foundation
import Observation
import RafuCore

/// Remembers the last conversation of each agent node, so that an explicit
/// Start can continue it. It works with the chat closed. The rows are in the
/// app data of this Mac (`agent_resume`) and never in the board file: a session
/// id, a folder and an account id. No message text. Nothing here starts a
/// process, and no id goes to a log.
@Observable
@MainActor
final class CanvasAgentResumes {
    static let shared = CanvasAgentResumes()

    /// Tests set this for one task tree instead of the shared instance.
    @TaskLocal static var override: CanvasAgentResumes?

    static var current: CanvasAgentResumes { override ?? shared }

    nonisolated struct Key: Hashable, Sendable {
        let board: CanvasID
        let card: CanvasCardID
        let program: ChatProgram
    }

    /// The parts that a test replaces.
    struct Parts {
        /// The session that a terminal shows now, when its file is there.
        var liveSessionID: @MainActor (ChatTerminalSignal, AgentHistoryLocations) async -> String? =
            { await CanvasAgentResumes.liveSessionID($0, locations: $1) }
        var hasFile: @MainActor (ChatProgram, String, AgentHistoryLocations) async -> Bool = {
            program, id, locations in
            let lookup = await ChatSessionFinder(locations: locations).file(program, sessionID: id)
            if case .found = lookup { return true }
            return false
        }
        var file: @MainActor (ChatProgram, String, AgentHistoryLocations) async -> URL? = {
            let lookup = await ChatSessionFinder(locations: $2).file($0, sessionID: $1)
            if case .found(let session) = lookup { return session.fileURL }
            return nil
        }
        /// When a program last wrote in the file of a session.
        var lastWrite: @MainActor (URL) async -> Date? = {
            await CanvasAgentResumes.modificationDate(of: $0)
        }
        /// The size of the file of a session. Grok Build writes an empty file at
        /// its start, before the first message.
        var size: @MainActor (URL) async -> Int64? = { await CanvasAgentResumes.size(of: $0) }
        /// The conversation that a Claude Code session leads to, by its file and
        /// its id. Nil when the file does not tell it.
        var claudeConversation:
            @MainActor (URL, String) async -> ClaudeStoppedSession.Conversation? = {
                await ClaudeStoppedSession.conversation(file: $0, sessionID: $1)
            }
        /// The folder that the program itself recorded for a session.
        var recordedFolder: @MainActor (ChatIndexSession, AgentHistoryLocations) async -> String? =
            {
                await AgentHistoryFolderProbe.folder(
                    $0.program, sessionID: $0.sessionID, fileURL: URL(filePath: $0.filePath),
                    locations: $1)
            }
        /// The terminals of every window.
        var terminals: @MainActor () -> [ChatTerminalSignal] = {
            WorkspaceWindowRegistry.shared.sessionSnapshots()
                .flatMap { $0.session.terminal.sessions }.map { ChatTerminalSignal($0) }
        }
        var folder: @MainActor (Int32) -> String? = {
            DarwinTerminalProcessInspector().currentDirectory(processID: $0)
        }
        /// The rich views of the chats of a board.
        var removeViews: @MainActor (CanvasID) async -> Void = {
            // The folder that stays goes with the limits of the store.
            try? await ChatRichViews.shared.remove(board: $0.rawValue)
        }
        var locations: AgentHistoryLocations = .resolve()
        var now: @MainActor () -> Date = { Date() }
    }

    /// One agent node whose terminal runs.
    private struct Watch: Equatable {
        let place: CanvasAgentProfilePlace
        let signal: ChatTerminalSignal
        let account: String
    }

    private struct Look {
        let boards: Set<CanvasID>
        let watches: [Watch]
    }

    private var pointers: [Key: ChatResumePointer] = [:]
    /// For a node with no pointer: the newest session of the chat index. Nil:
    /// Rafu looked and cannot continue one. In memory only: when the program
    /// runs, the recorder writes the real pointer.
    private var derived: [Key: ChatResumePointer?] = [:]
    /// The user started a new conversation, so an older one does not come back.
    private var forgotten: Set<Key> = []
    /// When the agent of a stopped node last did something. In memory only.
    private var activity: [Key: Date] = [:]
    @ObservationIgnored private var derivations: [Key: Task<ChatResumePointer?, Never>] = [:]
    /// One check of each saved pointer for each time that its board loads.
    @ObservationIgnored private var repairs: [Key: Task<Void, Never>] = [:]
    @ObservationIgnored private var store: (any ChatResumeStore)?
    @ObservationIgnored private var index: (any ChatIndexStore)?
    @ObservationIgnored private let parts: Parts
    @ObservationIgnored private var loads: [CanvasID: Task<Void, Never>] = [:]
    @ObservationIgnored private var observation: LiveActivityObservation<Look>?
    /// The last state of each terminal, and the terminals that a task reads now.
    @ObservationIgnored private var seen: [UUID: Watch] = [:]
    @ObservationIgnored private var reading: Set<UUID> = []
    /// Conversations that a start continues now. The program does not show its
    /// id yet, so no terminal can tell that it is in use.
    @ObservationIgnored private var claims: Set<String> = []

    /// With no store it knows nothing, and each Start is a new conversation.
    init(
        store: (any ChatResumeStore)? = nil, index: (any ChatIndexStore)? = nil,
        parts: Parts = Parts()
    ) {
        self.store = store
        self.index = index
        self.parts = parts
    }

    /// Called one time, at the app start. It opens no file until a board opens.
    func start(store: any ChatResumeStore, index: any ChatIndexStore) {
        guard observation == nil else { return }
        self.store = store
        self.index = index
        let observation = LiveActivityObservation(
            read: { [weak self] in self?.look() ?? Look(boards: [], watches: []) },
            apply: { [weak self] in self?.apply($0) })
        self.observation = observation
        observation.start()
    }

    // MARK: What a start asks

    func pointer(board: CanvasID, card: CanvasCardID, program: ChatProgram?) -> ChatResumePointer? {
        guard let program else { return nil }
        let key = Key(board: board, card: card, program: program)
        if let pointer = pointers[key] { return pointer }
        return forgotten.contains(key) ? nil : derived[key] ?? nil
    }

    /// The program that ran last in a node.
    func lastProgram(board: CanvasID, card: CanvasCardID) -> ChatProgram? {
        ChatProgram.allCases
            .compactMap { pointers[Key(board: board, card: card, program: $0)] }
            .max { $0.savedAt < $1.savedAt }?.program
    }

    /// What a stopped card says about its last conversation.
    enum LastActivity: Equatable {
        /// Rafu did not look yet.
        case unknown
        case noConversation
        case date(Date)
    }

    func lastActivity(board: CanvasID, card: CanvasCardID, program: ChatProgram) -> LastActivity {
        let key = Key(board: board, card: card, program: program)
        if let date = activity[key] { return .date(date) }
        guard pointer(board: board, card: card, program: program) == nil else { return .unknown }
        return loaded.contains(board) && !needsLook(key) ? .noConversation : .unknown
    }

    /// Reads the date one time for each stop of the agent. `savedAt` of a
    /// pointer is the time when Rafu first saw the conversation, thus only the
    /// value when its file is gone.
    func prepareLastActivity(board: CanvasID, card: CanvasCardID, program: ChatProgram) async {
        await prepare(board: board, card: card, program: program)
        let key = Key(board: board, card: card, program: program)
        guard activity[key] == nil,
            let pointer = pointer(board: board, card: card, program: program)
        else { return }
        let file = await parts.file(
            program, pointer.sessionID, locations(program, account: pointer.account))
        var date: Date?
        if let file { date = await parts.lastWrite(file) }
        guard self.pointer(board: board, card: card, program: program) == pointer else { return }
        activity[key] = max(date ?? pointer.savedAt, pointer.savedAt)
    }

    @concurrent
    private nonisolated static func modificationDate(of file: URL) async -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    @concurrent
    private nonisolated static func size(of file: URL) async -> Int64? {
        ChatFileStamp.read(file)?.size
    }

    /// False when a Start is surely a new conversation.
    func mayResume(board: CanvasID, card: CanvasCardID, program: ChatProgram?) -> Bool {
        guard store != nil, let program else { return false }
        // The rows of a board that just opened can still be on their way.
        load(board)
        return pointer(board: board, card: card, program: program) != nil
            || !loaded.contains(board)
            || needsLook(Key(board: board, card: card, program: program))
    }

    /// Looks one time in the chat index when a node has no pointer.
    func prepare(board: CanvasID, card: CanvasCardID, program: ChatProgram) async {
        let key = Key(board: board, card: card, program: program)
        await waitForRows(of: board)
        if pointers[key] != nil {
            let repair = repairs[key] ?? Task { await self.repair(key) }
            repairs[key] = repair
            await repair.value
        }
        guard needsLook(key) else { return }
        let look = derivations[key] ?? Task { await derive(key) }
        derivations[key] = look
        let pointer = await look.value
        // The board can be gone.
        guard derivations[key] != nil else { return }
        derived.updateValue(pointer, forKey: key)
    }

    private func needsLook(_ key: Key) -> Bool {
        index != nil && pointers[key] == nil && !forgotten.contains(key)
            && !derived.keys.contains(key)
    }

    /// What a session file leads to. Claude Code writes lines in a session with
    /// no message, so its file is never empty. The others have a message in each
    /// file that is not empty.
    private func conversation(_ program: ChatProgram, file: URL, id: String) async
        -> ClaudeStoppedSession.Conversation
    {
        if program == .claudeCode, let known = await parts.claudeConversation(file, id) {
            return known
        }
        return await parts.size(file) == 0 ? .empty : .own
    }

    /// A saved pointer to a conversation with no message (Rafu before this check
    /// saved one) gives its place to the last conversation that has messages. A
    /// pointer to a session that only showed a background conversation gives its
    /// place to that conversation.
    private func repair(_ key: Key) async {
        guard let store, let pointer = pointers[key],
            let file = await parts.file(
                key.program, pointer.sessionID, locations(key.program, account: pointer.account))
        else { return }
        let conversation = await conversation(key.program, file: file, id: pointer.sessionID)
        guard pointers[key] == pointer else { return }
        switch conversation {
        case .own: return
        case .empty: break
        case .other(let shown):
            let new = ChatResumePointer(
                boardID: pointer.boardID, cardID: pointer.cardID, program: pointer.program,
                sessionID: shown.sessionID, folder: pointer.folder, account: pointer.account,
                savedAt: pointer.savedAt)
            pointers[key] = new
            activity[key] = nil
            try? await store.save(new)
            return
        }
        let older = await derive(key, without: pointer.sessionID)
        guard pointers[key] == pointer else { return }
        pointers[key] = older
        activity[key] = nil
        if let older {
            try? await store.save(older)
        } else {
            derived.updateValue(nil, forKey: key)
            try? await store.removeResumePointer(
                boardID: pointer.boardID, cardID: pointer.cardID, program: pointer.program)
        }
    }

    /// Only from recorded data: the folder from the program, and the account
    /// from the place of the session file. Else nil. A conversation with no
    /// message, or one that another card of this board has, does not count.
    private func derive(_ key: Key, without skipped: String? = nil) async -> ChatResumePointer? {
        let all = try? await index?.sessions(
            boardID: key.board.rawValue, cardID: key.card.rawValue)
        let rows = (all ?? []).filter { $0.program == key.program }
        var withMessages: Set<String> = []
        for row in rows {
            let file = URL(filePath: row.filePath)
            guard await parts.size(file) ?? 0 > 0,
                await conversation(key.program, file: file, id: row.sessionID) == .own
            else { continue }
            withMessages.insert(row.sessionID)
        }
        let taken = Set(
            pointers.filter { $0.key.board == key.board && $0.key.card != key.card }
                .filter { $0.key.program == key.program }.map { $0.value.sessionID.lowercased() })
        guard
            let row = rows.filter({
                withMessages.contains($0.sessionID) && $0.sessionID != skipped
                    && !taken.contains($0.sessionID.lowercased())
                    && !Self.isReplaced($0, in: rows, withMessages: withMessages)
            }).max(by: { $0.lastSeenAt < $1.lastSeenAt }),
            let account = account(ofFile: row.filePath, program: key.program),
            let folder = await parts.recordedFolder(row, parts.locations)
        else { return nil }
        return ChatResumePointer(
            boardID: key.board.rawValue, cardID: key.card.rawValue, program: key.program,
            sessionID: row.sessionID, folder: folder, account: account, savedAt: row.lastSeenAt)
    }

    /// A newer session took the place of this one, and it has messages.
    private static func isReplaced(
        _ row: ChatIndexSession, in rows: [ChatIndexSession], withMessages: Set<String>
    ) -> Bool {
        var next = row.supersededBy
        var seen: Set<String> = [row.sessionID]
        while let id = next, seen.insert(id).inserted {
            // The newer session has no row, so Rafu does not know if it is empty.
            guard !withMessages.contains(id), let newer = rows.first(where: { $0.sessionID == id })
            else { return true }
            next = newer.supersededBy
        }
        return false
    }

    /// The plan for a Start. A `.resume` holds a claim until `release`.
    /// - Parameters:
    ///   - folderIsUsable: The path is a folder of this workspace now.
    ///   - startFolder: Where the shell starts for this pointer.
    func plan(
        at place: CanvasAgentProfilePlace, program: ChatProgram,
        request: CanvasAgentConfigureRequest = .init(),
        folderIsUsable: @MainActor (String) -> Bool,
        startFolder: @MainActor (ChatResumePointer) -> String?
    ) async -> CanvasAgentResumePlan {
        await prepare(board: place.board, card: place.card, program: program)
        guard let pointer = pointer(board: place.board, card: place.card, program: program) else {
            return .newConversation
        }
        let locations = locations(program, account: pointer.account)
        let isOpen = await isOpen(pointer)
        let hasFile = await parts.hasFile(program, pointer.sessionID, locations)
        var request = request
        if program == .codex, hasFile, request.speed == nil {
            request.speed = await CanvasAgentConfigureRunner.keptSpeed(
                in: parts.file(program, pointer.sessionID, locations), model: request.model)
        }
        // The rest has no wait, so two starts never get the same conversation.
        let claim = claim(pointer)
        let plan = CanvasAgentResumePlan.make(
            .init(
                pointer: pointer, account: account(at: place, program: program),
                folderIsUsable: folderIsUsable(pointer.folder), startFolder: startFolder(pointer),
                isOpenElsewhere: isOpen || claims.contains(claim), hasFile: hasFile,
                request: request))
        if case .resume = plan { claims.insert(claim) }
        return plan
    }

    /// The file of a Codex conversation that runs in a node.
    func codexFile(of id: String, at place: CanvasAgentProfilePlace) async -> URL? {
        let account = accountInUse(at: place, program: .codex)
        return await parts.file(.codex, id, locations(.codex, account: account))
    }

    func release(_ pointer: ChatResumePointer) { claims.remove(claim(pointer)) }

    /// The user started a new conversation in this node.
    func forget(board: CanvasID, card: CanvasCardID, program: ChatProgram?) {
        guard let store, let program else { return }
        let key = Key(board: board, card: card, program: program)
        pointers[key] = nil
        activity[key] = nil
        forgotten.insert(key)
        let now = parts.now()
        let keepsMark = index != nil
        Task {
            guard keepsMark else {
                try? await store.removeResumePointer(
                    boardID: board.rawValue, cardID: card.rawValue, program: program)
                return
            }
            // The chat index still has the old session, also after Rafu restarts.
            try? await store.save(
                .forgotten(
                    boardID: board.rawValue, cardID: card.rawValue, program: program, savedAt: now))
        }
    }

    /// The user deleted this board.
    func removeBoard(_ board: CanvasID) async {
        dropMemory(of: board)
        try? await store?.removeBoard(board.rawValue)
        await parts.removeViews(board)
    }

    private func dropMemory(of board: CanvasID) {
        pointers = pointers.filter { $0.key.board != board }
        activity = activity.filter { $0.key.board != board }
        derived = derived.filter { $0.key.board != board }
        derivations = derivations.filter { $0.key.board != board }
        repairs = repairs.filter { $0.key.board != board }
        forgotten = forgotten.filter { $0.board != board }
    }

    func waitForRows(of board: CanvasID) async {
        load(board)
        await loads[board]?.value
    }

    // MARK: Steps

    private var loaded: Set<CanvasID> = []

    private func claim(_ pointer: ChatResumePointer) -> String {
        "\(pointer.program.rawValue) \(pointer.sessionID)"
    }

    /// A read that fails leaves the board with no pointer: the next Start is a
    /// new conversation, and the agents still start.
    private func load(_ board: CanvasID) {
        guard let store, loads[board] == nil else { return }
        loads[board] = Task { [weak self] in
            let rows = (try? await store.resumePointers(boardID: board.rawValue)) ?? []
            guard let self else { return }
            for row in rows {
                let key = Key(
                    board: board, card: CanvasCardID(rawValue: row.cardID), program: row.program)
                // What happened in this run of Rafu is newer than the row.
                guard pointers[key] == nil, !forgotten.contains(key) else { continue }
                if row.isForgotten { forgotten.insert(key) } else { pointers[key] = row }
            }
            loaded.insert(board)
        }
    }

    private func look() -> Look {
        var boards: Set<CanvasID> = []
        var watches: [Watch] = []
        for snapshot in WorkspaceWindowRegistry.shared.sessionSnapshots() {
            for board in snapshot.session.canvas.boards.values {
                boards.insert(board.id)
                for card in board.cards {
                    guard case .terminal(let groupID) = card.content,
                        let id = snapshot.session.terminal.terminalGroup(groupID)?.panes.first?
                            .sessionID,
                        let controller = snapshot.session.terminal.terminalController(sessionID: id)
                    else { continue }
                    let signal = ChatTerminalSignal(controller)
                    guard signal.shellProcessID != nil, let program = signal.program else {
                        continue
                    }
                    let place = CanvasAgentProfilePlace(
                        board: board, card: card.id, session: snapshot.session)
                    watches.append(
                        Watch(
                            place: place, signal: signal,
                            account: accountInUse(at: place, program: program)))
                }
            }
        }
        return Look(boards: boards, watches: watches)
    }

    private func apply(_ look: Look) {
        for board in look.boards { load(board) }
        // A board that opens again reads its rows again.
        for board in loads.keys where !look.boards.contains(board) {
            loads[board] = nil
            loaded.remove(board)
            dropMemory(of: board)
        }
        let terminals = Set(look.watches.map(\.signal.controllerID))
        seen = seen.filter { terminals.contains($0.key) }
        for watch in look.watches where seen[watch.signal.controllerID] != watch {
            seen[watch.signal.controllerID] = watch
            // It works again, so the date is not the last one.
            if let program = watch.signal.program {
                let key = Key(board: watch.place.board, card: watch.place.card, program: program)
                if activity[key] != nil { activity[key] = nil }
            }
            read(watch.signal.controllerID)
        }
    }

    /// One task for each terminal. It reads again when the terminal changed
    /// during its work, so the newest id always wins.
    private func read(_ terminal: UUID) {
        guard reading.insert(terminal).inserted else { return }
        Task { [weak self] in
            var done: Watch?
            while let self, let watch = seen[terminal], watch != done {
                await record(watch.signal, at: watch.place, account: watch.account)
                done = watch
            }
            self?.reading.remove(terminal)
        }
    }

    /// Saves the conversation that a terminal shows. A session with no message is
    /// not saved, so the conversation before it stays the last one. The first
    /// message changes the state of the terminal, and then Rafu looks again. A
    /// session that only opened another conversation gives that one.
    func record(
        _ signal: ChatTerminalSignal, at place: CanvasAgentProfilePlace, account: String
    ) async {
        guard let store, let program = signal.program, let shell = signal.shellProcessID else {
            return
        }
        let places = locations(program, account: account)
        guard var id = await parts.liveSessionID(signal, places),
            AgentHistoryResumeCommand.arguments(
                for: AgentHistorySessionKey(provider: program.historyProvider, sessionID: id))
                != nil,
            let folder = parts.folder(shell)
        else { return }
        if let file = await parts.file(program, id, places) {
            switch await conversation(program, file: file, id: id) {
            case .own: break
            case .empty: return
            case .other(let shown): id = shown.sessionID
            }
        }
        let pointer = ChatResumePointer(
            boardID: place.board.rawValue, cardID: place.card.rawValue, program: program,
            sessionID: id, folder: folder, account: account, savedAt: parts.now())
        let key = Key(board: place.board, card: place.card, program: program)
        if let old = pointers[key], old.names(pointer),
            lastProgram(board: place.board, card: place.card) == program
        {
            return
        }
        pointers[key] = pointer
        forgotten.remove(key)
        try? await store.save(pointer)
    }

    /// Right before Rafu stops the terminal of a node: an agent that started a
    /// moment ago can have a conversation that no look has seen.
    func rememberNow(_ card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession)
        async
    {
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        guard let signal = signal(of: card, session: session), let program = signal.program else {
            return
        }
        await record(signal, at: place, account: accountInUse(at: place, program: program))
    }

    private func signal(of card: CanvasCard, session: WorkspaceSession) -> ChatTerminalSignal? {
        guard case .terminal(let groupID) = card.content,
            let id = session.terminal.terminalGroup(groupID)?.panes.first?.sessionID,
            let controller = session.terminal.terminalController(sessionID: id)
        else { return nil }
        let signal = ChatTerminalSignal(controller)
        return signal.shellProcessID == nil ? nil : signal
    }

    enum SessionLookup: Equatable {
        case found(ChatSessionRef)
        /// The agent runs, and Rafu does not know its conversation. An older one
        /// is not the answer.
        case unknown
        case none
    }

    /// The session file of the agent in a node: the one it shows now, else the
    /// last one of a stopped agent.
    func sessionFile(of card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession)
        async -> SessionLookup
    {
        let place = CanvasAgentProfilePlace(board: board, card: card.id, session: session)
        if let signal = signal(of: card, session: session), let program = signal.program {
            let locations = locations(program, account: accountInUse(at: place, program: program))
            guard let id = await parts.liveSessionID(signal, locations),
                let file = await parts.file(program, id, locations)
            else { return .unknown }
            return .found(ChatSessionRef(program: program, sessionID: id, fileURL: file))
        }
        await waitForRows(of: board.id)
        guard
            let program = lastProgram(board: board.id, card: card.id)
                ?? card.startedBy?.cli.flatMap({ AgentHookProvider(cli: $0).map(ChatProgram.init) })
        else { return .none }
        await prepare(board: board.id, card: card.id, program: program)
        guard let pointer = pointer(board: board.id, card: card.id, program: program),
            let file = await parts.file(
                program, pointer.sessionID, locations(program, account: pointer.account))
        else { return .none }
        return .found(
            ChatSessionRef(program: program, sessionID: pointer.sessionID, fileURL: file))
    }

    /// Any terminal of the app shows this conversation now.
    private func isOpen(_ pointer: ChatResumePointer) async -> Bool {
        let locations = locations(pointer.program, account: pointer.account)
        for signal in parts.terminals() where signal.program == pointer.program {
            if signal.knownSessionID?.lowercased() == pointer.sessionID.lowercased() { return true }
            if await parts.liveSessionID(signal, locations) == pointer.sessionID { return true }
        }
        return false
    }

    private static func liveSessionID(
        _ signal: ChatTerminalSignal, locations: AgentHistoryLocations
    ) async -> String? {
        guard let program = signal.program, let shell = signal.shellProcessID else { return nil }
        var processes: [Int32] = []
        switch program {
        case .claudeCode, .codex: guard signal.knownSessionID != nil else { return nil }
        case .antigravity, .grokBuild:
            processes = await ChatAgentProcesses.find(shellProcessID: shell, program: program)
        }
        let lookup = await ChatSessionFinder(locations: locations).find(
            program, agentProcessIDs: processes, sessionID: signal.knownSessionID)
        if case .found(let session) = lookup { return session.sessionID }
        return nil
    }

    // MARK: Accounts

    /// The account of the agent that runs: what its launcher got, else the
    /// node's own selection.
    func accountInUse(at place: CanvasAgentProfilePlace, program: ChatProgram) -> String {
        guard let kind = AgentsPanelModel.profileKind(for: program.hookProvider.cli),
            let used = CanvasAgentProfiles.current.profileInUse(at: place, kind: kind)
        else { return account(at: place, program: program) }
        return used?.uuidString ?? ChatResumePointer.defaultAccount
    }

    /// The account that the next start in this node gets.
    private func account(at place: CanvasAgentProfilePlace, program: ChatProgram) -> String {
        guard let kind = AgentsPanelModel.profileKind(for: program.hookProvider.cli) else {
            return ChatResumePointer.defaultAccount
        }
        switch CanvasAgentProfiles.current.account(at: place, kind: kind) {
        case .default: return ChatResumePointer.defaultAccount
        case .profile(let id): return id.uuidString
        // Its folder is gone, so no conversation of it can continue.
        case .missing: return "missing"
        }
    }

    /// The account whose folder has this session file. Nil when it is in none,
    /// as after the user removed a profile.
    private func account(ofFile path: String, program: ChatProgram) -> String? {
        func isInside(_ folder: URL) -> Bool {
            let file = URL(filePath: path).resolvingSymlinksInPath().pathComponents
            return file.starts(with: folder.resolvingSymlinksInPath().pathComponents)
        }
        // The others have no profiles.
        guard let kind = AgentsPanelModel.profileKind(for: program.hookProvider.cli) else {
            return ChatResumePointer.defaultAccount
        }
        let profile = CanvasAgentProfiles.current.profiles.first {
            $0.kind == kind
                && isInside(URL(filePath: $0.configDirectory, directoryHint: .isDirectory))
        }
        if let profile { return profile.id.uuidString }
        let base =
            kind == .claude
            ? parts.locations.claudeProjectsDirectory : parts.locations.codexHomeDirectory
        return isInside(base) ? ChatResumePointer.defaultAccount : nil
    }

    /// Where the programs of an account keep their sessions.
    func locations(_ program: ChatProgram, account: String) -> AgentHistoryLocations {
        let base = parts.locations
        guard let id = UUID(uuidString: account),
            let folder = CanvasAgentProfiles.current.profile(id: id)?.configDirectory
        else { return base }
        let home = URL(filePath: folder, directoryHint: .isDirectory)
        return AgentHistoryLocations(
            claudeProjectsDirectory: program == .claudeCode
                ? home.appending(path: "projects", directoryHint: .isDirectory)
                : base.claudeProjectsDirectory,
            codexHomeDirectory: program == .codex ? home : base.codexHomeDirectory,
            antigravityDirectory: base.antigravityDirectory, grokDirectory: base.grokDirectory)
    }
}
