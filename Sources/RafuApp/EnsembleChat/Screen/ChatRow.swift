import Foundation
import RafuCore

/// One row of the conversation column.
nonisolated struct ChatRow: Identifiable, Equatable, Sendable {
    enum ID: Hashable, Sendable {
        case event(ChatEvent.ID)
        /// The header of a group of steps, named by the first item in it.
        case activity(ChatEvent.ID)
        case pending(UUID)
    }

    enum Content: Equatable, Sendable {
        case user(text: String, attachments: [ChatAttachmentRef])
        /// A sent message that the session file does not show yet.
        case pending(text: String, isConfirmationLate: Bool)
        case reply(text: String, isMarkdown: Bool)
        case thinking(text: String?)
        case activity(stepCount: Int, isClosed: Bool)
        case step(ChatStep, result: ChatStepResultDisplay)
        case tasks([ChatTask], doneCount: Int)
        case peer(ChatPeerMessage)
        case separator(title: String, detail: String?)
        case notice(String)
    }

    let id: ID
    let date: Date?
    let content: Content
    /// The row belongs to the group above it, so it sits close to it.
    var isInGroup = false
}

extension ChatRow: ChatRedactedDescription {
    var redactedSummary: String { "ChatRow" }
}

/// What a step row says about its result.
nonisolated enum ChatStepResultDisplay: Equatable, Sendable {
    case text(String, isShortened: Bool)
    /// The program records results, but this step has none.
    case notRecorded
    /// The program is not known to record results, so the row says nothing.
    case hidden
}

/// The rows of one conversation and the figure for its header.
nonisolated struct ChatConversationContent: Equatable, Sendable {
    var rows: [ChatRow]
    var usage: String?
}

