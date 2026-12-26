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
        case user(
            text: String, attachments: [ChatAttachmentRef],
            author: ChatPendingMessage.Author = .user)
        /// A line that the session file does not show yet.
        case pending(
            text: String, attachments: [ChatAttachmentRef] = [],
            author: ChatPendingMessage.Author = .user, delivery: ChatDelivery)
        case reply(text: String, isMarkdown: Bool)
        case thinking(text: String)
        case activity(stepCount: Int, isClosed: Bool)
        case step(ChatStep, result: ChatStepResultDisplay)
        case subagent(ChatSubagent)
        /// The header of subagents that follow each other.
        case subagentGroup(working: Int, total: Int, isClosed: Bool)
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

/// What happened to a line that the session file does not have.
nonisolated enum ChatDelivery: Equatable, Sendable {
    case held(ChatPendingMessage.HoldReason)
    case waiting
    case notConfirmed
    /// The text is the reason.
    case notSent(String)

    /// Nil when the session file has the line.
    init?(_ state: ChatPendingMessage.State) {
        switch state {
        case .held(let reason): self = .held(reason)
        case .waiting: self = .waiting
        case .unconfirmed: self = .notConfirmed
        case .notSent(let reason): self = .notSent(reason)
        case .recorded: return nil
        }
    }
}

