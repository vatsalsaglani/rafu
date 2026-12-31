import Foundation
import RafuCore

/// The two hard limits of one conversation in memory.
nonisolated struct ChatConversationLimits: Equatable, Sendable {
    var items = 2_000
    var bytes = 4 << 20
}

/// The events of one agent, across its sessions, in the order Rafu read them.
/// `content(with:changes:)` joins them with what Rafu itself knows: the messages
/// of the bridge log and the diagrams on the board.
nonisolated struct ChatConversationLog {
    struct Content {
        var events: [ChatEvent] = []
        var droppedCount = 0
    }

    private struct Item {
        var event: ChatEvent
        /// Where a bridge message goes. Nil when the time is not known: such an
        /// item stays with the item before it.
        let date: Date?
        var isUnread: Bool

        var monitorEnd: Date? {
            guard case .backgroundTask(let task) = event.kind, task.state == .working,
                let limit = task.timeLimitMs
            else { return nil }
            return event.timestamp?.addingTimeInterval(Double(limit) / 1_000)
        }
    }

    private struct Call: Hashable {
        let sessionID: String
        let callID: String
    }

    private struct PeerKey: Hashable {
        let direction: ChatPeerMessage.Direction
        let name: String
        let text: String

        /// The readers give the `@mention`, or the peer id when there is none.
        /// The peer id is the id of the card.
        init(_ message: ChatPeerMessage, name: String? = nil) {
            let name = (name ?? message.peerName).lowercased()
            direction = message.direction
            self.name = name.hasPrefix("@") ? String(name.dropFirst()) : name
            text = ChatPeerText.comparable(message.text)
        }
    }

    /// The space between two file items, for the bridge messages in between.
    private static let gap: UInt64 = 1 << 20

    private let limits: ChatConversationLimits
    private var items: [Item] = []
    private var nextOrder = 2 * gap
    /// The place of each call that can still get its result, and of each
    /// subagent and background task, which can get several reports.
    private var openCalls: [Call: UInt64] = [:]
    private var droppedBySession: [String: Int] = [:]

    init(limits: ChatConversationLimits = ChatConversationLimits()) {
        self.limits = limits
    }

    var isEmpty: Bool { items.isEmpty }

    /// - Parameter hidden: The replies that the user does not see as an item.
    func unreadCount(except hidden: Set<ChatEvent.ID> = []) -> Int {
        items.count { $0.isUnread && !hidden.contains($0.event.id) }
    }

    /// - Parameter arrival: The place in time of an event that has no time. Nil
    ///   for old lines, because nobody knows when the program wrote them.
    mutating func append(
        _ events: [ChatEvent], arrival: Date?, isUnread: (ChatEvent) -> Bool = { _ in false }
    ) {
        for event in events {
            var call: Call?
            if case .step(let step) = event.kind, let callID = step.callID {
                let key = Call(sessionID: event.id.sessionID, callID: callID)
                // The call with its result takes the place of the call alone.
                if let index = openCalls[key].flatMap(index(ofOrder:)) {
                    let first = items[index].event
                    items[index].event = ChatEvent(
                        id: first.id, order: first.order, timestamp: first.timestamp,
                        kind: event.kind)
                    if step.result != nil { openCalls[key] = nil }
                    continue
                }
                if step.result == nil { call = key }
            } else if case .subagent(let subagent) = event.kind {
                let key = Call(sessionID: event.id.sessionID, callID: subagent.callID)
                if replaceSubagent(key, { subagent.merged(over: $0) }) { continue }
                call = key
            } else if case .backgroundTask(let task) = event.kind {
                let key = Call(sessionID: event.id.sessionID, callID: task.callID)
                // It takes the place of its step, and then of its last report.
                if let index = openCalls[key].flatMap(index(ofOrder:)) {
                    replace(index, .backgroundTask(task))
                    continue
                }
                call = key
            } else if case .sharedFiles(let shared) = event.kind, let callID = shared.callID {
                // It takes the place of its step, one time.
                let key = Call(sessionID: event.id.sessionID, callID: callID)
                if let index = openCalls.removeValue(forKey: key).flatMap(index(ofOrder:)) {
                    replace(index, event.kind)
                    continue
                }
            }
            if let call { openCalls[call] = nextOrder }
            items.append(
                Item(
                    event: ChatEvent(
                        id: event.id, order: nextOrder, timestamp: event.timestamp,
                        kind: event.kind, folder: event.folder),
                    date: event.timestamp ?? arrival, isUnread: isUnread(event)))
            nextOrder += Self.gap
        }
        trim()
    }

    /// Takes away one session, which its source then sends again.
    mutating func remove(sessionID: String) {
        items.removeAll { $0.event.id.sessionID == sessionID }
        openCalls = openCalls.filter { $0.key.sessionID != sessionID }
        droppedBySession[sessionID] = nil
    }

    // MARK: Subagents

    private mutating func replaceSubagent(
        _ call: Call, _ change: (ChatSubagent) -> ChatSubagent
    ) -> Bool {
        guard let index = openCalls[call].flatMap(index(ofOrder:)),
            case .subagent(let old) = items[index].event.kind
        else { return false }
        replace(index, .subagent(change(old)))
        return true
    }

    private mutating func replace(_ index: Int, _ kind: ChatEvent.Kind) {
        let first = items[index].event
        items[index].event = ChatEvent(
            id: first.id, order: first.order, timestamp: first.timestamp, kind: kind)
    }

    /// The file of the subagent says that it is done, and the session file never
    /// will (Grok Build, in the background).
    mutating func finishSubagent(_ key: ChatSubagentKey) {
        _ = replaceSubagent(Call(sessionID: key.sessionID, callID: key.callID)) { old in
            guard old.state == .working else { return old }
            var done = old
            done.state = .done
            return done
        }
    }

    /// Nothing runs any more, so nobody reports the end of these.
    /// - Parameter date: Only the ones that started before it: the program that
    ///   ran them is not the one that runs now.
    mutating func cutOffWork(startedBefore date: Date? = nil) {
        for index in items.indices {
            let ended: ChatEvent.Kind
            switch items[index].event.kind {
            case .subagent(let subagent) where subagent.state == .working:
                ended = .subagent(subagent.cutOff())
            case .backgroundTask(let task) where task.state == .working:
                ended = .backgroundTask(task.cutOff())
            default: continue
            }
            if let date {
                guard let start = items[index].event.timestamp, start < date else { continue }
            }
            replace(index, ended)
        }
    }

    // MARK: Monitors

    /// When the next monitor is at its time limit. Nil when none has one.
    var nextMonitorEnd: Date? { items.lazy.compactMap(\.monitorEnd).min() }

    /// Ends the monitors that ran as long as they may: no program records that.
    mutating func endMonitors(at now: Date) {
        for index in items.indices {
            guard let end = items[index].monitorEnd, end <= now,
                case .backgroundTask(let task) = items[index].event.kind
            else { continue }
            replace(index, .backgroundTask(task.atLimit()))
        }
    }

    mutating func markRead() {
        for index in items.indices { items[index].isUnread = false }
    }

    /// The conversation with the bridge messages and the board changes at their
    /// time. A message that a session file also has shows one time, as the file
    /// has it.
    func content(with bridge: [ChatPeerLogEntry], changes: [ChatBoardChangeLog.Entry] = [])
        -> Content
    {
        let dropped = droppedBySession.values.reduce(0, +)
        var (bridgeOnly, cards) = split(bridge)
        bridgeOnly.sort { $0.date < $1.date }
        let peers = bridgeOnly.map {
            Own(
                sessionID: "bridge:\($0.id.uuidString)", date: $0.date,
                kind: .peerMessage($0.message.with(peerCardID: $0.peerCardID.rawValue)))
        }
        let diagrams = changes.map {
            Own(
                sessionID: "board:\($0.id.uuidString)", date: $0.date,
                kind: .boardChange($0.change))
        }
        var own = Self.merged(peers, diagrams)[...]
        if dropped > 0, let oldest = items.lazy.compactMap(\.date).first {
            // Older than what is left of the conversation.
            own = own.drop { $0.date < oldest }
        }

        var events: [ChatEvent] = []
        events.reserveCapacity(items.count + own.count)
        var order = (items.first?.event.order ?? nextOrder) - Self.gap
        func appendOwn(_ item: Own) {
            order += 1
            events.append(
                ChatEvent(
                    id: .init(sessionID: item.sessionID, line: 0), order: order,
                    timestamp: item.date, kind: item.kind))
        }
        for item in items {
            if let date = item.date {
                while let next = own.first, next.date < date { appendOwn(own.removeFirst()) }
            }
            events.append(Self.naming(item.event, from: &cards))
            order = item.event.order
        }
        own.forEach(appendOwn)

        var buffer = ChatConversationBuffer(itemLimit: limits.items, byteLimit: limits.bytes)
        buffer.append(events)
        return Content(events: buffer.events, droppedCount: dropped + buffer.droppedCount)
    }

    /// An item that no session file has.
    private struct Own {
        let sessionID: String
        let date: Date
        let kind: ChatEvent.Kind
    }

    /// The two lists by date. Each one keeps its own order.
    private static func merged(_ first: [Own], _ second: [Own]) -> [Own] {
        guard !second.isEmpty else { return first }
        var result: [Own] = []
        var rest = first[...]
        for item in second {
            while let next = rest.first, next.date <= item.date {
                result.append(rest.removeFirst())
            }
            result.append(item)
        }
        return result + rest
    }

    /// The file has only a name for the other agent. The bridge knows its card.
    private static func naming(_ event: ChatEvent, from cards: inout [PeerKey: [UUID]])
        -> ChatEvent
    {
        guard case .peerMessage(let message) = event.kind else { return event }
        let key = PeerKey(message)
        guard let card = cards[key]?.first else { return event }
        cards[key]?.removeFirst()
        return ChatEvent(
            id: event.id, order: event.order, timestamp: event.timestamp,
            kind: .peerMessage(message.with(peerCardID: card)))
    }

    /// The bridge messages that no file has, and the cards of the others.
    private func split(_ entries: [ChatPeerLogEntry])
        -> (bridgeOnly: [ChatPeerLogEntry], cards: [PeerKey: [UUID]])
    {
        guard !entries.isEmpty else { return ([], [:]) }
        var inFile: [PeerKey: Int] = [:]
        for item in items {
            if case .peerMessage(let message) = item.event.kind {
                inFile[PeerKey(message), default: 0] += 1
            }
        }
        guard !inFile.isEmpty else { return (entries, [:]) }
        var cards: [PeerKey: [UUID]] = [:]
        let bridgeOnly = entries.filter { entry in
            let keys = [
                PeerKey(entry.message),
                PeerKey(entry.message, name: entry.peerCardID.rawValue.uuidString),
            ]
            // Two equal messages need two lines in the file.
            guard let key = keys.first(where: { inFile[$0, default: 0] > 0 }) else { return true }
            inFile[key, default: 0] -= 1
            cards[key, default: []].append(entry.peerCardID.rawValue)
            return false
        }
        return (bridgeOnly, cards)
    }

    private func index(ofOrder order: UInt64) -> Int? {
        var range = items.startIndex..<items.endIndex
        while !range.isEmpty {
            let middle = range.lowerBound + range.count / 2
            let found = items[middle].event.order
            if found == order { return middle }
            range =
                found < order ? middle + 1..<range.upperBound : range.lowerBound..<middle
        }
        return nil
    }

    private mutating func trim() {
        var buffer = ChatConversationBuffer(itemLimit: limits.items, byteLimit: limits.bytes)
        buffer.append(items.map(\.event))
        guard buffer.droppedCount > 0 else { return }
        for item in items.prefix(buffer.droppedCount) {
            droppedBySession[item.event.id.sessionID, default: 0] += 1
        }
        items.removeFirst(buffer.droppedCount)
        let oldest = items.first?.event.order ?? nextOrder
        openCalls = openCalls.filter { $0.value >= oldest }
    }
}
