import Foundation

extension ChatViewLimits {
    // The limits of one rich view. The app gives the last three to the validator.
    public static let specBytes = 32 * 1_024
    public static let specElements = 80
    public static let specDepth = 8
    public static let repeatRows = 100
    /// The changes of one view that the chat draws in each second.
    public static let drawnChangesPerSecond = 4
}

/// The terminal of a view. The caller of the store takes it from the terminal
/// that made the tool call, or that wrote the reply. It is never an argument of
/// an agent.
public struct ChatViewPlace: Hashable, Sendable {
    public let board: UUID
    public let card: UUID

    public init(board: UUID, card: UUID) {
        self.board = board
        self.card = card
    }
}

/// The one copy that Rafu keeps of a rich view. Only the app writes it, after
/// validation, so the copy is the proof that Rafu accepted the tool call.
public struct ChatViewEnvelope: Codable, Equatable, Sendable {
    public let name: ChatViewName
    public let board: UUID
    public let card: UUID
    /// The session id of the program. Nil until Rafu knows it: the first reply
    /// that names the view gives it.
    public internal(set) var session: String?
    public let title: String
    /// The version of the catalog that accepted `spec`.
    public internal(set) var catalogVersion: String
    /// 1 for a new view, and one more for each change.
    public internal(set) var revision: Int
    public let createdAt: Date
    public internal(set) var changedAt: Date
    /// The spec as canonical JSON text. The app must validate it again before it
    /// draws it.
    public internal(set) var spec: String
    /// True while the agent can change the view. It is not in the file: a file
    /// cannot open a view, and each view is closed after a restart.
    public internal(set) var isOpen = false

    private enum CodingKeys: String, CodingKey {
        case name, board, card, session, title, catalogVersion, revision, createdAt, changedAt
        case spec
    }

    public var place: ChatViewPlace { ChatViewPlace(board: board, card: card) }

    /// Why a title is not permitted. The title goes into the draft of an answer,
    /// so it also names no agent.
    public static func titleProblem(_ title: String) -> String? {
        if title.unicodeScalars.allSatisfy(\.properties.isWhitespace) { return "it is empty" }
        if title.utf8.count > ChatViewLimits.titleBytes {
            return "it has more than \(ChatViewLimits.titleBytes) bytes"
        }
        if ChatViewParser.hasForbiddenCharacter(title) { return "it has a control character" }
        if ChatMentionNames.hasName(in: title) { return "it has an @name" }
        if ChatMentionNames.hasFilePath(in: title) { return "it has an @ before a path" }
        return nil
    }

    static func isPlainWord(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 200 && !ChatViewParser.hasForbiddenCharacter(text)
    }

    /// The rules for a value from the disk, which is untrusted.
    func isValid(maximumChanges: Int) -> Bool {
        Self.titleProblem(title) == nil && Self.isPlainWord(catalogVersion)
            && session.map(Self.isPlainWord) ?? true
            && (1...maximumChanges + 1).contains(revision)
            && CanvasAgentViewSpec.isValid(spec, limits: .reply)
    }
}

extension ChatViewEnvelope: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatViewEnvelope(\(name), change \(revision), \(spec.utf8.count) bytes)"
    }
}
