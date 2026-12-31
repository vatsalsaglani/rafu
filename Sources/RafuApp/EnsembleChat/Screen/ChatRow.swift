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
        /// A command or a monitor in the background.
        case backgroundTask(ChatBackgroundTask)
        /// Files that the agent gave to the user.
        case sharedFiles(ChatSharedFiles)
        /// The header of subagents that follow each other.
        case subagentGroup(ChatSubagentCounts, isClosed: Bool)
        case tasks([ChatTask], doneCount: Int)
        case peer(ChatPeerMessage)
        case boardChange(ChatBoardChange)
        case separator(title: String, detail: String?)
        case notice(String)
    }

    let id: ID
    let date: Date?
    let content: Content
    /// The row belongs to the group above it, so it sits close to it.
    var isInGroup = false
    /// The frame that a sent message is about, for a message that goes back in
    /// the composer.
    var frame: CanvasCardID?
    /// The quotes of a message, with a tag for each one in its text.
    var quotes: [ChatQuote] = []
    /// The text and the blocks of a reply that has a `rafu` block or a local picture.
    /// Empty for each other row: `content` has all of it.
    var parts: [ChatReplyPart] = []
    /// The files that the reply shows.
    var files: ChatReplyFiles?
    /// The `show` blocks in `parts` whose files a tool gave to the user before.
    var shownAbove: Set<Int> = []
    /// Where the agent worked when it wrote the reply: see `ChatEvent.folder`.
    var folder: String?
    /// The views that the agent writes again, or wrote again.
    var viewCheck: ChatViewCheckState?
    /// What "Ask to fix" sends: see `ChatReadReply.note`.
    var fixNote: String?
    /// The line of "Ask to fix" is in the terminal, and the session file does not
    /// have it yet.
    var isFixAsked = false
}

extension ChatRow: ChatRedactedDescription {
    var redactedSummary: String { "ChatRow" }
}

