import Observation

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
    var item: ChatPanelItem?
    /// In points.
    var width: Double
    var isFullSize: Bool

    init(item: ChatPanelItem? = nil, width: Double = 420, isFullSize: Bool = false) {
        self.item = item
        self.width = width
        self.isFullSize = isFullSize
    }
}
