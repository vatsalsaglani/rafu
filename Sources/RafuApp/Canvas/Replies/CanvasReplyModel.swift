import Foundation
import RafuCore

/// One reply block of an agent above the message field. In memory only: its text
/// is never saved and never logged.
nonisolated struct CanvasReplyItem: Identifiable, Equatable, Sendable {
    /// The most characters of `line`.
    static let lineLimit = 160

    let id: ChatEvent.ID
    let card: CanvasCardID
    let date: Date
    /// The text as the chat shows it (`ChatRowMapper.reply`).
    let text: String
    let isMarkdown: Bool
    /// The parts of a reply that has a `rafu` block, else empty. `text` then has
    /// each block as its plain lines.
    let parts: [ChatReplyPart]
    /// The clock time of `date`, made one time and not in a view.
    let time: String
    /// The one line of a slip, with no Markdown marks.
    let line: String
    /// The line has all of the text.
    let isLineWhole: Bool
    /// The characters that a person reads. It stops at the longest reading time.
    let characterCount: Int
    /// The messages between agents from the prompt of the user to this reply.
    let peerCount: Int
    /// The newest of these messages, oldest first.
    let peers: [CanvasReplyPeer]
    var isSeen: Bool

    init(
        id: ChatEvent.ID, card: CanvasCardID, date: Date, text: String, isMarkdown: Bool,
        parts: [ChatReplyPart] = [], peerCount: Int = 0, peers: [CanvasReplyPeer] = [],
        isSeen: Bool = false
    ) {
        self.id = id
        self.card = card
        self.date = date
        time = date.formatted(date: .omitted, time: .shortened)
        self.text = text
        self.isMarkdown = isMarkdown
        self.parts = parts
        self.peerCount = peerCount
        self.peers = peers
        self.isSeen = isSeen
        let plain = CanvasReplyText.plain(text, isMarkdown: isMarkdown)
        let isShort = plain.text.count <= Self.lineLimit
        line = isShort ? plain.text : plain.text.prefix(Self.lineLimit - 1) + "…"
        isLineWhole = isShort && plain.isWhole
        characterCount = plain.text.count
    }

    /// This text in the place of `old`, the same reply with a wrong view.
    func corrected(_ old: CanvasReplyItem) -> CanvasReplyItem {
        var item = self
        item.isSeen = old.isSeen
        return item
    }

    var byteCount: Int {
        // The parts are a second copy of the text.
        peers.reduce(text.utf8.count * (parts.isEmpty ? 1 : 2)) { $0 + $1.line.utf8.count }
    }
}

/// A message between the agent of a reply and another agent, as one line.
nonisolated struct CanvasReplyPeer: Equatable, Sendable {
    /// The most messages of one reply that the board keeps.
    static let limit = 20
    static let lineLimit = 320

    /// The agent of the reply sent it.
    let isSent: Bool
    /// The other agent.
    let name: String
    let card: CanvasCardID?
    let line: String

    init(_ message: ChatPeerMessage) {
        isSent = message.direction == .sent
        name = message.peerName
        card = message.peerCardID.map(CanvasCardID.init(rawValue:))
        line = Self.line(of: message.text)
    }

    static func line(of text: String) -> String {
        let text = CanvasReplyText.plain(text, isMarkdown: true)
        let isWhole = text.isWhole && text.text.count <= lineLimit
        return isWhole ? text.text : text.text.prefix(lineLimit - 1) + "…"
    }
}

/// A question of an agent that waits for the user. The answer goes through
/// `AgentRequestStore`, so the model keeps only the key and the kind in words.
nonisolated struct CanvasReplyRequest: Equatable, Sendable {
    let key: UUID
    /// "Run command". Never the command.
    let title: String
    /// The notice about messages that wait. Rafu often delivers them itself a
    /// moment later, and each new message gives the notice a new key.
    var isMessageNotice = false
}

/// A message of the user that Rafu did not type.
nonisolated struct CanvasReplyProblem: Identifiable, Equatable, Sendable {
    let id: ChatPendingMessage.ID
    let reason: String
    var time = ""
}

