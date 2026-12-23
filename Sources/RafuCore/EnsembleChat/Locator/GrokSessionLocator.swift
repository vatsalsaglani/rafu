import Foundation

/// The session that a `grok` process holds, from `<grok home>/active_sessions.json`.
///
/// Seen with grok 2.0.21: a list of objects with `pid`, `session_id` and
/// `opened_at`. After `/clear` one pid has two entries, and the newest is
/// current. The form of `opened_at` was not recorded, so an ISO 8601 text and a
/// number are both read, only to put the entries in order. With several entries
/// and a time that Rafu cannot read, the session is not known.
public struct GrokSessionLocator: ChatSessionLocator {
    /// The most bytes that Rafu reads of the list.
    static let maximumBytes = 1 << 20

    private let files: ChatSessionFiles

    public init(locations: AgentHistoryLocations) {
        files = ChatSessionFiles(locations: locations)
    }

    @concurrent
    public func currentSession(agentProcessID: Int32) async -> ChatSessionRef? {
        guard case .found(let session) = lookup(agentProcessID: agentProcessID) else { return nil }
        return session
    }

    func lookup(agentProcessID: Int32) -> ChatSessionLookup {
        guard let home = files.locations.grokDirectory?.deletingLastPathComponent() else {
            return .unknown
        }
        let list = home.appending(path: "active_sessions.json", directoryHint: .notDirectory)
        guard let stamp = ChatFileStamp.read(list), stamp.size <= Self.maximumBytes,
            let data = try? Data(contentsOf: list),
            let sessionID = Self.sessionID(in: data, processID: agentProcessID)
        else { return .unknown }
        return files.lookup(.grokBuild, sessionID: sessionID)
    }

    static func sessionID(in data: Data, processID: Int32) -> String? {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return nil
        }
        let mine = entries.compactMap { $0 as? [String: Any] }
            .filter { ($0["pid"] as? Int) == Int(processID) }
            .compactMap { entry in
                (entry["session_id"] as? String).map {
                    (id: $0, openedAt: time(entry["opened_at"]))
                }
            }
        guard mine.count > 1 else { return mine.first?.id }
        let dated = mine.compactMap { entry in entry.openedAt.map { (id: entry.id, time: $0) } }
        guard dated.count == mine.count else { return nil }
        return dated.max { $0.time < $1.time }?.id
    }

    private static func time(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        guard let text = value as? String else { return nil }
        if let date = try? Date(text, strategy: .iso8601) { return date.timeIntervalSince1970 }
        // The parser takes a limited number of fraction digits, so read them here.
        guard let dot = text.firstIndex(of: ".") else { return nil }
        let digits = text[text.index(after: dot)...].prefix(while: \.isNumber)
        let whole = text[..<dot] + text[digits.endIndex...]
        guard let fraction = Double("0.\(digits)"),
            let date = try? Date(String(whole), strategy: .iso8601)
        else { return nil }
        return date.timeIntervalSince1970 + fraction
    }
}