/// Turns the events of a conversation into rows. The column keeps the result,
/// so that no view does this work in its body.
nonisolated struct ChatRowMapper: Equatable, Sendable {
    /// Longer replies show as plain text, as in Agent History: MarkdownUI lays
    /// out a very long document slowly.
    static let markdownByteLimit = 24_000
    /// The most characters of a detail or result that one open step shows.
    static let stepTextLimit = 6_000

    var events: [ChatEvent] = []
    var pending: [ChatPendingMessage] = []
    var capabilities: ChatCapabilities?
    var closedGroups: Set<ChatRow.ID> = []

    func content() -> ChatConversationContent {
        ChatConversationContent(rows: rows(), usage: usage())
    }

    // MARK: Rows

    private func rows() -> [ChatRow] {
        let events = visibleEvents()
        let late = lateMessages(among: events)
        var rows = (late[-1] ?? []).map(row(for:))
        /// The steps and the thinking that follow each other, as one group.
        var group: [ChatEvent] = []

        for (index, event) in events.enumerated() {
            if isActivity(event) {
                group.append(event)
            } else {
                append(&group, to: &rows)
                rows.append(row(for: event))
            }
            if let messages = late[index] {
                append(&group, to: &rows)
                rows += messages.map(row(for:))
            }
        }
        append(&group, to: &rows)
        rows += pending.filter { $0.state == .waiting }.map(row(for:))
        return rows
    }

    /// The events that get a row, with each step one time.
    private func visibleEvents() -> [ChatEvent] {
        struct Call: Hashable {
            let sessionID: String
            let callID: String
        }
        let lastTaskList = events.last { if case .taskList = $0.kind { true } else { false } }?.id
        var visible: [ChatEvent] = []
        var steps: [Call: Int] = [:]
        for event in events where isShown(event, lastTaskList: lastTaskList) {
            if case .step(let step) = event.kind, let callID = step.callID {
                let call = Call(sessionID: event.id.sessionID, callID: callID)
                if let index = steps[call] {
                    // The same call with its result takes the place of the first.
                    let first = visible[index]
                    visible[index] = ChatEvent(
                        id: first.id, order: first.order, timestamp: first.timestamp,
                        kind: event.kind)
                    continue
                }
                steps[call] = visible.count
            }
            visible.append(event)
        }
        return visible
    }

    /// Shows a thing only when the program is known to record it.
    private func isShown(_ event: ChatEvent, lastTaskList: ChatEvent.ID?) -> Bool {
        switch event.kind {
        case .userMessage, .agentReply, .step, .peerMessage, .sessionBoundary, .notice: true
        case .thinking: capabilities?.thinking == .text || capabilities?.thinking == .emptyBlocks
        case .taskList(let tasks):
            capabilities?.taskList == .yes && !tasks.isEmpty && event.id == lastTaskList
        case .compaction: capabilities?.compactionRecord == .yes
        // The header shows it.
        case .usage: false
        }
    }

    /// The messages that are not confirmed, at the time the user sent them. The
    /// key is the index of the event before them, or -1. The program can go on
    /// without them, so they must not stay at the end.
    private func lateMessages(among events: [ChatEvent]) -> [Int: [ChatPendingMessage]] {
        let late = pending.filter { $0.state == .unconfirmed }
        guard !late.isEmpty else { return [:] }
        let hasTimes = events.contains { $0.timestamp != nil }
        return Dictionary(grouping: late) { message in
            guard hasTimes else { return events.count - 1 }
            return events.lastIndex { $0.timestamp.map { $0 <= message.sentAt } ?? false } ?? -1
        }
    }

    private func isActivity(_ event: ChatEvent) -> Bool {
        switch event.kind {
        case .step, .thinking: true
        default: false
        }
    }

    private func append(_ group: inout [ChatEvent], to rows: inout [ChatRow]) {
        defer { group = [] }
        guard let first = group.first else { return }
        let stepCount = group.count { if case .step = $0.kind { true } else { false } }
        guard stepCount > 1 else {
            for (index, event) in group.enumerated() {
                rows.append(row(for: event, isInGroup: index > 0))
            }
            return
        }
        let id = ChatRow.ID.activity(first.id)
        let isClosed = closedGroups.contains(id)
        rows.append(
            ChatRow(
                id: id, date: first.timestamp,
                content: .activity(stepCount: stepCount, isClosed: isClosed)))
        if !isClosed { rows += group.map { row(for: $0, isInGroup: true) } }
    }

    private func row(for message: ChatPendingMessage) -> ChatRow {
        ChatRow(
            id: .pending(message.id), date: message.sentAt,
            content: .pending(
                text: message.text, isConfirmationLate: message.state == .unconfirmed))
    }

    private func row(for event: ChatEvent, isInGroup: Bool = false) -> ChatRow {
        ChatRow(
            id: .event(event.id), date: event.timestamp, content: rowContent(event.kind),
            isInGroup: isInGroup)
    }

    private func rowContent(_ kind: ChatEvent.Kind) -> ChatRow.Content {
        switch kind {
        case .userMessage(let text, let attachments):
            .user(text: text, attachments: attachments)
        case .agentReply(let text):
            .reply(text: text, isMarkdown: text.utf8.count <= Self.markdownByteLimit)
        case .thinking(let text): .thinking(text: text)
        case .step(let step): .step(step, result: result(of: step))
        case .taskList(let tasks):
            .tasks(tasks, doneCount: tasks.count { $0.state == .completed })
        case .peerMessage(let message): .peer(message)
        case .compaction(let summary):
            .separator(title: "The agent made its context shorter", detail: summary)
        case .sessionBoundary(let change): .separator(title: Self.title(of: change), detail: nil)
        case .notice(let text): .notice(text)
        // `isShown` removes it.
        case .usage: .notice("")
        }
    }

    private func result(of step: ChatStep) -> ChatStepResultDisplay {
        if let result = step.result {
            let text = Self.shortened(result.text)
            return .text(text.text, isShortened: result.isTruncated || text.isShortened)
        }
        return capabilities?.hasToolResults == .yes ? .notRecorded : .hidden
    }

    static func shortened(_ text: String) -> (text: String, isShortened: Bool) {
        // The byte count is quick to read and is never less than the characters.
        guard text.utf8.count > stepTextLimit else { return (text, false) }
        let prefix = text.prefix(stepTextLimit)
        return (String(prefix), prefix.endIndex < text.endIndex)
    }

    private static func title(of change: ChatSessionChange) -> String {
        switch change {
        case .started: "Session started"
        case .cleared: "Cleared. A new session started."
        case .resumed: "Session resumed"
        }
    }

    // MARK: Usage

    private func usage() -> String? {
        guard let capabilities else { return nil }
        for event in events.reversed() {
            if case .usage(let usage) = event.kind {
                return Self.usageText(usage, window: capabilities.contextWindow)
            }
        }
        return nil
    }

    static func usageText(_ usage: ChatUsage, window: ChatCapabilities.ContextWindow) -> String? {
        guard window != .notRecorded else { return nil }
        var parts: [String] = []
        if window == .tokensAndWindow, let size = usage.contextWindow, size > 0 {
            let part = Double(usage.tokens) / Double(size)
            parts.append("\(part.formatted(.percent.precision(.fractionLength(0)))) context used")
        } else {
            parts.append("\(usage.tokens.formatted()) tokens")
        }
        if let limit = usage.limitPercent {
            parts.append("\(Int(limit.rounded()))% of the limit used")
        }
        return parts.joined(separator: " · ")
    }
}
