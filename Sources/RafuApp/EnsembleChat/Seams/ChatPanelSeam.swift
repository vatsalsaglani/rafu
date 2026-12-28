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
    var item: ChatPanelItem?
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
