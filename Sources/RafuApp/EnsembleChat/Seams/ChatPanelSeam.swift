import Observation
import SwiftUI

/// What the panel at the right of the chat shows.
nonisolated enum ChatPanelItem: Hashable, Sendable {
    case card(CanvasCardID)
    /// The live terminal of the agent on this card.
    case terminal(CanvasCardID)
    case links
    case frame(CanvasCardID)
}

/// The state of one chat panel. Each chat view owns its own.
@Observable
@MainActor
final class ChatPanelSelection {
    /// Nil when the panel is closed.
    var item: ChatPanelItem? {
        didSet {
            // To open a card brings its tab back.
            if let id = item?.cardID, closed.contains(id) { closed.remove(id) }
        }
    }
    /// The cards whose tab the user closed. They stay on the board.
    var closed: Set<CanvasCardID> = [] {
        didSet {
            if let board, closed != oldValue {
                ChatPanelClosedTabs.store(closed, for: board, in: .standard)
            }
        }
    }
    /// The board that remembers the closed tabs. Nil remembers nothing.
    @ObservationIgnored private var board: CanvasID?
    /// In points.
    var width: Double
    var isFullSize: Bool
    /// The `+` list is open.
    var isAdding = false

    init(item: ChatPanelItem? = nil, width: Double = 420, isFullSize: Bool = false) {
        self.item = item
        self.width = width
        self.isFullSize = isFullSize
    }

    /// Takes the closed tabs of the last time, and keeps them from now on.
    func remember(for board: CanvasID) {
        closed = ChatPanelClosedTabs.stored(for: board, in: .standard)
        self.board = board
    }

    /// The cards that the panel opens on by itself.
    func cardsWithTab(_ cards: [CanvasCard]) -> [CanvasCard] {
        cards.filter { !closed.contains($0.id) }
    }

    /// Closes tabs. The open one gives its place to a tab beside it. The
    /// message links always stay.
    func closeTabs(_ tabs: Set<ChatPanelItem>, in items: [ChatPanelItem]) {
        let ids = tabs.compactMap(\.cardID)
        guard !ids.isEmpty else { return }
        if let item, tabs.contains(item) {
            self.item = ChatPanelTabs.afterClosing(tabs, open: item, in: items)
        }
        closed.formUnion(ids)
    }
}

private struct ChatAskAboutFrameKey: EnvironmentKey {
    static let defaultValue: (@MainActor (CanvasCardID) -> Void)? = nil
}

extension EnvironmentValues {
    /// Starts a message to the open agent about this frame. The host of the
    /// chat sets it; while it is nil, the panel has no "Ask" button.
    var chatAskAboutFrame: (@MainActor (CanvasCardID) -> Void)? {
        get { self[ChatAskAboutFrameKey.self] }
        set { self[ChatAskAboutFrameKey.self] = newValue }
    }
}
