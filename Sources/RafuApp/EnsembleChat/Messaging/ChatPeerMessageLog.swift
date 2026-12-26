import Foundation
import Observation
import RafuCore

/// The messages between agents, for each terminal, as `CanvasLiveBridge` sees
/// them. Memory only, with hard limits: never saved and never in a system log.
@Observable
@MainActor
final class ChatPeerMessageLog: ChatPeerLogProviding {
    static let entryLimit = 200
    static let byteLimit = 1_024 * 1_024

    /// One end of a message.
    struct Party {
        let controllerID: UUID
        let cardID: CanvasCardID
        /// The mention with "@", or the peer id when there is no plain mention.
        let name: String
        /// False for a terminal that is gone: it gets no entry.
        var keepsLog = true
    }

    private(set) var revision: UInt64 = 0
    @ObservationIgnored private var logs: [UUID: [ChatPeerLogEntry]] = [:]

    func entries(controllerID: UUID) -> [ChatPeerLogEntry] {
        _ = revision
        return logs[controllerID] ?? []
    }

    /// Adds the message to the log of each end. An entry with the same id keeps
    /// its place and date, and gets the new state.
    func record(
        id: UUID, date: Date, text: String, state: ChatPeerMessage.State, from: Party, to: Party
    ) {
        add(id, date, text, state, .sent, owner: from, peer: to)
        add(id, date, text, state, .received, owner: to, peer: from)
        revision &+= 1
    }

    /// Removes messages that were held and never delivered.
    func discard(_ ids: Set<UUID>) {
        for (controllerID, entries) in logs {
            let kept = entries.filter { !ids.contains($0.id) }
            logs[controllerID] = kept.isEmpty ? nil : kept
        }
        revision &+= 1
    }

    func clear(controllerID: UUID) {
        guard logs.removeValue(forKey: controllerID) != nil else { return }
        revision &+= 1
    }

    private func add(
        _ id: UUID, _ date: Date, _ text: String, _ state: ChatPeerMessage.State,
        _ direction: ChatPeerMessage.Direction, owner: Party, peer: Party
    ) {
        guard owner.keepsLog else { return }
        var entries = logs[owner.controllerID] ?? []
        let index = entries.firstIndex { $0.id == id }
        let entry = ChatPeerLogEntry(
            id: id, date: index.map { entries[$0].date } ?? date, peerCardID: peer.cardID,
            message: ChatPeerMessage(
                direction: direction, peerName: peer.name, text: text, state: state,
                form: .bridgeLog))
        if let index {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        var bytes = entries.reduce(0) { $0 + Self.byteCount($1) }
        while entries.count > Self.entryLimit || bytes > Self.byteLimit, !entries.isEmpty {
            bytes -= Self.byteCount(entries.removeFirst())
        }
        logs[owner.controllerID] = entries.isEmpty ? nil : entries
    }

    private static func byteCount(_ entry: ChatPeerLogEntry) -> Int {
        entry.message.text.utf8.count + entry.message.peerName.utf8.count
    }
}