/// The names of the tools of Rafu's own MCP server. The programs write
/// `mcp__<server>__<tool>`; the server is `rafu` or `rafu-lightning`.
nonisolated enum ChatToolName {
    private static let shownPrefix = "Rafu · "
    private static let servers = ["mcp__rafu__", "mcp__rafu-lightning__"]

    static func shown(_ name: String) -> String {
        servers.first(where: name.hasPrefix)
            .map { shownPrefix + name.dropFirst($0.count) } ?? name
    }

    /// Takes a name from `shown(_:)`.
    static func isRafu(_ shown: String) -> Bool { shown.hasPrefix(shownPrefix) }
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
    /// The full figures in words, for the tooltip and for VoiceOver.
    var usageHelp: String?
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
    /// The program that wrote the events.
    var program: ChatProgram?
    /// The groups that the user opened (true) or closed (false). Any other group
    /// closes when a reply follows it.
    var groupChoices: [ChatRow.ID: Bool] = [:]
    /// The figures of a program that has no `.usage` events.
    var sessionUsage: ChatUsage?
    /// Shows as `~` in the summary of a step.
    var home = Self.userHome

    private static let userHome = NSHomeDirectory()

    func content() -> ChatConversationContent {
        let usage = usage()
        let window = capabilities?.contextWindow ?? .notRecorded
        let text = usage.flatMap { Self.usageText($0, window: window) }
        return ChatConversationContent(
            rows: rows(), usage: text,
            usageHelp: text == nil ? nil : usage.map { Self.usageHelp($0) })
    }

    // MARK: Rows

    private func rows() -> [ChatRow] {
        let events = visibleEvents()
        let placed = placedMessages(among: events)
        let lastReply =
            events.lastIndex { if case .agentReply = $0.kind { true } else { false } } ?? -1
        let typed = typedLines()
        var rows = (placed[-1] ?? []).compactMap(row(for:))
        /// The steps and the thinking that follow each other, as one group.
        var group: [ChatEvent] = []

        for (index, event) in events.enumerated() {
            if isActivity(event) {
                group.append(event)
            } else {
                append(&group, to: &rows, isDone: index <= lastReply)
                rows.append(row(for: event, typed: typed[event.id]))
            }
            if let messages = placed[index] {
                append(&group, to: &rows, isDone: index < lastReply)
                rows += messages.compactMap(row(for:))
            }
        }
        append(&group, to: &rows, isDone: false)
        return rows
    }

    /// The lines that Rafu typed, by their place in the session file. They tell
    /// who wrote a line, and its line breaks, which the file does not have.
    private func typedLines() -> [ChatEvent.ID: ChatPendingMessage] {
        var typed: [ChatEvent.ID: ChatPendingMessage] = [:]
        for message in pending {
            if case .recorded(let id) = message.state { typed[id] = message }
        }
        return typed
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
        let sent = sentTexts()
        for event in events where isShown(event, lastTaskList: lastTaskList) {
            if case .step(let step) = event.kind, Self.isShownAsMessage(step, sent: sent) {
                continue
            }
            if program == .codex, case .agentReply(let text) = event.kind,
                let shown = ChatCodexDirectives.removed(from: text)
            {
                if !shown.isEmpty {
                    visible.append(
                        ChatEvent(
                            id: event.id, order: event.order, timestamp: event.timestamp,
                            kind: .agentReply(text: shown)))
                }
                continue
            }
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
        case .userMessage, .agentReply, .step, .subagent, .peerMessage, .sessionBoundary, .notice:
            true
        // An empty block tells the user nothing.
        case .thinking(let text):
            text?.allSatisfy(\.isWhitespace) == false
                && (capabilities?.thinking == .text || capabilities?.thinking == .emptyBlocks)
        case .taskList(let tasks):
            capabilities?.taskList == .yes && !tasks.isEmpty && event.id == lastTaskList
        case .compaction: capabilities?.compactionRecord == .yes
        // The header shows them.
        case .usage, .settings: false
        }
    }

    /// The texts of the messages to other agents that have their own card.
    private func sentTexts() -> Set<String> {
        var texts: Set<String> = []
        for event in events {
            if case .peerMessage(let message) = event.kind, message.direction == .sent {
                texts.insert(Self.normalized(message.text))
            }
        }
        return texts
    }

    /// A `send_message` call whose message shows as a card. A failed one stays.
    private static func isShownAsMessage(_ step: ChatStep, sent: Set<String>) -> Bool {
        guard !sent.isEmpty, !step.isError, step.toolName.hasSuffix("send_message"),
            let detail = step.detail?.data(using: .utf8),
            let input = try? JSONSerialization.jsonObject(with: detail) as? [String: Any],
            let text = input["text"] as? String
        else { return false }
        return sent.contains(normalized(text))
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The messages that the session file does not have, at the time of the
    /// send. The key is the index of the event before them, or -1. The program
    /// can go on without them, so they do not stay at the end.
    private func placedMessages(among events: [ChatEvent]) -> [Int: [ChatPendingMessage]] {
        let late = pending.filter { ChatDelivery($0.state) != nil }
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

    /// - Parameter isDone: A reply follows the group.
    private func append(_ group: inout [ChatEvent], to rows: inout [ChatRow], isDone: Bool) {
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
        let isClosed = groupChoices[id].map { !$0 } ?? isDone
        rows.append(
            ChatRow(
                id: id, date: first.timestamp,
                content: .activity(stepCount: stepCount, isClosed: isClosed)))
        if !isClosed { rows += group.map { row(for: $0, isInGroup: true) } }
    }

    private func row(for message: ChatPendingMessage) -> ChatRow? {
        ChatDelivery(message.state).map {
            ChatRow(
                id: .pending(message.id), date: message.sentAt,
                content: .pending(
                    text: message.displayText, attachments: message.attachments,
                    author: message.author, delivery: $0))
        }
    }

    private func row(
        for event: ChatEvent, typed: ChatPendingMessage? = nil, isInGroup: Bool = false
    ) -> ChatRow {
        var content = rowContent(event.kind)
        if let typed, case .user = content {
            content = .user(
                text: typed.displayText, attachments: typed.attachments, author: typed.author)
        }
        return ChatRow(
            id: .event(event.id), date: event.timestamp, content: content, isInGroup: isInGroup)
    }

    private func rowContent(_ kind: ChatEvent.Kind) -> ChatRow.Content {
        switch kind {
        case .userMessage(let text, let attachments):
            userContent(text, attachments: attachments)
        case .agentReply(let text):
            .reply(text: text, isMarkdown: text.utf8.count <= Self.markdownByteLimit)
        case .thinking(let text): .thinking(text: text ?? "")
        case .step(let step): .step(shown(step), result: result(of: step))
        case .subagent(let subagent): .subagent(subagent)
        case .taskList(let tasks):
            .tasks(tasks, doneCount: tasks.count { $0.state == .completed })
        case .peerMessage(let message): .peer(message)
        case .compaction(let summary):
            .separator(title: "The agent made its context shorter", detail: summary)
        case .sessionBoundary(let change): .separator(title: Self.title(of: change), detail: nil)
        case .notice(let text): .notice(text)
        // `isShown` removes it.
        case .usage, .settings: .notice("")
        }
    }

    /// A line that names files shows the words of the user and the files.
    private func userContent(_ text: String, attachments: [ChatAttachmentRef]) -> ChatRow.Content {
        let line = ChatAttachmentLine.parse(text)
        return .user(text: line?.text ?? text, attachments: line?.attachments ?? attachments)
    }

    /// The step with words that a person can read: `~` for the home folder, and
    /// "Rafu · terminal_create" for a tool of Rafu's own server.
    private func shown(_ step: ChatStep) -> ChatStep {
        ChatStep(
            callID: step.callID, toolName: ChatToolName.shown(step.toolName),
            summary: step.summary.replacing(home + "/", with: "~/"), detail: step.detail,
            result: step.result, isError: step.isError, subagentLabel: step.subagentLabel)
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

    private func usage() -> ChatUsage? {
        if let sessionUsage { return sessionUsage }
        for event in events.reversed() {
            if case .usage(let usage) = event.kind { return usage }
        }
        return nil
    }

    /// "12K in · 1.1K out · 120K cache"
    static func usageText(
        _ usage: ChatUsage, window: ChatCapabilities.ContextWindow,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        guard window != .notRecorded else { return nil }
        var parts: [String] = []
        if window == .tokensAndWindow, let size = usage.contextWindow, size > 0 {
            let part = Double(usage.tokens) / Double(size)
            let percent = part.formatted(.percent.precision(.fractionLength(0)).locale(locale))
            parts.append("\(percent) context used")
        }
        let caches = [usage.cacheRead, usage.cacheWrite].compactMap(\.self)
        let figures = [
            (usage.input, "in"), (usage.output, "out"),
            (caches.isEmpty ? nil : caches.reduce(0, +), "cache"),
        ].compactMap { count, word in
            count.map { "\($0.formatted(.number.notation(.compactName).locale(locale))) \(word)" }
        }
        if figures.isEmpty, parts.isEmpty {
            parts.append("\(usage.tokens.formatted(.number.locale(locale))) tokens")
        }
        parts += figures
        if let limit = usage.limitPercent {
            parts.append("\(Int(limit.rounded()))% of the limit used")
        }
        return parts.joined(separator: " · ")
    }

    /// "Last model call: 134,221 tokens. 12,034 new input, 120,100 read from cache,
    /// 1,087 output. Not a total for the conversation."
    static func usageHelp(_ usage: ChatUsage, locale: Locale = .autoupdatingCurrent) -> String {
        func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
        let scope =
            switch usage.scope {
            case .lastCall: "Last model call"
            case .lastTurn: "Last turn"
            }
        let parts = [
            (usage.input, "new input"), (usage.cacheRead, "read from cache"),
            (usage.cacheWrite, "written to cache"), (usage.output, "output"),
        ].compactMap { count, words in count.map { "\(number($0)) \(words)" } }
        return [
            "\(scope): \(number(usage.tokens)) tokens.",
            parts.isEmpty ? nil : parts.joined(separator: ", ") + ".",
            "Not a total for the conversation.",
        ].compactMap(\.self).joined(separator: " ")
    }
}

/// Lines such as `::browser-complete{title="Opened a file"}` that Codex writes
/// for its own app. The chat hides them; the stored events keep them.
nonisolated enum ChatCodexDirectives {
    /// `text` without its directive lines. Nil when it has none. Text in a code
    /// fence stays.
    static func removed(from text: String) -> String? {
        guard text.contains("::") else { return nil }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var kept: [Substring] = []
        var fence: Substring?
        for line in lines {
            // Four spaces make a code block in Markdown.
            let indent = line.prefix { $0 == " " }.count
            let content = line.dropFirst(indent)
            if indent < 4, let mark = content.first, mark == "`" || mark == "~" {
                let run = content.prefix { $0 == mark }
                let rest = content.dropFirst(run.count)
                if let open = fence {
                    let closes = mark == open.first && run.count >= open.count
                    if closes, rest.allSatisfy(\.isWhitespace) { fence = nil }
                } else if run.count >= 3, mark == "~" || !rest.contains("`") {
                    fence = run
                }
            } else if fence == nil, indent < 4, isDirective(content) {
                continue
            }
            kept.append(line)
        }
        guard kept.count < lines.count else { return nil }
        return kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    private static func isDirective(_ line: Substring) -> Bool {
        line.wholeMatch(of: /::[A-Za-z][A-Za-z0-9_-]*\{.*\}\s*/) != nil
    }
}

/// The rows that come in with a small rise: new ones at the end, while the user
/// looks. Never on the first load, for a sent message, or for old lines.
nonisolated enum ChatArrivals {
    static let freshness: TimeInterval = 60
    /// More rows at one time are a file that Rafu reads, not a live answer.
    static let limit = 4

    static func ids(from old: [ChatRow]?, to new: [ChatRow], now: Date) -> Set<ChatRow.ID> {
        guard let old, !old.isEmpty else { return [] }
        let known = Set(old.map(\.id))
        let added = new.reversed().prefix { !known.contains($0.id) }
        guard added.count <= limit else { return [] }
        return Set(
            added.filter { row in
                switch row.content {
                case .user, .pending: return false
                default: return row.date.map { now.timeIntervalSince($0) < freshness } ?? true
                }
            }.map(\.id))
    }
}
