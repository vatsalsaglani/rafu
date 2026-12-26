import Foundation

/// The events of one conversation in memory, with two hard limits. When a limit
/// is passed the oldest events go, and `droppedCount` tells how many.
public struct ChatConversationBuffer: Equatable, Sendable {
    public static let defaultItemLimit = 1_000
    public static let defaultByteLimit = 2 * 1_024 * 1_024

    public let itemLimit: Int
    /// The limit for the UTF-8 size of the text in all events. An event larger
    /// than this is dropped too, so a source must cut very long text first.
    public let byteLimit: Int

    /// Oldest first.
    public private(set) var events: [ChatEvent] = []
    public private(set) var byteCount = 0
    public private(set) var droppedCount = 0

    public init(itemLimit: Int = defaultItemLimit, byteLimit: Int = defaultByteLimit) {
        self.itemLimit = max(itemLimit, 0)
        self.byteLimit = max(byteLimit, 0)
    }

    public mutating func append(_ newEvents: [ChatEvent]) {
        events.append(contentsOf: newEvents)
        byteCount += newEvents.reduce(0) { $0 + $1.textByteCount }

        var excess = 0
        while events.count - excess > itemLimit || byteCount > byteLimit {
            byteCount -= events[excess].textByteCount
            excess += 1
        }
        guard excess > 0 else { return }
        events.removeFirst(excess)
        droppedCount += excess
    }

    /// Empties the buffer, for `ChatSourceUpdate.reset`.
    public mutating func reset() {
        events = []
        byteCount = 0
        droppedCount = 0
    }
}