/// How many subagents of a group have each state.
nonisolated struct ChatSubagentCounts: Equatable, Sendable {
    var working = 0
    var done = 0
    var failed = 0
    var stopped = 0

    init(_ states: [ChatSubagent.State]) {
        for state in states {
            switch state {
            case .working: working += 1
            case .done: done += 1
            case .failed: failed += 1
            case .stopped: stopped += 1
            }
        }
    }

    var total: Int { working + done + failed + stopped }

    /// "2 subagents working", "1 of 3 subagents working", "3 subagents: 2 done,
    /// 1 failed", "3 subagents done".
    var title: String {
        if working > 0, working < total { return "\(working) of \(total) subagents working" }
        let parts = [
            (working, "working"), (done, "done"), (failed, "failed"), (stopped, "stopped"),
        ]
        .filter { $0.0 > 0 }
        let noun = total == 1 ? "subagent" : "subagents"
        guard parts.count > 1 else { return "\(total) \(noun) \(parts.first?.1 ?? "")" }
        return "\(total) \(noun): " + parts.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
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
    var turn = ChatReplyTurn()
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
    /// The group with this row is open, also when the user closed it before.
    var revealed: ChatRow.ID?
    /// The figures of a program that has no `.usage` events.
    var sessionUsage: ChatUsage?
    /// Shows as `~` in the summary of a step.
    var home = Self.userHome

    private static let userHome = NSHomeDirectory()

    /// - Parameter replies: The replies whose `rafu` blocks were read
    ///   (`ChatReplyReader`). Any other reply shows as text.
    func content(replies: [ChatEvent.ID: ChatReadReply] = [:]) -> ChatConversationContent {
        let rows = rows(replies)
        let usage = usage()
        let window = capabilities?.contextWindow ?? .notRecorded
        let text = usage.flatMap { Self.usageText($0, window: window) }
        return ChatConversationContent(
            rows: rows, usage: text,
            usageHelp: text == nil ? nil : usage.map { Self.usageHelp($0) },
            turn: replies.isEmpty ? ChatReplyTurn() : ChatReplyTurn(rows))
    }

    // MARK: Rows

    private func rows(_ replies: [ChatEvent.ID: ChatReadReply]) -> [ChatRow] {
        let events = visibleEvents(replies)
        let placed = placedMessages(among: events)
        let lastReply =
            events.lastIndex { if case .agentReply = $0.kind { true } else { false } } ?? -1
        let typed = typedLines()
        var rows = (placed[-1] ?? []).compactMap(row(for:))
        /// The steps and the thinking that follow each other, as one group.
        var group: [ChatEvent] = []
        /// The subagents that follow each other, with the thinking between them.
        var subagents: [ChatEvent] = []
        /// The files that the agent gave with a tool since the last message.
        var given: Set<String> = []

        for (index, event) in events.enumerated() {
            if case .subagent = event.kind {
                if subagents.isEmpty {
                    append(&group, to: &rows, isDone: index <= lastReply)
                } else {
                    // Only thinking: a step ends the subagents before it.
                    subagents += group
                    group = []
                }
                subagents.append(event)
            } else if isActivity(event) {
                if case .step = event.kind { appendSubagents(&subagents, to: &rows) }
                group.append(event)
            } else {
                appendSubagents(&subagents, to: &rows)
                append(&group, to: &rows, isDone: index <= lastReply)
                var row = row(for: event, typed: typed[event.id])
                if case .agentReply = event.kind, let reply = replies[event.id] {
                    row.parts = reply.drawnParts
                    row.files = reply.files
                    row.shownAbove = reply.files?.blocks(shownIn: given) ?? []
                    row.fixNote = reply.note
                }
                switch event.kind {
                case .userMessage: given = []
                case .sharedFiles(let shared): given.formUnion(shared.files.map(\.path))
                default: break
                }
                rows.append(row)
            }
            if let messages = placed[index] {
                appendSubagents(&subagents, to: &rows)
                append(&group, to: &rows, isDone: index < lastReply)
                rows += messages.compactMap(row(for:))
            }
        }
        appendSubagents(&subagents, to: &rows)
        append(&group, to: &rows, isDone: false)
        if pending.contains(where: Self.isFixOnItsWay),
            let last = rows.lastIndex(where: {
                if case .reply = $0.content { true } else { false }
            }), rows[last].fixNote != nil
        {
            rows[last].isFixAsked = true
        }
        return rows
    }

    /// The reply says it, so it needs no row. When something goes wrong, the line
    /// shows as each other message.
    private static func isFixOnItsWay(_ message: ChatPendingMessage) -> Bool {
        message.state == .waiting && ChatViewCheckNote.blocks(in: message.text) != nil
    }

    /// Two or more get a header. It stays open until the user closes it: the
    /// agent often writes a reply while they work.
    private func appendSubagents(_ group: inout [ChatEvent], to rows: inout [ChatRow]) {
        defer { group = [] }
        guard let first = group.first else { return }
        let states = group.compactMap { event -> ChatSubagent.State? in
            if case .subagent(let subagent) = event.kind { subagent.state } else { nil }
        }
        var isClosed = false
        if states.count > 1 {
            let id = ChatRow.ID.activity(first.id)
            isClosed =
                groupChoices[id] == false && !group.contains { .event($0.id) == revealed }
            rows.append(
                ChatRow(
                    id: id, date: first.timestamp,
                    content: .subagentGroup(ChatSubagentCounts(states), isClosed: isClosed)))
        }
        if !isClosed { rows += group.map { row(for: $0, isInGroup: states.count > 1) } }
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
    private func visibleEvents(_ replies: [ChatEvent.ID: ChatReadReply]) -> [ChatEvent] {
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
            if case .agentReply(let text) = event.kind {
                guard
                    let shown = replies[event.id]?.text
                        ?? Self.reply(text: text, program: program)?.text
                else { continue }
                visible.append(
                    event.with(kind: .agentReply(text: shown), viewCheck: event.viewCheck))
                continue
            }
            if let callID = Self.callID(of: event.kind) {
                let call = Call(sessionID: event.id.sessionID, callID: callID)
                if let index = steps[call] {
                    // The same call with its result takes the place of the first.
                    let first = visible[index]
                    var kind = event.kind
                    if case .subagent(let new) = kind, case .subagent(let old) = first.kind {
                        kind = .subagent(new.merged(over: old))
                    }
                    visible[index] = ChatEvent(
                        id: first.id, order: first.order, timestamp: first.timestamp, kind: kind)
                    continue
                }
                steps[call] = visible.count
            }
            visible.append(event)
        }
        return visible
    }

    /// A reply as the chat and the board show it. Nil when nothing is left of it
    /// without the text that Codex writes for its own app.
    static func reply(text: String, program: ChatProgram?) -> (text: String, isMarkdown: Bool)? {
        var shown = text
        if program == .codex, let rest = ChatCodexDirectives.removed(from: text) {
            guard !rest.isEmpty else { return nil }
            shown = rest
        }
        return (shown, isMarkdown(shown))
    }

    private static func isMarkdown(_ text: String) -> Bool {
        text.utf8.count <= markdownByteLimit
    }

    private static func callID(of kind: ChatEvent.Kind) -> String? {
        switch kind {
        case .step(let step): step.callID
        case .subagent(let subagent): subagent.callID
        case .backgroundTask(let task): task.callID
        case .sharedFiles(let shared): shared.callID
        default: nil
        }
    }

    /// Shows a thing only when the program is known to record it.
    private func isShown(_ event: ChatEvent, lastTaskList: ChatEvent.ID?) -> Bool {
        switch event.kind {
        case .userMessage, .agentReply, .step, .subagent, .backgroundTask, .sharedFiles,
            .peerMessage, .boardChange, .sessionBoundary, .notice:
            true
        // An empty block tells the user nothing.
        case .thinking(let text):
            text?.allSatisfy(\.isWhitespace) == false
                && (capabilities?.thinking == .text || capabilities?.thinking == .emptyBlocks)
        case .taskList(let tasks):
            capabilities?.taskList == .yes && !tasks.isEmpty && event.id == lastTaskList
        case .compaction: capabilities?.compactionRecord == .yes
        // The header shows them.
        case .usage, .settings, .title: false
        // `ChatViewCorrection` puts it in the reply.
        case .viewCheck: false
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
        let late = pending.filter { ChatDelivery($0.state) != nil && !Self.isFixOnItsWay($0) }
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
                    author: message.author, delivery: $0),
                frame: Self.frame(inLine: message.text), quotes: message.quotes)
        }
    }

    private func row(
        for event: ChatEvent, typed: ChatPendingMessage? = nil, isInGroup: Bool = false
    ) -> ChatRow {
        var content = rowContent(event.kind)
        var quotes: [ChatQuote] = []
        if case .user(let text, let attachments, let author) = content {
            if let typed {
                content = .user(
                    text: typed.displayText, attachments: typed.attachments, author: typed.author)
                quotes = typed.quotes
            } else if let line = ChatQuoteLine.parse(text) {
                // A chat from before this run of Rafu.
                content = .user(text: line.text, attachments: attachments, author: author)
                quotes = line.quotes
            }
        }
        return ChatRow(
            id: .event(event.id), date: event.timestamp, content: content, isInGroup: isInGroup,
            quotes: quotes, folder: event.folder, viewCheck: event.viewCheck)
    }

    private func rowContent(_ kind: ChatEvent.Kind) -> ChatRow.Content {
        switch kind {
        case .userMessage(let text, let attachments):
            userContent(text, attachments: attachments)
        case .agentReply(let text):
            .reply(text: text, isMarkdown: Self.isMarkdown(text))
        case .thinking(let text): .thinking(text: text ?? "")
        case .step(let step): .step(shown(step), result: result(of: step))
        case .subagent(let subagent): .subagent(subagent)
        case .backgroundTask(let task): .backgroundTask(shown(task))
        case .sharedFiles(let shared): .sharedFiles(shared)
        case .taskList(let tasks):
            .tasks(tasks, doneCount: tasks.count { $0.state == .completed })
        case .peerMessage(let message): .peer(message)
        case .boardChange(let change): .boardChange(change)
        case .compaction(let summary):
            .separator(title: "The agent made its context shorter", detail: summary)
        case .sessionBoundary(let change): .separator(title: Self.title(of: change), detail: nil)
        case .notice(let text): .notice(text)
        // `isShown` removes it.
        case .usage, .settings, .title, .viewCheck: .notice("")
        }
    }

    /// A line that names files shows the words of the user and the files. A line
    /// about a frame shows the words with the title, and not the node ID. Any
    /// other line shows in full.
    private func userContent(_ text: String, attachments: [ChatAttachmentRef]) -> ChatRow.Content {
        let line = ChatAttachmentLine.parse(text)
        let words = line?.text ?? text
        return .user(
            text: ChatFrameLine.parse(words)?.text ?? words,
            attachments: line?.attachments ?? attachments)
    }

    private static func frame(inLine line: String) -> CanvasCardID? {
        ChatFrameLine.parse(ChatAttachmentLine.parse(line)?.text ?? line)
            .map { CanvasCardID(rawValue: $0.frameID) }
    }

    /// The step with words that a person can read: `~` for the home folder, and
    /// "Rafu · terminal_create" for a tool of Rafu's own server.
    private func shown(_ step: ChatStep) -> ChatStep {
        ChatStep(
            callID: step.callID, toolName: ChatToolName.shown(step.toolName),
            summary: step.summary.replacing(home + "/", with: "~/"), detail: step.detail,
            result: step.result, isError: step.isError, subagentLabel: step.subagentLabel)
    }

    private func shown(_ task: ChatBackgroundTask) -> ChatBackgroundTask {
        var shown = task
        shown.name = task.name.replacing(home + "/", with: "~/")
        shown.command = task.command?.replacing(home + "/", with: "~/")
        return shown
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

/// Text that Codex writes for its own app; the stored events keep it:
/// - Lines such as `::browser-complete{title="Opened a file"}`. The chat hides
///   them.
/// - `:codex-file-citation{path="/work/a.pdf" purpose="source"}` inside a line. The
///   chat shows the name of the file.
nonisolated enum ChatCodexDirectives {
    private static let citation = ":codex-file-citation{"

    /// `text` without its directives. Nil when it has none. Text in a code fence
    /// or between backticks stays.
    static func removed(from text: String) -> String? {
        guard text.contains("::") || text.contains(citation) else { return nil }
        var isChanged = false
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
            if fence == nil, indent < 4, let named = namingFiles(in: line) {
                kept.append(named[...])
                isChanged = true
                continue
            }
            kept.append(line)
        }
        guard isChanged || kept.count < lines.count else { return nil }
        return kept.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// The line with the name of each cited file. Nil when it has no citation.
    private static func namingFiles(in line: Substring) -> String? {
        guard line.contains(citation) else { return nil }
        var result = ""
        var isChanged = false
        var rest = line
        while let next = rest.firstIndex(where: { $0 == "`" || $0 == ":" }) {
            result += rest[..<next]
            rest = rest[next...]
            if rest.first == "`" {
                // A run of backticks opens code when an equal run closes it.
                let run = rest.prefix { $0 == "`" }
                rest = rest.dropFirst(run.count)
                result += run
                if let end = closing(run.count, in: rest) {
                    result += rest[..<end]
                    rest = rest[end...]
                }
            } else if let match = rest.prefixMatch(
                of: /:codex-file-citation\{((?:[^"}]|"[^"]*")*)\}/),
                let path = match.1.firstMatch(of: /(?:^|\s)path="([^"]+)"/)?.1,
                let name = path.split(separator: "/").last
            {
                // As code, so that no character of the name is a Markdown mark.
                result += name.contains("`") ? String(name) : "`\(name)`"
                rest = rest[match.range.upperBound...]
                isChanged = true
            } else {
                result.append(rest.removeFirst())
            }
        }
        return isChanged ? result + rest : nil
    }

    /// The end of the first run of exactly `count` backticks.
    private static func closing(_ count: Int, in text: Substring) -> String.Index? {
        var rest = text
        while let start = rest.firstIndex(of: "`") {
            let run = rest[start...].prefix { $0 == "`" }
            if run.count == count { return run.endIndex }
            rest = rest[run.endIndex...]
        }
        return nil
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
