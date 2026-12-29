import Foundation
import RafuCore

/// The live conversations of the app, one for each agent card that a chat
/// asked for. A conversation ends when no open window has its card.
@MainActor
final class ChatLiveConversations: ChatConversationProviding {
    typealias Locate = @MainActor (CanvasID, CanvasCardID) -> ChatCardPlace

    private struct Key: Hashable {
        let board: CanvasID
        let card: CanvasCardID
    }

    private struct Entry {
        let coordinator: ChatFeedCoordinator
        /// The card can come into view a moment after the first request.
        var wasOnBoard = false
        var bridgeState: LogState?
        var boardState: LogState?
        /// The typed prompts that the conversation has.
        var promptIDs: Set<UUID> = []
    }

    private struct LogState: Equatable {
        let revision: UInt64
        let controllerID: UUID
    }

    private struct Reading {
        var places: [Key: ChatCardPlace] = [:]
        var prompts: [Key: [ChatPendingMessage]] = [:]
        var bridgeRevision: UInt64?
        var boardRevision: UInt64 = 0
    }

    private let parts: ChatFeedParts
    private let locate: Locate
    private let peerLog: @MainActor () -> (any ChatPeerLogProviding)?
    private let boardChanges: ChatBoardChangeLog
    private let prompts: ChatTypedPrompts
    private var entries: [Key: Entry] = [:]
    private var observation: LiveActivityObservation<Reading>?

    /// `peerLog` is read each time, because messaging installs after the feed.
    init(
        parts: ChatFeedParts, locate: @escaping Locate = ChatCardPlace.find,
        peerLog: @escaping @MainActor () -> (any ChatPeerLogProviding)? = {
            EnsembleChatServices.shared.peerLog
        },
        boardChanges: ChatBoardChangeLog = .shared, prompts: ChatTypedPrompts = .shared
    ) {
        self.boardChanges = boardChanges
        self.prompts = prompts
        self.parts = parts
        self.locate = locate
        self.peerLog = peerLog
    }

    var liveCount: Int { entries.count }

    func conversation(board: CanvasID, card: CanvasCardID) -> any ChatConversationViewing {
        let key = Key(board: board, card: card)
        if let entry = entries[key] { return entry.coordinator.model }
        let coordinator = ChatFeedCoordinator(board: board, card: card, parts: parts)
        entries[key] = Entry(coordinator: coordinator)
        observe()
        return coordinator.model
    }

    func liveSessionID(board: CanvasID, card: CanvasCardID) -> String? {
        entries[Key(board: board, card: card)]?.coordinator.liveSessionID
    }

    func loadHistory(board: CanvasID, card: CanvasCardID) {
        _ = conversation(board: board, card: card)
        guard let coordinator = entries[Key(board: board, card: card)]?.coordinator else { return }
        // The first reading of the places can come later than this call.
        coordinator.update(locate(board, card).signal)
        coordinator.loadHistory()
    }

    /// Reads all places in one tracked pass, and again after each change.
    /// `start()` takes the place of an earlier registration.
    private func observe() {
        let observation =
            observation
            ?? LiveActivityObservation(
                read: { [weak self] in self?.read() ?? Reading() },
                apply: { [weak self] in self?.apply($0) })
        self.observation = observation
        observation.start()
    }

    private func read() -> Reading {
        var reading = Reading(
            bridgeRevision: peerLog()?.revision, boardRevision: boardChanges.revision)
        for key in entries.keys {
            reading.places[key] = locate(key.board, key.card)
            reading.prompts[key] = prompts.messages(for: key.card)
        }
        return reading
    }

    private func apply(_ reading: Reading) {
        for (key, place) in reading.places {
            guard var entry = entries[key] else { continue }
            for prompt in reading.prompts[key] ?? []
            where entry.promptIDs.insert(prompt.id).inserted {
                entry.coordinator.model.addPending(prompt)
            }
            entries[key] = entry
            if place == .absent {
                guard entry.wasOnBoard else { continue }
                entry.coordinator.stop()
                entries[key] = nil
                continue
            }
            entry.wasOnBoard = true
            // With no terminal the last messages stay.
            if let revision = reading.bridgeRevision, let id = place.signal?.controllerID {
                let state = LogState(revision: revision, controllerID: id)
                if entry.bridgeState != state {
                    entry.bridgeState = state
                    entry.coordinator.model.setBridgeEntries(
                        peerLog()?.entries(controllerID: id) ?? [])
                }
            }
            if let id = place.signal?.controllerID {
                let state = LogState(revision: reading.boardRevision, controllerID: id)
                if entry.boardState != state {
                    entry.boardState = state
                    entry.coordinator.model.setBoardChanges(boardChanges.entries(controllerID: id))
                }
            }
            entries[key] = entry
            entry.coordinator.update(place.signal)
        }
        if entries.isEmpty { observation?.stop() }
    }
}
