import Foundation
import RafuCore

/// What the reader needs to find the pictures of a reply and to read their sizes.
nonisolated struct ChatReplyPlace: Sendable {
    /// The primary folder of the workspace, for a relative path.
    let root: String?
    let places: ChatSharedFilePlaces
}

/// A reply of an agent whose `rafu` blocks and pictures were read. In memory only.
nonisolated struct ChatReadReply: Equatable, Sendable {
    /// The text in the session file and its program. The parts are right for
    /// only these two.
    let source: String
    let program: ChatProgram?
    /// The text that the chat shows with the views off.
    let text: String
    let parts: [ChatReplyPart]
    /// The files that the reply shows. Nil when it shows none.
    let files: ChatReplyFiles?
    /// What to tell the agent about the blocks that Rafu cannot draw. Nil when there
    /// is none.
    let note: String?
    /// Only for a reply that names files.
    private let root: String?

    /// - Parameters:
    ///   - place: Nil for a place that shows no pictures: the board.
    ///   - before: The same reply when it was shorter. Its pictures keep their sizes,
    ///     so that no height changes.
    init(
        source: String, program: ChatProgram?, place: ChatReplyPlace? = nil,
        before: ChatReplyFiles? = nil
    ) {
        self.source = source
        self.program = program
        // The lines that Codex writes for its own app go before the blocks are read.
        text = ChatRowMapper.reply(text: source, program: program)?.text ?? source
        let parts = ChatReplySplitter.parts(of: text)
        let isWrong = parts.contains { if case .notAView = $0 { true } else { false } }
        note = isWrong ? ChatViewCheckNote.text(for: text) : nil
        root = Self.canHaveFiles(source) ? place?.root : nil
        guard let place,
            let read = ChatReplyFiles.read(
                parts, root: place.root, home: place.places.home)
        else {
            self.parts = parts
            files = nil
            return
        }
        self.parts = read.parts
        let known = Dictionary(
            (before?.shared.files ?? []).map { ($0.path, $0) },
            uniquingKeysWith: { first, _ in first })
        files = read.files.sized { file in
            if let old = known[file.path] {
                return old.width.flatMap { width in old.height.map { (width, $0) } }
            }
            return ChatSharedDecoder.pixelSize(
                ChatSharedFileRequest(file: file, places: place.places, isGranted: false))
        }
    }

    func isFor(_ source: String, _ program: ChatProgram?, root: String? = nil) -> Bool {
        // The same storage compares in one step.
        self.program == program && self.source == source
            && (self.root == root || !Self.canHaveFiles(source))
    }

    /// The parts for a row. Empty when the reply is only text.
    var drawnParts: [ChatReplyPart] {
        if files == nil, parts.count == 1, case .text = parts[0] { return [] }
        return parts
    }

    /// The parts are a second copy of the text.
    var byteCount: Int { source.utf8.count * 2 }

    private static func canHaveFiles(_ text: String) -> Bool {
        ChatReplyPictures.canHavePicture(text)
            // The reader permits more forms of the first line than this knows, so each
            // block with the word counts.
            || text.contains("```rafu") && text.localizedCaseInsensitiveContains("show")
    }

    /// The searches that a reply with no block and no picture costs.
    static func mustRead(_ text: String) -> Bool {
        canHaveBlock(text)
            || text.utf8.count <= ChatViewLimits.replyBytes
                && ChatReplyPictures.canHavePicture(text)
    }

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

    func reply(
        _ id: ChatEvent.ID, _ source: String, _ program: ChatProgram?, root: String? = nil
    ) -> ChatReadReply? {
        guard let index = entries.lastIndex(where: { $0.id == id }),
            entries[index].reply.isFor(source, program, root: root)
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

/// Reads the blocks and the sizes of the pictures in the replies of the
/// conversation on the screen, away from the main actor. It knows which replies have none, so each reply is
/// searched one time.
@MainActor
final class ChatReplyReader {
    struct Request: Sendable {
        let id: ChatEvent.ID
        let source: String
        let program: ChatProgram?
        var place: ChatReplyPlace?
        var before: ChatReplyFiles?
    }

    /// The replies with a block or a picture, only of the events on the screen.
    private(set) var replies: [ChatEvent.ID: ChatReadReply] = [:]
    private var plain: [ChatEvent.ID: String] = [:]
    private var reading: Task<Void, Never>?

    /// Calls `show` when all blocks in `events` are read: at once when none is
    /// new. A later call takes the place of one that still reads.
    ///
    /// - Parameter place: Gets the session ID of a reply.
    func read(
        _ events: [ChatEvent], program: ChatProgram?, cache: ChatReadReplyCache,
        place: ((String) -> ChatReplyPlace)? = nil,
        show: @escaping ([ChatEvent.ID: ChatReadReply]) -> Void
    ) {
        reading?.cancel()
        reading = nil
        let requests = unread(in: events, program: program, cache: cache, place: place)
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
    func unread(
        in events: [ChatEvent], program: ChatProgram?, cache: ChatReadReplyCache,
        place: ((String) -> ChatReplyPlace)? = nil
    ) -> [Request] {
        var requests: [Request] = []
        var replies: [ChatEvent.ID: ChatReadReply] = [:]
        var plain: [ChatEvent.ID: String] = [:]
        for event in events {
            guard case .agentReply(let source) = event.kind else { continue }
            let id = event.id
            if self.plain[id] == source {
                plain[id] = source
            } else if !ChatReadReply.mustRead(source) {
                plain[id] = source
            } else {
                let place = place?(id.sessionID)
                let old = self.replies[id]
                if let old, old.isFor(source, program, root: place?.root) {
                    replies[id] = old
                } else if let reply = cache.reply(id, source, program, root: place?.root) {
                    replies[id] = reply
                } else {
                    requests.append(
                        Request(
                            id: id, source: source, program: program, place: place,
                            before: old?.files))
                }
            }
        }
        self.replies = replies
        self.plain = plain
        return requests
    }

    @concurrent nonisolated static func read(_ requests: [Request]) async -> [ChatReadReply] {
        requests.map {
            ChatReadReply(
                source: $0.source, program: $0.program, place: $0.place, before: $0.before)
        }
    }
}
