import Foundation
import RafuCore

/// A reply of an agent whose `rafu` blocks were read. In memory only.
nonisolated struct ChatReadReply: Equatable, Sendable {
    /// The text in the session file and its program. The parts are right for
    /// only these two.
    let source: String
    let program: ChatProgram?
    /// The text that the chat shows with the views off.
    let text: String
    let parts: [ChatReplyPart]

    init(source: String, program: ChatProgram?) {
        self.source = source
        self.program = program
        // The lines that Codex writes for its own app go before the blocks are read.
        text = ChatRowMapper.reply(text: source, program: program)?.text ?? source
        parts = ChatReplySplitter.parts(of: text)
    }

    func isFor(_ source: String, _ program: ChatProgram?) -> Bool {
        // The same storage compares in one step.
        self.program == program && self.source == source
    }

    /// The parts for a row. Empty when the reply is only text.
    var drawnParts: [ChatReplyPart] {
        if parts.count == 1, case .text = parts[0] { return [] }
        return parts
    }

    /// The parts are a second copy of the text.
    var byteCount: Int { source.utf8.count * 2 }

    /// The one search that a reply with no block costs: false when it cannot
    /// have a block.
    static func canHaveBlock(_ text: String) -> Bool {
        guard text.utf8.count <= ChatViewLimits.replyBytes else { return false }
        let mark = "```rafu"
        return text.utf8.withContiguousStorageIfAvailable { bytes in
            mark.utf8.withContiguousStorageIfAvailable { mark in
                memmem(bytes.baseAddress, bytes.count, mark.baseAddress, mark.count) != nil
            }
        }.flatMap { $0 } ?? text.contains(mark)
    }
}

extension ChatReadReply: ChatRedactedDescription {
    var redactedSummary: String { "ChatReadReply(\(parts.count) parts)" }
}

/// The replies with views that one window read last, so that a change to
/// another agent and back reads nothing again. A conversation on the screen
/// keeps its own replies in its rows.
@MainActor
final class ChatReadReplyCache {
    nonisolated static let replyLimit = 32
    nonisolated static let byteLimit = 256 * 1_024

    /// The last one is the newest.
    private var entries: [(id: ChatEvent.ID, reply: ChatReadReply)] = []

    var count: Int { entries.count }
    var byteCount: Int { entries.reduce(0) { $0 + $1.reply.byteCount } }

    func reply(_ id: ChatEvent.ID, _ source: String, _ program: ChatProgram?) -> ChatReadReply? {
        guard let index = entries.lastIndex(where: { $0.id == id }),
            entries[index].reply.isFor(source, program)
        else { return nil }
        entries.append(entries.remove(at: index))
        return entries.last?.reply
    }

    func add(_ reply: ChatReadReply, for id: ChatEvent.ID) {
        entries.removeAll { $0.id == id }
        entries.append((id, reply))
        var bytes = byteCount
        while entries.count > Self.replyLimit || bytes > Self.byteLimit {
            bytes -= entries.removeFirst().reply.byteCount
        }
    }
}

/// Reads the blocks in the replies of the conversation on the screen, away
/// from the main actor. It knows which replies have none, so each reply is
/// searched one time.
@MainActor
final class ChatReplyReader {
    struct Request: Sendable {
        let id: ChatEvent.ID
        let source: String
        let program: ChatProgram?
    }

    /// The replies with a block, only of the events on the screen.
    private(set) var replies: [ChatEvent.ID: ChatReadReply] = [:]
    private var plain: [ChatEvent.ID: String] = [:]
    private var reading: Task<Void, Never>?

    /// Calls `show` when all blocks in `events` are read: at once when none is
    /// new. A later call takes the place of one that still reads.
    func read(
        _ events: [ChatEvent], program: ChatProgram?, cache: ChatReadReplyCache,
        show: @escaping ([ChatEvent.ID: ChatReadReply]) -> Void
    ) {
        reading?.cancel()
        reading = nil
        let requests = unread(in: events, program: program, cache: cache)
        guard !requests.isEmpty else { return show(replies) }
        reading = Task {
            let new = await Self.read(requests)
            // Also when a later call waits: it then has less to read.
            for (request, reply) in zip(requests, new) {
                replies[request.id] = reply
                cache.add(reply, for: request.id)
            }
            if !Task.isCancelled { show(replies) }
        }
    }

    /// The replies that have to be read. It forgets the events that are gone.
    func unread(in events: [ChatEvent], program: ChatProgram?, cache: ChatReadReplyCache)
        -> [Request]
    {
        var requests: [Request] = []
        var replies: [ChatEvent.ID: ChatReadReply] = [:]
        var plain: [ChatEvent.ID: String] = [:]
        for event in events {
            guard case .agentReply(let source) = event.kind else { continue }
            let id = event.id
            if self.plain[id] == source {
                plain[id] = source
            } else if let reply = self.replies[id], reply.isFor(source, program) {
                replies[id] = reply
            } else if !ChatReadReply.canHaveBlock(source) {
                plain[id] = source
            } else if let reply = cache.reply(id, source, program) {
                replies[id] = reply
            } else {
                requests.append(Request(id: id, source: source, program: program))
            }
        }
        self.replies = replies
        self.plain = plain
        return requests
    }

    @concurrent nonisolated static func read(_ requests: [Request]) async -> [ChatReadReply] {
        requests.map { ChatReadReply(source: $0.source, program: $0.program) }
    }
}
