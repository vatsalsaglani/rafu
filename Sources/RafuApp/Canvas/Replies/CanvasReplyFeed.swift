import Foundation
import RafuCore

/// Finds the new replies to the user in the conversation of one agent. Pure.
///
/// A reply to the user is a reply of an agent that the user addressed since the
/// app started, also when the message of another agent started the turn. The
/// session file does not name the author of a prompt, so it comes from the lines
/// that Rafu typed (`ChatPendingMessage.author`), as in the rows of the chat. A
/// received message is a `peerMessage` and never a prompt. A subagent is a
/// `subagent` event, so its text never comes here.
nonisolated struct CanvasReplyReader: Equatable, Sendable {
    /// A reply before this time is not news.
    let firstLook: Date
    /// A prompt before this time does not address the agent.
    let appStart: Date
    private(set) var isAddressed = false

    private var lastOrder: UInt64?
    /// The last line of each session that was read. A session that its source
    /// sends again gets other `order` values, but the same lines.
    private var lastLines: [String: UInt64] = [:]
    /// The newest reply that was given, while the agent can still correct a view in
    /// it, and the correction that it had.
    private var last: Given?

    private struct Given: Equatable {
        let id: ChatEvent.ID
        var check: ChatViewCheckState?
    }

    init(firstLook: Date, appStart: Date) {
        self.firstLook = firstLook
        self.appStart = appStart
    }

    /// Another object holds the conversation now, and its `order` starts again.
    mutating func conversationChanged() { lastOrder = nil }

    /// The replies since the last call. A reply that got a corrected view comes one
    /// more time, with the same id.
    mutating func read(
        _ events: [ChatEvent], pending: [ChatPendingMessage], program: ChatProgram?,
        card: CanvasCardID, now: Date
    ) -> [CanvasReplyItem] {
        let start = lastOrder.flatMap { last in
            events.lastIndex { $0.order <= last }.map { $0 + 1 }
        }
        let added = events[(start ?? 0)...]
        let authors = Self.authors(pending)
        var items: [CanvasReplyItem] = []
        if let last, let index = events.lastIndex(where: { $0.id == last.id }),
            case .corrected? = events[index].viewCheck, events[index].viewCheck != last.check
        {
            self.last?.check = events[index].viewCheck
            if let item = item(index, in: events, authors, program, card, now) {
                items.append(item)
            }
        }
        guard let newest = added.last else { return items }
        lastOrder = max(lastOrder ?? 0, newest.order)

        let known = lastLines
        /// The first line that Rafu typed, for a new session with no times.
        var typedOrders: [String: UInt64] = [:]
        for event in added where authors[event.id] != nil {
            typedOrders[event.id.sessionID] = typedOrders[event.id.sessionID] ?? event.order
        }
        func isAfter(_ date: Date, _ event: ChatEvent) -> Bool {
            if let timestamp = event.timestamp { return timestamp >= date }
            // Grok Build records no time. What Rafu finds in the file at the first
            // look can be old, but not what follows a line that Rafu typed.
            if known[event.id.sessionID] != nil { return true }
            return typedOrders[event.id.sessionID].map { $0 <= event.order } ?? false
        }

        for index in added.indices {
            let event = added[index]
            switch event.kind {
            case .userMessage, .agentReply: break
            default: continue
            }
            let session = event.id.sessionID
            if let line = known[session], event.id.line <= line { continue }
            lastLines[session] = max(lastLines[session] ?? 0, event.id.line)
            if Self.isPromptOfUser(event, authors) {
                if isAfter(appStart, event) { isAddressed = true }
            } else if isAddressed, isAfter(firstLook, event),
                let item = item(index, in: events, authors, program, card, now)
            {
                items.append(item)
                last = Given(id: event.id, check: event.viewCheck)
            }
        }
        return items
    }

    /// Nil when the event is no reply with a text for the user.
    private func item(
        _ index: Int, in events: [ChatEvent],
        _ authors: [ChatEvent.ID: ChatPendingMessage.Author], _ program: ChatProgram?,
        _ card: CanvasCardID, _ now: Date
    ) -> CanvasReplyItem? {
        let event = events[index]
        guard case .agentReply(let text) = event.kind,
            let reply = ChatRowMapper.reply(text: text, program: program)
        else { return nil }
        let peers = Self.peers(before: index, in: events, authors)
        // One new reply at a time, and only one that can have a block.
        let parts =
            ChatReadReply.canHaveBlock(text)
            ? ChatReadReply(source: text, program: program).drawnParts : []
        return CanvasReplyItem(
            id: event.id, card: card, date: event.timestamp ?? now,
            text: parts.isEmpty ? reply.text : parts.plainText,
            isMarkdown: reply.isMarkdown, parts: parts, peerCount: peers.count,
            peers: peers.prefix(CanvasReplyPeer.limit).reversed().map(CanvasReplyPeer.init))
    }

    // MARK: Who wrote a prompt

    private static func authors(
        _ pending: [ChatPendingMessage]
    ) -> [ChatEvent.ID: ChatPendingMessage.Author] {
        var authors: [ChatEvent.ID: ChatPendingMessage.Author] = [:]
        for message in pending {
            if case .recorded(let id) = message.state { authors[id] = message.author }
        }
        return authors
    }

    static func isPromptOfUser(
        _ event: ChatEvent, _ authors: [ChatEvent.ID: ChatPendingMessage.Author]
    ) -> Bool {
        guard case .userMessage(let text, _) = event.kind else { return false }
        if case .agent = authors[event.id] { return false }
        return !isLineOfRafu(text)
    }

    /// The fixed lines that tell an agent that messages wait. The session file has
    /// them as prompts, and nobody wrote them.
    private static let linesOfRafu: [String] =
        [RafuAppIdentity.release, .lightning]
        .map(AntigravityToolServerConfiguration.entryName(for:)).flatMap {
            [
                AntigravityMessageNote.typedLine(entryName: $0),
                AntigravityMessageNote.noteText(entryName: $0),
                GrokMessageNote.typedLine(entryName: $0), GrokMessageNote.noteText(entryName: $0),
            ]
        } + [AntigravityMessageNote.armText]

    static func isLineOfRafu(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The end of a turn can add a second sentence.
        return linesOfRafu.contains { text.hasPrefix($0) }
    }

    /// The messages between agents after the last prompt of the user, newest first.
    private static func peers(
        before index: Int, in events: [ChatEvent],
        _ authors: [ChatEvent.ID: ChatPendingMessage.Author]
    ) -> [ChatPeerMessage] {
        var messages: [ChatPeerMessage] = []
        for event in events[..<index].reversed() {
            if case .peerMessage(let message) = event.kind { messages.append(message) }
            if isPromptOfUser(event, authors) { break }
        }
        return messages
    }

    /// The events that the conversation counts as not read: the newest `count`
    /// replies and received messages.
    static func unread(_ events: [ChatEvent], count: Int) -> Set<ChatEvent.ID> {
        guard count > 0 else { return [] }
        var ids: Set<ChatEvent.ID> = []
        for event in events.reversed() {
            switch event.kind {
            case .agentReply: ids.insert(event.id)
            case .peerMessage(let message) where message.direction == .received:
                ids.insert(event.id)
            default: continue
            }
            if ids.count == count { break }
        }
        return ids
    }
}

