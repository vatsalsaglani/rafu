import Foundation

/// One part of a request of the local engine. `VoiceResponsesRequest` encodes it.
public nonisolated enum VoiceTextItem: Equatable, Sendable {
    case user(String)
    case assistant(String)
    case call(callID: String, name: String, argumentsJSON: String)
    case output(callID: String, output: String)
}

/// The conversation that goes with each request: at most six earlier turns, in
/// memory only. `VoiceTextTurnMachine` owns it, and it goes when the session
/// closes.
public nonisolated struct VoiceTextHistory: Equatable, Sendable {
    public static let maximumTurns = 6
    /// The result of a tool in an earlier turn is cut to this many bytes.
    public static let maximumOldOutputBytes = 2_048
    /// OpenAI refuses a call with no output. After an interruption a tool can
    /// still run, so its call gets this until the result comes.
    static let stillRuns =
        #"{"message":"The action still runs. Do not start it again.","status":"running"}"#

    private(set) var turns: [[VoiceTextItem]] = []
    /// For the next request: the user talked over the last answer.
    private var interruption: String?

    public init() {}

    public mutating func add(turn: [VoiceTextItem]) {
        guard !turn.isEmpty else { return }
        turns.append(turn)
        if turns.count > Self.maximumTurns { turns.removeFirst(turns.count - Self.maximumTurns) }
    }

    /// The late result of a call in an earlier turn. A call that Rafu forgot
    /// already is ignored.
    public mutating func add(output: String, callID: String) {
        guard let index = turns.lastIndex(where: { Self.has(call: callID, in: $0) }),
            !Self.has(output: callID, in: turns[index])
        else { return }
        turns[index].append(.output(callID: callID, output: output))
    }

    /// Something Rafu said with no request, for example "Codex finished". The
    /// next "show it" needs it.
    public mutating func add(spoken text: String) {
        if turns.isEmpty { turns.append([]) }
        turns[turns.count - 1].append(.assistant(text))
    }

    /// The voice stopped before the end. The newest one counts.
    /// - Parameter heard: the sentences that started.
    public mutating func interrupted(after heard: [String]) {
        interruption = VoiceTextNotes.interruption(after: heard)
    }

    /// For one request. When that request goes with no answer, `keep` brings the
    /// note back.
    mutating func takeInterruption() -> String? {
        defer { interruption = nil }
        return interruption
    }

    mutating func keep(interruption note: String?) { interruption = interruption ?? note }

    /// The input for a request: the earlier turns, then `current` unchanged.
    public func items(with current: [VoiceTextItem]) -> [VoiceTextItem] {
        turns.flatMap(Self.old) + current
    }

    private static func old(_ turn: [VoiceTextItem]) -> [VoiceTextItem] {
        turn.flatMap { item -> [VoiceTextItem] in
            switch item {
            case .user, .assistant: [item]
            case .call(let callID, _, _):
                has(output: callID, in: turn)
                    ? [item] : [item, .output(callID: callID, output: stillRuns)]
            case .output(let callID, let output): [.output(callID: callID, output: cut(output))]
            }
        }
    }

    /// Whole characters, at most `maximumOldOutputBytes` with the mark.
    static func cut(_ text: String) -> String {
        guard text.utf8.count > maximumOldOutputBytes else { return text }
        let mark = " [cut]"
        var kept = ""
        var bytes = mark.utf8.count
        for character in text {
            bytes += character.utf8.count
            guard bytes <= maximumOldOutputBytes else { break }
            kept.append(character)
        }
        return kept + mark
    }

    private static func has(call id: String, in turn: [VoiceTextItem]) -> Bool {
        turn.contains { if case .call(id, _, _) = $0 { true } else { false } }
    }

    private static func has(output id: String, in turn: [VoiceTextItem]) -> Bool {
        turn.contains { if case .output(id, _) = $0 { true } else { false } }
    }
}
