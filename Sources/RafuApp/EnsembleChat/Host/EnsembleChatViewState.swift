import Foundation

/// What one chat keeps while its views are gone. A switch to Board and a
/// switch to another editor tab both remove them, and the unsent text must
/// stay.
@MainActor
final class EnsembleChatViewState {
    let panel = ChatPanelSelection()
    let screen = ChatScreenModel()
    let frames = ChatFrameSurfaceStates()
    /// For the links that belong to no row of the conversation.
    let actions = ChatReplyActions()
    /// The card that the board must bring into view when it shows.
    var pendingReveal: CanvasCardID?

    /// A click on a mention in a note: an agent opens in the chat, and another
    /// card opens in the side panel.
    func show(_ card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession) {
        guard ChatBoardAgentDirectory().agent(card, on: board, session: session) != nil else {
            panel.item = ChatPanelTabs.normalized(.card(card.id), cards: board.cards)
            return
        }
        // A panel at full size hides the chat.
        panel.isFullSize = false
        screen.open(card.id)
    }

    /// "Ask the open agent about this frame", from the side panel. A panel at
    /// full size hides the composer, so it goes back to the side.
    func ask(aboutFrame frame: CanvasCardID) {
        panel.isFullSize = false
        screen.ask(aboutFrame: frame)
    }

    /// "Ask about this picture". The user writes and sends the message.
    @discardableResult
    func ask(aboutFile ask: ChatSharedAsk) -> Task<Void, Never>? {
        panel.isFullSize = false
        screen.focusRequest += 1
        switch ask {
        case .about(let paths):
            return screen.addFiles(
                paths.map { URL(filePath: $0, directoryHint: .notDirectory) })
        case .makeAgain(let name):
            screen.insert(
                "Rafu cannot find \(name). Please give me its full path, or make it again.")
            return nil
        }
    }
}

/// One chat state for each open board. A board belongs to one window, so a
/// second window has its own state. The state goes with its board.
@MainActor
final class EnsembleChatViewStates {
    static let shared = EnsembleChatViewStates()

    private struct Entry {
        weak var board: CanvasBoardState?
        let state: EnsembleChatViewState
    }

    private var entries: [Entry] = []

    func state(for board: CanvasBoardState) -> EnsembleChatViewState {
        entries.removeAll { $0.board == nil }
        if let entry = entries.first(where: { $0.board === board }) { return entry.state }
        let state = EnsembleChatViewState()
        state.panel.remember(for: board.id)
        entries.append(Entry(board: board, state: state))
        return state
    }
}

/// How the conversation and the side panel share the chat.
nonisolated enum EnsembleChatLayoutRules {
    static let conversationMinimumWidth = 320.0

    /// A panel at full size takes the place of the conversation.
    static func showsConversation(item: ChatPanelItem?, isFullSize: Bool) -> Bool {
        item == nil || !isFullSize
    }

    /// The panel button of the chat bar: it closes an open panel, and opens a
    /// closed one on the newest card, or on the message links.
    static func toggledPanelItem(_ item: ChatPanelItem?, cards: [CanvasCard]) -> ChatPanelItem? {
        guard item == nil else { return nil }
        return ChatPanelCards.newest(in: cards).map(ChatPanelItem.card) ?? .links
    }
}
