import Foundation

/// Which conversation a terminal shows after `/resume` in Claude Code.
///
/// When the user picks a conversation that already runs in the background, the
/// terminal shows it, but its process is not below the terminal, so its hooks
/// name no terminal. The only link is one line in the file of the session that
/// the user started (one capture, Claude Code 2.1.358):
///
///     {"type":"system","subtype":"local_command",
///      "commandRun":{"command":"resume","args":""},"isSidechain":false,
///      "sessionId":"<start id>","content":"<local-command-stdout>Opening
///      \"<title>\", running in the background (<8 hex>)</local-command-stdout>"}
///
/// The 8 characters are the start of the id of the conversation. Every other
/// form means that the terminal shows its own session. The `continued-in` line
/// after it names a parked copy of the start session, and nobody follows it.
public enum ClaudeShownSession {
    public enum State: Equatable, Sendable {
        /// The terminal shows the session that started in it.
        case own
        case background(ChatSessionRef)
    }

    /// Only the last lines decide, so an older part is not read.
    static let limits = ChatFileTail.Limits(firstReadBytes: 4 << 20)

    private static let opening = "<local-command-stdout>Opening \""
    private static let middle = "\", running in the background ("
    private static let ending = ")</local-command-stdout>"
    private static let shortIDLength = 8

    /// The first 8 characters of the conversation that this line opened. Nil
    /// for a line that is not exactly the known form.
    static func openedShortID(_ entry: [String: Any], startSessionID: String) -> String? {
        guard AgentHistoryJSON.string(entry["type"]) == "system",
            AgentHistoryJSON.string(entry["subtype"]) == "local_command",
            !AgentHistoryJSON.bool(entry["isSidechain"]),
            AgentHistoryJSON.string(entry["sessionId"]) == startSessionID,
            let command = AgentHistoryJSON.dictionary(entry["commandRun"]),
            AgentHistoryJSON.string(command["command"]) == "resume",
            let content = AgentHistoryJSON.string(entry["content"]),
            content.hasPrefix(opening), content.hasSuffix(ending)
        else { return nil }
        // From the end, because the title can have any text.
        let rest = content.dropFirst(opening.count).dropLast(ending.count)
        let shortID = rest.suffix(shortIDLength)
        guard shortID.count == shortIDLength,
            shortID.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }),
            rest.dropLast(shortIDLength).hasSuffix(middle)
        else { return nil }
        return String(shortID)
    }

    /// Lines that Claude Code writes by itself after it opened a conversation.
    /// Every other line, also an unknown one, ends the link.
    static func isNeutral(_ entry: [String: Any]) -> Bool {
        switch AgentHistoryJSON.string(entry["type"]) {
        case "data-flow-records", "cost-state", "continued-in": true
        case "attachment":
            AgentHistoryJSON.string(AgentHistoryJSON.dictionary(entry["attachment"])?["type"])
                == "session_cron_carry"
        default: false
        }
    }

    /// The conversation that the last lines opened, over the lines in order.
    struct Scan {
        let startSessionID: String
        private(set) var shortID: String?
        /// A part of the line with no character that JSON escapes.
        private static let marker = Data(middle.dropFirst().utf8)

        init(startSessionID: String) { self.startSessionID = startSessionID }

        mutating func read(_ line: Data) {
            // Nearly every line of a session is another one, and can be long.
            if shortID == nil, line.range(of: Self.marker) == nil { return }
            withAutoreleasePool {
                guard let entry = AgentHistoryJSON.object(line) else {
                    shortID = nil
                    return
                }
                if let opened = openedShortID(entry, startSessionID: startSessionID) {
                    shortID = opened
                } else if !isNeutral(entry) {
                    shortID = nil
                }
            }
        }
    }

    /// The one file in the folder of the start file whose id begins with
    /// `shortID`. Nil for none and for more than one.
    static func session(shortID: String, beside startFile: URL) -> ChatSessionRef? {
        let folder = startFile.deletingLastPathComponent()
        let names =
            (try? FileManager.default.contentsOfDirectory(
                atPath: folder.path(percentEncoded: false))) ?? []
        let ids = names.filter { $0.hasPrefix(shortID + "-") && $0.hasSuffix(".jsonl") }
            .map { String($0.dropLast(".jsonl".count)) }
            .filter { UUID(uuidString: $0) != nil }
        guard ids.count == 1, let id = ids.first else { return nil }
        let file = folder.appending(path: "\(id).jsonl", directoryHint: .notDirectory)
        guard file.lastPathComponent != startFile.lastPathComponent,
            ChatFileStamp.read(file) != nil
        else { return nil }
        return ChatSessionRef(program: .claudeCode, sessionID: id, fileURL: file)
    }

    /// The file of a session, by its id. Nil when it is not there yet.
    @concurrent
    public static func startFile(sessionID: String, projectsDirectories: [URL]) async -> URL? {
        for folder in projectsDirectories {
            let locations = AgentHistoryLocations(
                claudeProjectsDirectory: folder, codexHomeDirectory: folder)
            let lookup = ChatSessionFiles(locations: locations)
                .lookup(.claudeCode, sessionID: sessionID)
            if case .found(let session) = lookup { return session.fileURL }
        }
        return nil
    }

    /// The state from now on. It gives a state only when it changes, and starts
    /// at `.own`. At rest it costs one file watch.
    public static func states(startFile: URL, startSessionID: String) -> AsyncStream<State> {
        states(startFile: startFile, startSessionID: startSessionID, follows: true)
    }

    /// What the file says now. It watches nothing.
    @concurrent
    public static func state(startFile: URL, startSessionID: String) async -> State {
        var last = State.own
        for await state in states(
            startFile: startFile, startSessionID: startSessionID, follows: false)
        { last = state }
        return last
    }

    private static func states(
        startFile: URL, startSessionID: String, follows: Bool
    ) -> AsyncStream<State> {
        var limits = limits
        limits.follows = follows
        let feed = ClaudeShownSessionFeed(
            startFile: startFile, startSessionID: startSessionID, limits: limits)
        return AsyncStream { await feed.next() }
    }
}

private actor ClaudeShownSessionFeed {
    private let startFile: URL
    private let tail: ChatFileTail
    private var scan: ClaudeShownSession.Scan
    private var state = ClaudeShownSession.State.own

    init(startFile: URL, startSessionID: String, limits: ChatFileTail.Limits) {
        self.startFile = startFile
        tail = ChatFileTail(fileURL: startFile, startOffset: 0, limits: limits)
        scan = ClaudeShownSession.Scan(startSessionID: startSessionID)
    }

    func next() async -> ClaudeShownSession.State? {
        while let output = await tail.next() {
            switch output {
            case .reset, .failed:
                scan = ClaudeShownSession.Scan(startSessionID: scan.startSessionID)
            case .lines(let lines, let endOffset):
                for line in lines { scan.read(line.data) }
                // In the middle of a file an old line can look like the last one.
                if let size = ChatFileStamp.read(startFile)?.size, size > endOffset { continue }
            }
            let new = resolved()
            guard new != state else { continue }
            state = new
            return new
        }
        return nil
    }

    private func resolved() -> ClaudeShownSession.State {
        guard let shortID = scan.shortID else { return .own }
        if case .background(let session) = state, session.sessionID.hasPrefix(shortID) {
            return state
        }
        return ClaudeShownSession.session(shortID: shortID, beside: startFile)
            .map(ClaudeShownSession.State.background) ?? .own
    }
}
