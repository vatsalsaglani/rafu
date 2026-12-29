import Foundation
import RafuCore

/// What an agent runs beside its own steps, for the strip at the message field.
/// It takes the events of the conversation and remembers only which items the
/// user saw at work: an end from before that is not news.
nonisolated struct ChatRunningWork: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let id: ChatEvent.ID
        /// Nil when the program records no time.
        let start: Date?
        let content: Content

        var row: ChatRow.ID { .event(id) }
        var state: ChatSubagent.State {
            switch content {
            case .subagent(let subagent): subagent.state
            case .task(let task): task.state
            }
        }
        /// Nil for a command or a monitor.
        var key: ChatSubagentKey? {
            guard case .subagent(let subagent) = content else { return nil }
            return ChatSubagentKey(sessionID: id.sessionID, callID: subagent.callID)
        }
    }

    enum Content: Equatable, Sendable {
        case subagent(ChatSubagent)
        case task(ChatBackgroundTask)
    }

    /// The strip shows no more rows than this.
    static let rowLimit = 3
    /// How long an item stays after its end.
    static let holdTime: TimeInterval = 3

    /// In the order of the conversation.
    private(set) var items: [Item] = []
    private var working: Set<ChatEvent.ID> = []
    /// When an item ended. A failed one gets its time when the user looks.
    private var ended: [ChatEvent.ID: Date] = [:]

    var isEmpty: Bool { items.isEmpty }
    var shown: ArraySlice<Item> { items.prefix(Self.rowLimit) }
    var hiddenCount: Int { max(items.count - Self.rowLimit, 0) }

    /// When an item leaves. Nil when no item waits for that.
    var nextLeave: Date? { ended.values.min()?.addingTimeInterval(Self.holdTime) }

    /// - Parameter events: `ChatConversationViewing.workEvents`.
    mutating func update(_ events: [ChatEvent], now: Date) {
        var items: [Item] = []
        for event in events {
            guard let item = Item(event) else { continue }
            if item.state == .working {
                working.insert(item.id)
                ended[item.id] = nil
            } else {
                guard working.contains(item.id) else { continue }
                if item.state != .failed, ended[item.id] == nil { ended[item.id] = now }
                if let end = ended[item.id], now.timeIntervalSince(end) >= Self.holdTime {
                    working.remove(item.id)
                    ended[item.id] = nil
                    continue
                }
            }
            items.append(item)
        }
        // An item that is no longer in the conversation.
        let ids = Set(items.map(\.id))
        working.formIntersection(ids)
        ended = ended.filter { ids.contains($0.key) }
        self.items = items
    }

    /// The user looked at these rows, so a failed one can go.
    mutating func look(at rows: Set<ChatRow.ID>, now: Date) {
        for item in items where item.state == .failed && rows.contains(item.row) {
            if ended[item.id] == nil { ended[item.id] = now }
        }
    }

    // MARK: Words

    /// "2 running · 1 failed"
    var summary: String { words(separator: " · ") }

    private func words(separator: String) -> String {
        let running = items.count { $0.state == .working }
        let failed = items.count { $0.state == .failed }
        return [
            running > 0 ? "\(running) running" : "Nothing runs",
            failed > 0 ? "\(failed) failed" : nil,
        ].compactMap(\.self).joined(separator: separator)
    }

    var spoken: String { "Running work: " + words(separator: ", ") }

    /// "1 subagent, 1 command"
    var kinds: String { Self.count(items).words ?? "" }

    /// The start of the item that works the longest.
    var oldestStart: Date? { items.filter { $0.state == .working }.compactMap(\.start).min() }

    /// "The turn of Claude Code is over. 1 subagent still runs."
    static func turnIsOver(name: String, work: AgentBackgroundWork, count: Int) -> String {
        // Only the hooks know of a subagent before Rafu reads the file.
        let work = work.isEmpty ? AgentBackgroundWork(subagents: max(count, 1)) : work
        return
            "The turn of \(name) is over. \(work.words ?? "") still \(work.total == 1 ? "runs" : "run")."
    }

    private static func count(_ items: some Sequence<Item>) -> AgentBackgroundWork {
        var work = AgentBackgroundWork()
        for item in items {
            switch item.content {
            case .subagent: work.subagents += 1
            case .task(let task):
                switch task.kind {
                case .command: work.commands += 1
                case .monitor: work.monitors += 1
                }
            }
        }
        return work
    }

    /// How much of `events` runs now.
    static func count(in events: [ChatEvent]) -> AgentBackgroundWork {
        count(events.lazy.compactMap(Item.init).filter { $0.state == .working })
    }

    /// The events of `events` that are such work.
    static func events(in events: [ChatEvent]) -> [ChatEvent] {
        events.filter { Item($0) != nil }
    }
}

nonisolated extension ChatRunningWork.Item {
    init?(_ event: ChatEvent) {
        switch event.kind {
        case .subagent(let subagent):
            self.init(id: event.id, start: event.timestamp, content: .subagent(subagent))
        case .backgroundTask(let task):
            self.init(
                id: event.id, start: task.isStartKnown ? event.timestamp : nil,
                content: .task(task))
        default: return nil
        }
    }

    var symbol: String {
        switch content {
        case .subagent: "person.2"
        case .task(let task): task.kind.symbol
        }
    }

    /// The type of a subagent, because the name is its task.
    var title: String {
        switch content {
        case .subagent(let subagent): subagent.type ?? subagent.name
        case .task(let task): task.name
        }
    }

    /// What a subagent does now, else its task. For a command, the command: its
    /// output shows only in its open row.
    func detail(lastStep: ChatStep?) -> String {
        switch content {
        case .subagent(let subagent):
            guard state == .working, let lastStep else { return subagent.name }
            return [lastStep.toolName, lastStep.summary].joined(separator: " ")
        case .task(let task):
            guard let command = task.command, command != task.name else { return "" }
            return command.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
    }

    func spoken(seconds: Double?, lastStep: ChatStep?) -> String {
        switch content {
        case .subagent(let subagent):
            ChatSubagentText.spoken(subagent, seconds: seconds, lastStep: lastStep)
        case .task(let task): ChatBackgroundTaskText.spoken(task, seconds: seconds)
        }
    }

    /// The text at the end of the row: a time while it works, then the state.
    func figure(seconds: Double?, locale: Locale = .autoupdatingCurrent) -> String {
        if state == .working, let seconds { return ChatSubagentText.time(seconds, locale: locale) }
        guard case .task(let task) = content else { return state.word }
        return ChatBackgroundTaskText.short(task)
    }
}

extension ChatRunningWork: ChatRedactedDescription {
    var redactedSummary: String { "ChatRunningWork(\(items.count) items)" }
}

extension ChatRunningWork.Item: ChatRedactedDescription {
    var redactedSummary: String { "ChatRunningWork.Item" }
}
