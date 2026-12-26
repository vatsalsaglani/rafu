import Foundation
import Observation
import RafuCore

/// One start of an agent from the chat.
nonisolated struct ChatStartRecord: Equatable, Sendable {
    let board: CanvasID
    let cli: ConductorCLIID
    /// The first instruction of the user, so that a failed start does not lose it.
    let instruction: String?
    let startedAt: Date
    /// Why Rafu gave up.
    var giveUpReason: String?
    /// Rafu knows the last conversation and could not continue it. The messages
    /// that wait stay, because the user can still start a new conversation.
    var isResumeFailure = false
    /// The start line with the model or the effort that the user chose for this
    /// start. If it still waits at the next start, that start drops it.
    var chosenLine: String?
}

/// The last start of each agent. In memory only: it holds text of the user, so
/// it is never saved and never logged.
@Observable
@MainActor
final class ChatStartRecords {
    static let shared = ChatStartRecords()
    static let limit = 16
    static let instructionLimit = 500

    private var records: [CanvasCardID: ChatStartRecord] = [:]
    /// The cards whose start did not return yet.
    private var starting: Set<CanvasCardID> = []

    subscript(card: CanvasCardID) -> ChatStartRecord? { records[card] }

    func isStarting(_ card: CanvasCardID) -> Bool { starting.contains(card) }

    func setStarting(_ card: CanvasCardID, _ isStarting: Bool) {
        if isStarting { starting.insert(card) } else { starting.remove(card) }
    }

    func begin(
        _ card: CanvasCardID, on board: CanvasID, cli: ConductorCLIID, instruction: String?,
        chosenLine: String? = nil, now: Date = Date()
    ) {
        let text = (instruction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        records[card] = ChatStartRecord(
            board: board, cli: cli,
            instruction: text.isEmpty ? nil : String(text.prefix(Self.instructionLimit)),
            startedAt: now, chosenLine: chosenLine)
        while records.count > Self.limit,
            let oldest = records.min(by: { $0.value.startedAt < $1.value.startedAt })
        {
            records[oldest.key] = nil
        }
    }

    func giveUp(_ card: CanvasCardID, reason: String, isResumeFailure: Bool = false) {
        records[card]?.giveUpReason = reason
        records[card]?.isResumeFailure = isResumeFailure
    }

    /// Forgets the cards that are no longer on `board`.
    func prune(_ board: CanvasBoardState) {
        let present = Set(board.cards.map(\.id))
        let gone = records.filter { $0.value.board == board.id && !present.contains($0.key) }
        for card in gone.keys { records[card] = nil }
    }
}
