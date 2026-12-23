import Foundation
import Observation

/// How an Ensemble tab shows its board.
nonisolated enum CanvasViewMode: String, CaseIterable, Sendable {
    case board
    case chat

    var title: String {
        switch self {
        case .board: "Board"
        case .chat: "Chat"
        }
    }
}

/// Remembers the view of each Ensemble. Use one store for each `UserDefaults`:
/// a store reads the saved values only when it is made.
@Observable
@MainActor
final class CanvasViewModeStore {
    static let defaultsKey = "ensemble.viewModes"
    static let boardLimit = 64

    private struct Entry {
        let board: CanvasID
        let mode: CanvasViewMode
    }

    /// The view that was set last, on any board. Nil before the first choice.
    /// `mode(for:)` does not use it: the view of a new Ensemble is not decided.
    private(set) var lastUsed: CanvasViewMode?
    /// The board that was set longest ago is first.
    private var entries: [Entry]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let saved = defaults.dictionary(forKey: Self.defaultsKey) ?? [:]
        let modes = saved["modes"] as? [String: String] ?? [:]
        let order = saved["order"] as? [String] ?? []
        entries = order.suffix(Self.boardLimit).compactMap { id in
            guard let uuid = UUID(uuidString: id),
                let mode = modes[id].flatMap(CanvasViewMode.init(rawValue:))
            else { return nil }
            return Entry(board: CanvasID(rawValue: uuid), mode: mode)
        }
        lastUsed = (saved["lastUsed"] as? String).flatMap(CanvasViewMode.init(rawValue:))
    }

    /// `.board` when the user made no choice for this board.
    func mode(for board: CanvasID) -> CanvasViewMode {
        savedMode(for: board) ?? .board
    }

    /// Nil when there is no choice for this board.
    func savedMode(for board: CanvasID) -> CanvasViewMode? {
        entries.first { $0.board == board }?.mode
    }

    func set(_ mode: CanvasViewMode, for board: CanvasID) {
        var updated = entries.filter { $0.board != board }
        updated.append(Entry(board: board, mode: mode))
        entries = updated.suffix(Self.boardLimit)
        lastUsed = mode
        save()
    }

    private func save() {
        var modes: [String: String] = [:]
        for entry in entries { modes[entry.board.rawValue.uuidString] = entry.mode.rawValue }
        var saved: [String: Any] = [
            "modes": modes,
            "order": entries.map(\.board.rawValue.uuidString),
        ]
        saved["lastUsed"] = lastUsed?.rawValue
        defaults.set(saved, forKey: Self.defaultsKey)
    }
}
