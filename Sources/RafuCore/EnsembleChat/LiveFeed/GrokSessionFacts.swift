import Foundation

/// The model, the effort and the tokens of one Grok Build session. The transcript
/// has none of them.
///
/// Checked on 2026-12-23 with `grok` 2.0.25, in `<grok home>/agent-host/sessions/<id>/`:
/// - `grok-session-model`: the id of the model, or `default`.
/// - `grok-session-effort`: the model, then the effort on line two. Line two is
///   empty when the user chose none.
/// - `usage.json`: `{"sessionId","turns":[{"inputTokens","cachedReadTokens",
///   "outputTokens","totalTokens"}]}`. The cached input is a part of the input.
///   `session.primaryModelId` keeps the first model, so it is not used.
///
/// Rafu reads these files and never writes them.
public struct GrokSessionFacts: Equatable, Sendable {
    /// Nil when the user did not choose a model: `default` names none.
    public let settings: ChatAgentSettings?
    /// The last turn. Nil when the session has none.
    public let usage: ChatUsage?

    public init(settings: ChatAgentSettings?, usage: ChatUsage?) {
        self.settings = settings
        self.usage = usage
    }

    static let maximumUsageBytes = 256 << 10
    static let maximumTextBytes = 256

    static func folder(_ sessionID: String, in sessions: URL) -> URL? {
        guard AgentHistoryResumeCommand.isSafeSessionID(sessionID),
            // The rule above permits "..".
            AntigravityHistoryParser.isUsableID(sessionID)
        else { return nil }
        return sessions.appending(path: sessionID, directoryHint: .isDirectory)
    }

    /// Nil unless the folder is there and its `usage.json` names the same session.
    static func read(sessionID: String, in sessions: URL) -> GrokSessionFacts? {
        guard let folder = folder(sessionID, in: sessions),
            let values = try? folder.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ]),
            values.isDirectory == true, values.isSymbolicLink != true,
            let data = data("usage.json", in: folder, limit: maximumUsageBytes),
            let entry = AgentHistoryJSON.object(data),
            AgentHistoryJSON.string(entry["sessionId"]) == sessionID
        else { return nil }
        return GrokSessionFacts(
            settings: settings(in: folder), usage: usage(AgentHistoryJSON.array(entry["turns"])))
    }

    private static func settings(in folder: URL) -> ChatAgentSettings? {
        guard let model = lines("grok-session-model", in: folder).first, !model.isEmpty,
            model != "default"
        else { return nil }
        let effort = lines("grok-session-effort", in: folder)
        // An effort for another model is an old one.
        return ChatAgentSettings(
            program: .grokBuild, model: model as Any,
            effort: effort.count > 1 && effort[0] == model ? effort[1] : nil)
    }

    private static func usage(_ turns: [Any]?) -> ChatUsage? {
        guard let turn = AgentHistoryJSON.dictionary(turns?.last),
            let tokens = AgentHistoryJSON.int(turn["totalTokens"]), tokens > 0
        else { return nil }
        let cached = AgentHistoryJSON.int(turn["cachedReadTokens"])
        return ChatUsage(
            tokens: tokens,
            input: ChatUsage.newInput(AgentHistoryJSON.int(turn["inputTokens"]), cached: cached),
            cacheRead: cached, output: AgentHistoryJSON.int(turn["outputTokens"]),
            scope: .lastTurn)
    }

    private static func lines(_ name: String, in folder: URL) -> [String] {
        guard let data = data(name, in: folder, limit: maximumTextBytes),
            let text = String(data: data, encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// A regular file of at most `limit` bytes.
    private static func data(_ name: String, in folder: URL, limit: Int) -> Data? {
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        guard let stamp = ChatFileStamp.read(url), stamp.size <= limit,
            let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit else {
            return nil
        }
        return data
    }

    /// The facts now. It watches nothing.
    @concurrent
    public static func current(sessionID: String, locations: AgentHistoryLocations) async
        -> GrokSessionFacts?
    {
        locations.grokSessionsDirectory.flatMap { read(sessionID: sessionID, in: $0) }
    }

    /// The facts now and after each change. Nil: Rafu cannot tell them. The
    /// stream ends when there is no folder to watch.
    public static func updates(sessionID: String, locations: AgentHistoryLocations)
        -> AsyncStream<GrokSessionFacts?>
    {
        guard let sessions = locations.grokSessionsDirectory,
            let folder = folder(sessionID, in: sessions)
        else { return AsyncStream { $0.finish() } }
        let feed = GrokFactsFeed(sessionID: sessionID, sessions: sessions, folder: folder)
        return AsyncStream { await feed.next() }
    }
}

/// The state of one stream of facts.
private actor GrokFactsFeed {
    private let sessionID: String
    private let sessions: URL
    private let folder: URL
    private let signals: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private var watches: [ChatFileWatch] = []
    private var last: GrokSessionFacts??

    init(sessionID: String, sessions: URL, folder: URL) {
        self.sessionID = sessionID
        self.sessions = sessions
        self.folder = folder
        (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func next() async -> GrokSessionFacts?? {
        while !Task.isCancelled {
            // The watches start before the read, so no change is lost. A file can
            // be replaced or written in place, so the folder alone is not enough.
            watch()
            guard !watches.isEmpty else { return .none }
            let facts = GrokSessionFacts.read(sessionID: sessionID, in: sessions)
            if last != .some(facts) {
                last = .some(facts)
                return .some(facts)
            }
            for await _ in signals { break }
        }
        return .none
    }

    private func watch() {
        let files = ["usage.json", "grok-session-model", "grok-session-effort"]
            .map { folder.appending(path: $0, directoryHint: .notDirectory) }
        watches = ([folder] + files).compactMap(watch)
        // The program did not make the folder yet.
        if watches.isEmpty { watches = [sessions].compactMap(watch) }
    }

    private func watch(_ url: URL) -> ChatFileWatch? {
        let descriptor = open(
            url.path(percentEncoded: false), O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        return descriptor < 0 ? nil : ChatFileWatch(descriptor: descriptor, signal: signal)
    }
}