/// What one object of the stack shows: the replies of one agent, its question, or
/// its problem. A `CanvasReplyPair` has an ID of the same kind.
nonisolated struct CanvasReplyGroup: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable { case reply, question, problem, pair }

    struct ID: Hashable, Sendable {
        let card: CanvasCardID
        let kind: Kind
        /// The second agent of a pair.
        var peer: CanvasCardID?
    }

    /// What only the view can know.
    struct Measure: Equatable, Sendable {
        /// The height of the text of the open sheet, in points.
        var height = 0.0
        /// The sheet has more text than its height.
        var scrolls = false
        /// The slip is too narrow for its one line.
        var isLineCut = false
    }

    let id: ID
    /// Oldest first. Empty for a question and for a problem.
    var items: [CanvasReplyItem] = []
    var request: CanvasReplyRequest?
    /// When the request came into view.
    var shownAt: Date?
    /// The request has its answer. The slip stays a moment, with no buttons.
    var isClosed = false
    var problem: CanvasReplyProblem?
    /// The user keeps it.
    var isPinned = false
    /// The user got it back, so it does not leave by itself.
    var isHeld = false
    /// The height that the open sheet keeps while more replies come below.
    var heightLock: Double?
    var measure: Measure?
    /// The user saw the end of the open sheet.
    var hasReachedEnd = false

    var card: CanvasCardID { id.card }
    var kind: Kind { id.kind }
    var isSeen: Bool { items.allSatisfy(\.isSeen) }
}

/// The one object that shows the replies of a longer absence.
nonisolated struct CanvasReplyDigest: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        let id: CanvasReplyGroup.ID
        let count: Int
        /// The newest reply.
        let line: String
        let time: String
        /// For the messages between two agents: the sender and the receiver.
        var ends: CanvasReplyEnds?
    }

    let rows: [Row]
    var count: Int { rows.reduce(0) { $0 + $1.count } }
}

/// What the stack shows of an agent, next to its replies.
nonisolated struct CanvasReplyAgent: Equatable, Sendable {
    /// The name of the card, to find the agent of a message.
    let name: String
    let cli: ConductorCLIID
    /// Nil when the card has no terminal now.
    let controllerID: UUID?
    let isWorking: Bool
    /// The short name in place of `name`, when the user sees another one.
    var shortName: String?

    var shownName: String { shortName ?? name }
}

nonisolated enum CanvasReplyMode: Hashable, Sendable {
    /// Slips, and one of them can be the open sheet.
    case flow
    /// Slips only. One opens while the pointer is on it.
    case slips
}

// MARK: - No text in a description

extension CanvasReplyItem: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyItem(\(byteCount) bytes)" }
}

extension CanvasReplyPeer: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyPeer(\(line.utf8.count) bytes)" }
}

extension CanvasReplyRequest: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyRequest" }
}

extension CanvasReplyProblem: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyProblem" }
}

extension CanvasReplyGroup: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyGroup(\(kind), \(items.count) items)" }
}

extension CanvasReplyDigest: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyDigest(\(rows.count) agents, \(count) replies)" }
}

extension CanvasReplyDigest.Row: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyDigest.Row(\(count) replies)" }
}

// MARK: - Plain text

/// The words of a reply, for one line and for the reading time.
nonisolated enum CanvasReplyText {
    /// More characters do not change the reading time.
    static let limit = 400

    /// The text as one line. It stops after `limit` characters.
    static func plain(_ text: String, isMarkdown: Bool) -> (text: String, isWhole: Bool) {
        var result = ""
        for line in text.split(whereSeparator: \.isNewline) {
            guard result.count <= limit else { return (result, false) }
            let isLong = line.utf8.count > limit * 16
            let part = isLong ? String(line.prefix(limit * 4)) : String(line)
            let words = (isMarkdown ? withoutMarks(part) : part)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !words.isEmpty { result += (result.isEmpty ? "" : " ") + words }
            if isLong { return (result, false) }
        }
        return (result, true)
    }

    private static func withoutMarks(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespaces)[...]
        // A code fence, a rule, or the line below the head of a table.
        if text.hasPrefix("```") || text.hasPrefix("~~~") { return "" }
        if text.count >= 3, text.allSatisfy({ "|-:=_* ".contains($0) }) { return "" }
        while text.hasPrefix(">") { text = text.dropFirst().drop { $0 == " " } }
        let marks = text.prefix { $0 == "#" }.count
        if (1...6).contains(marks), text.dropFirst(marks).first == " " {
            text = text.dropFirst(marks + 1)
        } else if let first = text.first, "-*+".contains(first), text.dropFirst().first == " " {
            text = text.dropFirst(2)
        }
        for box in ["[ ] ", "[x] ", "[X] "] where text.hasPrefix(box) {
            text = text.dropFirst(box.count)
            break
        }
        if text.hasPrefix("|") { text = text.replacing("|", with: " ")[...] }
        return CanvasNoteMarkdown.plainText(String(text))
    }
}
