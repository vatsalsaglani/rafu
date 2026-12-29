import SwiftUI

/// Adds one card of the `+` list of the side panel: from the list, from the
/// menu or from its key. In Chat view the new card opens in the side panel,
/// also when the panel is closed. In Board view it goes on the board, near the
/// middle of what the user sees.
@MainActor
enum ChatPanelAdding {
    typealias Place = (String, CanvasCardContent) throws -> Void
    /// Asks for a file, or for an image. Cancel does not call `place`.
    typealias Chooser = (
        _ session: WorkspaceSession, _ board: CanvasID, _ imageOnly: Bool, _ place: @escaping Place
    ) -> Void

    static func perform(
        _ choice: ChatPanelAddChoice, on board: CanvasBoardState, session: WorkspaceSession,
        view: CanvasViewMode,
        chooser: Chooser = { $0.chooseCanvasFile($1, imageOnly: $2, place: $3) }
    ) {
        guard !isFull(board) else { return showFull(board) }
        let state = EnsembleChatViewStates.shared.state(for: board)
        // The panel changes only when there is a card to show.
        let show: (CanvasCardID) -> Void = { id in
            guard view == .chat else { return }
            state.panel.item = ChatPanelTabs.normalized(.card(id), cards: board.cards)
        }
        switch choice {
        case .card(.file), .card(.image):
            chooser(session, board.id, choice == .card(.image)) { title, content in
                show(try board.add(title: title, content: content))
            }
        case .card(let kind):
            let known = Set(board.cards.map(\.id))
            kind.perform(on: board, session: session, animated: view == .chat)
            if let new = board.cards.last(where: { !known.contains($0.id) }) { show(new.id) }
        case .frame:
            session.performCanvasEdit(board) {
                let id = try board.addFrameForPanel()
                if view == .chat { state.frames.state(for: id).wantsName = true }
                finish(id, on: board, view: view, show: show)
            }
        case .diagram:
            session.performCanvasEdit(board) {
                let id = try board.addDiagramForPanel()
                // The new diagram opens with its source.
                CanvasWhiteboardEditing.shared.request(id)
                finish(id, on: board, view: view, show: show)
            }
        }
    }

    /// Opens the `+` list of the view that is in front. In Chat it is in the
    /// side panel, so a closed panel opens first.
    static func openList(on board: CanvasBoardState, view: CanvasViewMode) {
        guard !isFull(board) else { return showFull(board) }
        guard view == .chat else {
            board.isAddListPresented = true
            return
        }
        let panel = EnsembleChatViewStates.shared.state(for: board).panel
        if panel.item == nil {
            panel.item = EnsembleChatLayoutRules.toggledPanelItem(
                nil, cards: panel.cardsWithTab(board.cards))
        }
        panel.isAdding = true
    }

    private static func finish(
        _ id: CanvasCardID, on board: CanvasBoardState, view: CanvasViewMode,
        show: (CanvasCardID) -> Void
    ) {
        guard view == .board else { return show(id) }
        // A free place can be outside of what the user sees.
        board.revealCard(id)
        board.select([id])
    }

    private static func isFull(_ board: CanvasBoardState) -> Bool {
        board.cards.count >= CanvasLimits.cards
    }

    private static func showFull(_ board: CanvasBoardState) {
        board.showNotice(CanvasFrameEditError.boardFull.localizedDescription)
    }
}

/// The six kinds and the list, with their keys, for the Ensemble menu.
struct ChatPanelAddMenuItems: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let view: CanvasViewMode

    var body: some View {
        ForEach(ChatPanelAddChoice.all) { choice in
            Button(choice.title, systemImage: choice.symbol) {
                ChatPanelAdding.perform(choice, on: board, session: session, view: view)
            }
            .keyboardShortcut(choice.shortcut)
        }
        Divider()
        Button("Show the Add List") { ChatPanelAdding.openList(on: board, view: view) }
            .keyboardShortcut(CanvasNavigationShortcuts.addList)
    }
}