extension CanvasReplyReader: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyReader(isAddressed: \(isAddressed))" }
}

/// What the agents of one board say now. It reads observable values only, so
/// `LiveActivityObservation` can call it.
@MainActor
struct CanvasReplyFeed {
    struct Agent {
        let card: CanvasCardID
        let shown: CanvasReplyAgent
        let program: ChatProgram?
        /// Nil until the store asked for the conversation.
        let conversation: Conversation?
        let request: CanvasReplyRequest?
        /// Its messages with other agents, as the bridge saw them.
        var messages: [ChatPeerLogEntry] = []
    }

    struct Conversation {
        let events: [ChatEvent]
        let pending: [ChatPendingMessage]
        let unreadCount: Int

        /// The messages of the user that Rafu did not type.
        var problems: [CanvasReplyProblem] {
            pending.compactMap { message in
                guard case .notSent(let reason) = message.state, message.author == .user else {
                    return nil
                }
                return CanvasReplyProblem(
                    id: message.id, reason: reason,
                    time: message.sentAt.formatted(date: .omitted, time: .shortened))
            }
        }
    }

    struct Reading {
        var agents: [Agent] = []
        var keyboardCard: CanvasCardID?
        /// The change count of the messages between agents.
        var messageRevision: UInt64?
        /// Read here, so that the store looks again when the chat parts install.
        var hasProvider = false
    }

