import Foundation
import RafuCore

/// One message that an agent sent to another agent. In memory only.
nonisolated struct CanvasReplyMessage: Identifiable, Equatable, Sendable {
    /// The id of the message in the bridge. Both ends have the same one.
    let id: UUID
    let from: CanvasCardID
    let to: CanvasCardID
    let date: Date
    let time: String
    let line: String
    let characterCount: Int

    init(id: UUID, from: CanvasCardID, to: CanvasCardID, date: Date, text: String) {
        self.id = id
        self.from = from
        self.to = to
        self.date = date
        time = date.formatted(date: .omitted, time: .shortened)
        line = CanvasReplyPeer.line(of: text)
        characterCount = line.count
    }

    var ends: CanvasReplyEnds { .init(from: from, to: to) }
}

/// The sender and the receiver of a message.
nonisolated struct CanvasReplyEnds: Equatable, Sendable {
    let from: CanvasCardID
    let to: CanvasCardID

    /// "Codex to Claude Code".
    func title(_ agents: [CanvasCardID: CanvasReplyAgent]) -> String {
        "\(agents[from]?.shownName ?? "An agent") to \(agents[to]?.shownName ?? "an agent")"
    }
}

/// The messages between two agents, as one slip.
nonisolated struct CanvasReplyPair: Identifiable, Equatable, Sendable {
    let id: CanvasReplyGroup.ID
    /// The newest ones, oldest first. Never empty.
    fileprivate(set) var messages: [CanvasReplyMessage]
    /// All messages since the slip came.
    fileprivate(set) var count: Int
    /// The time that the slip still stays, and since when it runs.
    fileprivate var left: TimeInterval
    fileprivate var runningSince: Date?
}

/// The slips of the messages between agents: what comes, what is in view and what
/// leaves. Pure. A pair is for a look only, so it is never in the count of the
/// replies that the user did not see, and never marks a conversation read.
nonisolated struct CanvasReplyPairs: Equatable, Sendable {
    typealias ID = CanvasReplyGroup.ID

    /// The most slips in view. The others wait in the "+ N more" slip.
    static let shownLimit = 2
    static let pairLimit = 16
    static let shortestReading: TimeInterval = 4
    static let longestReading: TimeInterval = 8

    /// In the order in which the slips came.
    private(set) var all: [CanvasReplyPair] = []
    /// The one pair that shows its messages.
    private(set) var open: ID?

    static func id(_ first: CanvasCardID, _ second: CanvasCardID) -> ID {
        first.rawValue.uuidString < second.rawValue.uuidString
            ? ID(card: first, kind: .pair, peer: second)
            : ID(card: second, kind: .pair, peer: first)
    }

    static func readingTime(characters: Int) -> TimeInterval {
        min(
            max(CanvasReplyBoard.readingTime(characters: characters), shortestReading),
            longestReading)
    }

    subscript(id: ID) -> CanvasReplyPair? { all.first { $0.id == id } }

    /// The open pair, and the pairs that came first. A new message moves no slip.
    var shown: [CanvasReplyPair] {
        let others = all.filter { $0.id != open }
            .prefix(Self.shownLimit - (open == nil ? 0 : 1))
        return all.filter { pair in pair.id == open || others.contains { $0.id == pair.id } }
    }

    var foldedCount: Int { all.count - shown.count }

    /// The time of a pair that waits runs only when the pair is in view.
    var nextWake: Date? {
        all.compactMap { pair in pair.runningSince?.addingTimeInterval(pair.left) }.min()
    }

    var waitsForTime: Bool { shown.contains { $0.id != open } }

    mutating func receive(_ message: CanvasReplyMessage) {
        let id = Self.id(message.from, message.to)
        let time = Self.readingTime(characters: message.characterCount)
        guard let index = all.firstIndex(where: { $0.id == id }) else {
            all.append(CanvasReplyPair(id: id, messages: [message], count: 1, left: time))
            if all.count > Self.pairLimit { all.removeFirst() }
            return
        }
        guard !all[index].messages.contains(where: { $0.id == message.id }) else { return }
        all[index].messages.append(message)
        all[index].messages = all[index].messages.suffix(CanvasReplyPeer.limit)
        all[index].count += 1
        // The new line gets all of its time.
        all[index].left = time
        all[index].runningSince = nil
    }

    mutating func toggle(_ id: ID) {
        open = open == id || self[id] == nil ? nil : id
    }

    mutating func close() { open = nil }

    mutating func dismiss(_ id: ID) {
        all.removeAll { $0.id == id }
        if open == id { open = nil }
    }

    mutating func keep(_ cards: Set<CanvasCardID>) {
        for pair in all
        where !cards.contains(pair.id.card) || pair.id.peer.map(cards.contains) != true {
            dismiss(pair.id)
        }
    }

    /// Starts and stops the times, and takes the slips whose time ended.
    mutating func updateTime(_ now: Date, isPaused: Bool, canExpire: Bool, tolerance: TimeInterval)
    {
        if canExpire, !isPaused {
            for pair in all {
                guard let since = pair.runningSince,
                    pair.left - now.timeIntervalSince(since) <= tolerance
                else { continue }
                dismiss(pair.id)
            }
        }
        let running = isPaused ? [] : Set(shown.map(\.id)).subtracting([open].compactMap(\.self))
        for index in all.indices {
            let isRunning = running.contains(all[index].id)
            if let since = all[index].runningSince, !isRunning {
                all[index].left = max(0, all[index].left - now.timeIntervalSince(since))
                all[index].runningSince = nil
            } else if all[index].runningSince == nil, isRunning {
                all[index].runningSince = now
            }
        }
    }
}

// MARK: - No text in a description

extension CanvasReplyMessage: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyMessage(\(line.utf8.count) bytes)" }
}

extension CanvasReplyPair: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyPair(\(count) messages)" }
}

extension CanvasReplyPairs: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyPairs(\(all.count) pairs)" }
}
