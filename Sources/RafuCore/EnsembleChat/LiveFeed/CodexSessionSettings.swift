import Foundation

/// The newest settings that Codex wrote in a session file (checked on 2026-12-25
/// with 0.180.0): `{"type":"event_msg","payload":{"type":"thread_settings_applied",
/// "thread_settings":{"model","service_tier"}}}`.
public struct CodexSessionSettings: Equatable, Sendable {
    public let model: String?
    /// Nil when the line has none, or one that Rafu does not know.
    public let speed: CodexSpeed?

    static let eventName = "thread_settings_applied"
    private static let chunkBytes = 1 << 20
    /// Most turns write a line, so the newest one is near the end.
    private static let maximumBytes: Int64 = 64 << 20

    /// From the payload of an `event_msg` line. Nil for another event.
    init?(payload: [String: Any]) {
        guard AgentHistoryJSON.string(payload["type"]) == Self.eventName,
            let settings = AgentHistoryJSON.dictionary(payload["thread_settings"])
        else { return nil }
        model = AgentHistoryJSON.nonEmptyString(settings["model"])
        speed = AgentHistoryJSON.string(settings["service_tier"])
            .flatMap(CodexSpeed.init(recordedTier:))
    }

    /// The size of a file now, for `newest(in:after:)`.
    @concurrent
    public static func end(of file: URL) async -> Int64? { ChatFileStamp.read(file)?.size }

    /// The newest settings after the byte `start`. It reads from the end, with a
    /// limit, and gives no text of the conversation.
    @concurrent
    public static func newest(in file: URL, after start: Int64 = 0) async -> CodexSessionSettings? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let end = Int64(clamping: size)
        let floor = max(start, end - maximumBytes, 0)
        var position = end
        // The start of a line whose first bytes are in the chunk before.
        var rest = Data()
        while position > floor, !Task.isCancelled {
            let count = min(Int64(chunkBytes), position - floor)
            position -= count
            guard (try? handle.seek(toOffset: UInt64(position))) != nil,
                var chunk = try? handle.read(upToCount: Int(count)), !chunk.isEmpty
            else { return nil }
            chunk.append(rest)
            var lines = chunk[...]
            if position > floor {
                guard let newline = chunk.firstIndex(of: AgentHistoryFileReader.newline) else {
                    rest = chunk
                    continue
                }
                rest = Data(chunk[..<newline])
                lines = chunk[chunk.index(after: newline)...]
            }
            if let settings = newest(in: lines) { return settings }
        }
        return nil
    }

    private static func newest(in lines: Data) -> CodexSessionSettings? {
        let mark = Data(eventName.utf8)
        var lines = lines
        while let found = lines.range(of: mark, options: .backwards) {
            let newline = AgentHistoryFileReader.newline
            let start =
                lines[..<found.lowerBound].lastIndex(of: newline).map { $0 + 1 }
                ?? lines.startIndex
            let end = lines[found.upperBound...].firstIndex(of: newline) ?? lines.endIndex
            // A message can have the same word in its text.
            if let entry = AgentHistoryJSON.object(Data(lines[start..<end])),
                AgentHistoryJSON.string(entry["type"]) == "event_msg",
                let payload = AgentHistoryJSON.dictionary(entry["payload"]),
                let settings = CodexSessionSettings(payload: payload)
            {
                return settings
            }
            lines = lines[..<start]
        }
        return nil
    }
}