    let services: EnsembleChatServices
    let requests: AgentRequestStore

    func read(
        _ board: CanvasBoardState, _ session: WorkspaceSession,
        _ conversations: [CanvasCardID: any ChatConversationViewing]
    ) -> Reading {
        let entries = services.directory?.agents(on: board, session: session) ?? []
        return Reading(
            agents: entries.map { agent($0, conversations[$0.id]) },
            keyboardCard: board.contentIsActive ? board.focusedCardID : nil,
            messageRevision: services.peerLog?.revision,
            hasProvider: services.conversations != nil)
    }

    private func agent(
        _ entry: ChatAgentEntry, _ conversation: (any ChatConversationViewing)?
    ) -> Agent {
        var entry = entry
        entry.conversationTitle = conversation?.title
        let request = entry.controllerID.flatMap(requests.current(for:)).map {
            let isMessageNotice = AntigravityMessageNudge.isMessageNotice($0)
            return CanvasReplyRequest(
                key: $0.key,
                title: isMessageNotice
                    ? "Ensemble messages wait" : CompanionRequestPresentation.title(for: $0),
                isMessageNotice: isMessageNotice)
        }
        return Agent(
            card: entry.id,
            shown: CanvasReplyAgent(
                name: entry.name, cli: entry.cli, controllerID: entry.controllerID,
                isWorking: entry.status == .working,
                shortName: ChatAgentText.shortName(entry)),
            program: entry.program,
            conversation: conversation.map {
                Conversation(
                    events: $0.events, pending: $0.pending, unreadCount: $0.unreadCount)
            },
            request: request,
            messages: entry.controllerID.flatMap { services.peerLog?.entries(controllerID: $0) }
                ?? [])
    }
}

/// Finds the new messages between the agents of a board. The bridge gives a
/// message the same id at both ends, so it comes one time, and it knows no message
/// of an earlier run: a session that an agent resumes brings no old one.
nonisolated struct CanvasReplyMessageReader: Equatable, Sendable {
    private var known: Set<UUID> = []
    private var revision: UInt64?

    @MainActor
    mutating func read(_ reading: CanvasReplyFeed.Reading) -> [CanvasReplyMessage] {
        guard reading.messageRevision != revision else { return [] }
        revision = reading.messageRevision
        var ids: Set<UUID> = []
        var new: [CanvasReplyMessage] = []
        for agent in reading.agents {
            // A message that waits for its agent did not reach anybody yet.
            for entry in agent.messages where entry.message.state == .delivered {
                guard ids.insert(entry.id).inserted, !known.contains(entry.id) else { continue }
                let isSent = entry.message.direction == .sent
                new.append(
                    CanvasReplyMessage(
                        id: entry.id, from: isSent ? agent.card : entry.peerCardID,
                        to: isSent ? entry.peerCardID : agent.card, date: entry.date,
                        text: entry.message.text))
            }
        }
        known = ids
        return new.sorted { $0.date < $1.date }
    }
}

extension CanvasReplyFeed.Agent: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyFeed.Agent" }
}

extension CanvasReplyFeed.Conversation: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyFeed.Conversation(\(events.count) events)" }
}
