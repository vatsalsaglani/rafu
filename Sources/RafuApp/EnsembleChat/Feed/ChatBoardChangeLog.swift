import Foundation
import Observation
import RafuCore

/// The diagrams that agents asked for, for each terminal, as Rafu did them.
/// Memory only, with hard limits: counts, names and IDs, never the spec of a
/// diagram. Never saved and never in a system log.
@Observable
@MainActor
final class ChatBoardChangeLog {
    static let shared = ChatBoardChangeLog()
    static let entryLimit = 50
    static let terminalLimit = 64

    nonisolated struct Entry: Identifiable, Equatable, Sendable {
        let date: Date
        var change: ChatBoardChange
        var id: UUID { change.id }
    }

    /// The board right after its newest diagram. The arrays are the ones that
    /// the board and its Undo steps hold, so this is no second copy.
    private struct Undoable {
        let id: ChatBoardChange.ID
        let controllerID: UUID
        let gate: CanvasAgentUndoGate
    }

    private(set) var revision: UInt64 = 0
    @ObservationIgnored private var logs: [UUID: [Entry]] = [:]
    @ObservationIgnored private var undoable: [CanvasID: Undoable] = [:]

    func entries(controllerID: UUID) -> [Entry] {
        _ = revision
        return logs[controllerID] ?? []
    }

    func clear(controllerID: UUID) {
        undoable = undoable.filter { $0.value.controllerID != controllerID }
        guard logs.removeValue(forKey: controllerID) != nil else { return }
        revision &+= 1
    }

    // MARK: Writing

    /// A `diagram_build` that Rafu did not run.
    func noteRefused(
        _ call: CanvasAgentToolCall, _ outcome: ChatBoardChange.Outcome, controllerID: UUID,
        now: Date = Date()
    ) {
        guard call.tool == .diagramBuild else { return }
        add(change(call, outcome, place: place(of: call), frame: nil), controllerID, now)
    }

    /// A `diagram_build` that ran. The counts come from the board, before and
    /// after.
    func noteRun(
        _ call: CanvasAgentToolCall, response: CanvasBridgeResponse, caller: CanvasAgentCaller,
        before: CanvasAgentProvenanceStore.Before, now: Date = Date()
    ) {
        // A voice call has no terminal, so no chat shows it.
        guard call.tool == .diagramBuild, caller.provider != CanvasAgentCaller.voiceProvider
        else { return }
        if let error = response.error {
            let outcome: ChatBoardChange.Outcome =
                error == CanvasAgentPolicy.offMessage ? .blocked : .failed(reason: error)
            noteRefused(call, outcome, controllerID: caller.controllerID, now: now)
            return
        }
        let board = caller.board
        let oldCards = Set(before.cards.map(\.id))
        let oldLinks = Set(before.connections.map(\.id))
        let nodes = board.cards.filter {
            !oldCards.contains($0.id) && $0.content.diagramFrame == nil
        }
        let links = board.connections.count { !oldLinks.contains($0.id) }
        var place = place(of: call)
        if place == .filledFrame, Self.hasDiagram(call.frameID, in: before.cards) {
            place = .changedFrame
        }
        let frame = response.toolResult?.nodeID.flatMap(UUID.init(uuidString:))
        let change = change(
            call, .built(nodeIDs: nodes.map(\.id.rawValue), links: links), place: place,
            frame: frame)
        undoable[board.id] = Undoable(
            id: change.id, controllerID: caller.controllerID,
            gate: CanvasAgentUndoGate(
                boardID: board.id, cards: board.cards, connections: board.connections))
        add(change, caller.controllerID, now)
    }

    /// The frame has an icon, so new nodes add to a diagram and do not start one.
    static func hasDiagram(_ frameID: String?, in cards: [CanvasCard]) -> Bool {
        guard let id = frameID.flatMap(UUID.init(uuidString:)),
            let frame = cards.first(where: { $0.id.rawValue == id })?.content.diagramFrame
        else { return false }
        let members = Set(frame.memberIDs)
        return cards.contains {
            members.contains($0.id) && $0.content.diagramServiceIcon != nil
        }
    }

    private func place(of call: CanvasAgentToolCall) -> ChatBoardChange.Place {
        if call.frameID != nil { return .filledFrame }
        return call.diagram?.frame == nil ? .board : .newFrame
    }

    private func change(
        _ call: CanvasAgentToolCall, _ outcome: ChatBoardChange.Outcome,
        place: ChatBoardChange.Place, frame: UUID?
    ) -> ChatBoardChange {
        ChatBoardChange(
            place: place, frameID: frame ?? call.frameID.flatMap(UUID.init(uuidString:)),
            title: call.frameID == nil ? call.diagram?.frame : call.frameTitle, outcome: outcome)
    }

    private func add(_ change: ChatBoardChange, _ controllerID: UUID, _ date: Date) {
        logs[controllerID, default: []].append(Entry(date: date, change: change))
        if logs[controllerID, default: []].count > Self.entryLimit {
            logs[controllerID]?.removeFirst()
        }
        while logs.count > Self.terminalLimit,
            let oldest = logs.min(by: {
                ($0.value.last?.date ?? .distantPast) < ($1.value.last?.date ?? .distantPast)
            })?.key
        {
            logs[oldest] = nil
        }
        revision &+= 1
    }

    // MARK: Undo

    /// True only while the board is as it was right after this diagram, so that
    /// Undo never takes back another edit.
    func canUndo(_ id: ChatBoardChange.ID, on board: CanvasBoardState) -> Bool {
        _ = revision
        guard let last = undoable[board.id], last.id == id, board.canUndo else { return false }
        return last.gate.allows(cards: board.cards, connections: board.connections)
    }

    func undo(_ id: ChatBoardChange.ID, on board: CanvasBoardState) {
        guard canUndo(id, on: board) else { return }
        board.performUndo()
        for controllerID in logs.keys {
            guard let index = logs[controllerID]?.firstIndex(where: { $0.id == id }) else {
                continue
            }
            logs[controllerID]?[index].change.isUndone = true
        }
        revision &+= 1
    }
}
